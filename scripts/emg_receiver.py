"""
Fitify EMG receiver.

The ESP32 (hardware/fitify_emg, Wi-Fi mode) POSTs raw ADC samples here. This
keeps the last 150 s in memory, serves a processed live view, and runs timed
muscle-monitoring sessions for the app (calibrate, record, report).

Two ways to run it:
  * inside the analysis server: scripts/analysis_server.py registers it, so
    the ESP32 and the app talk to the same server, or
  * on its own, without MediaPipe (only flask + numpy + scipy needed):
        python scripts/emg_receiver.py        # 0.0.0.0:8000, FITIFY_PORT to change

Endpoints:
    POST /emg/ingest            {"device", "fs", "first_index", "samples": [...],
                                 "dropped", "late"}  (sent by the ESP32, ~5x/s)
    GET  /emg/status            connection + data-quality counters
    GET  /emg/latest?seconds=5  causal band-passed signal (min/max per bin) and a
                                25 Hz linear envelope in ADC counts, for plotting
    POST /emg/session           {"exercise", "kind": "rep"|"hold", "duration_s": 30|60|90,
                                 "device" (optional)}
    GET  /emg/session/<id>      phase + live effort while running, report when done
    DELETE /emg/session/<id>    cancel

Each sensor (the ESP32's "device" name) has its own buffer, so two sensors
never reset each other. status, latest and a new session use the most recently
active sensor unless ?device= / "device" names one. Sessions belong to the
signed-in user ("local" when login is off); each user has at most one, and
only its owner can read or cancel it.

A session is a fixed timeline measured in the ESP32's own samples, so phases
line up exactly with the signal: relax 5 s, squeeze 5 s (calibration), get
ready 3 s, then record. The math lives in models/emg_signal.py.

Samples carry a running index from the ESP32, so lost packets show up as
"missing" instead of being silently stitched together. Missing samples, ADC
clipping and motion spikes are masked out of the filter and the envelope and
reported as `artifacts` spans; the drawn line is bridged across them but they
are never counted as signal or as rest.
"""
import os
import sys
import json
import math
import time
import uuid
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, ROOT)

import numpy as np
from flask import Blueprint, Flask, g, jsonify, request

from server_auth import allow_browser, device_allowed, require_user
from models.emg_signal import (ADC_MAX, clipping_fraction, live_view, calibrate,
                               effort_series, contractions, analyze_session,
                               TIMELINE_HZ)

KEEP_SECONDS = 150            # longest session (90 s) + its 13 s lead-in, with room
CONNECTED_WITHIN_S = 2.0
PLOT_BINS = 400
LIVE_WARMUP_S = 1.0           # extra samples so the causal filter has settled
MAX_BODY_BYTES = 64 * 1024
MAX_DEVICES = 8               # sensors kept in memory; the longest-silent one goes first
MAX_INDEX = 2 ** 53           # sample indexes beyond this are junk, not a real ESP32


def enable_keep_alive():
    """Serve HTTP/1.1 so the ESP32 can reuse one connection for every packet.
    Werkzeug's default HTTP/1.0 closes the socket after each request, and
    reconnecting several times a second over a phone hotspot drops samples."""
    from werkzeug.serving import WSGIRequestHandler
    WSGIRequestHandler.protocol_version = "HTTP/1.1"

BEACON_PORT = 47800           # UDP port the ESP32 listens on for the server's address
BEACON_EVERY_S = 2.0


def start_discovery_beacon(http_port):
    """Announce this server on the local network so the ESP32 finds it by itself.

    Every 2 s, sends the text "FITIFY1 <port>" as a UDP broadcast from each of
    this machine's IPv4 addresses. The ESP32 takes the sender's address as the
    server, so a phone hotspot handing the laptop a new IP needs no re-flashing.
    Off with FITIFY_EMG_BEACON=0 (the hosted server has no sensor on its LAN).
    """
    import socket

    if os.environ.get("FITIFY_EMG_BEACON", "1") == "0":
        return
    message = f"FITIFY1 {http_port}".encode()

    def local_ipv4s():
        try:
            infos = socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET)
        except OSError:
            return []
        return sorted({i[4][0] for i in infos if not i[4][0].startswith("127.")})

    def loop():
        while True:
            for ip in local_ipv4s():
                # Binding to one address makes Windows send the broadcast out of
                # that network card, so every network the laptop is on hears it.
                s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                try:
                    s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
                    s.bind((ip, 0))
                    s.sendto(message, ("255.255.255.255", BEACON_PORT))
                except OSError:
                    pass   # a network that went away mid-loop; try again next round
                finally:
                    s.close()
            time.sleep(BEACON_EVERY_S)

    threading.Thread(target=loop, name="emg-beacon", daemon=True).start()
    print(f"EMG sensor discovery: announcing this server on UDP {BEACON_PORT} "
          f"every {BEACON_EVERY_S:.0f} s", flush=True)


emg_bp = Blueprint("emg", __name__)
_lock = threading.Lock()


class _Stream:
    """Ring buffer for one device, addressed by the ESP32's sample index."""

    def __init__(self, device, fs):
        self.device, self.fs = device, fs
        self.size = int(fs * KEEP_SECONDS)
        self.values = np.zeros(self.size, np.uint16)
        self.valid = np.zeros(self.size, bool)
        self.next_index = None
        self.packets = 0
        self.received = 0
        self.missing = 0
        self.device_dropped = 0
        self.device_late = 0
        self.first_packet_samples = None
        self.first_seen = self.last_seen = time.time()

    def add(self, first, samples):
        n = len(samples)
        if self.next_index is not None and first > self.next_index:
            self.missing += first - self.next_index
            start = max(self.next_index, first - self.size)
            self.valid[np.arange(start, first) % self.size] = False
        idx = np.arange(first, first + n) % self.size
        self.values[idx] = samples
        self.valid[idx] = True
        self.next_index = first + n
        if self.first_packet_samples is None:
            self.first_packet_samples = n
        self.packets += 1
        self.received += n
        self.last_seen = time.time()

    def window(self, seconds):
        end = self.next_index or 0
        count = int(min(seconds * self.fs, self.size, end))
        idx = np.arange(end - count, end) % self.size
        return self.values[idx], self.valid[idx]

    def range(self, start, end):
        """Samples [start, end) by absolute index. Indexes that are not in the
        buffer (too old, or not arrived yet) come back marked invalid."""
        end = max(end, start)
        idx = np.arange(start, end)
        have = self.next_index or 0
        inside = (idx < have) & (idx >= have - self.size)
        pos = idx % self.size
        return self.values[pos].copy(), self.valid[pos] & inside


_streams = {}   # device name -> _Stream


def _pick_stream(device=None):
    """The named device's stream, or the most recently active one. Call with
    _lock held."""
    if device:
        return _streams.get(device)
    if not _streams:
        return None
    return max(_streams.values(), key=lambda s: s.last_seen)


# ---- Sessions --------------------------------------------------------------

RELAX_S, SQUEEZE_S, READY_S = 5.0, 5.0, 3.0
LEVEL_WINDOW_S = 0.4          # live signal level shown during calibration
SESSION_DURATIONS = (30, 60, 90)
LIVE_TRACE_S = 8.0
SENSOR_LOST_AFTER_S = 3.0
SESSIONS_DIR = os.path.join(ROOT, "results", "emg")
SESSION_FILES_DAYS = 60       # saved reports + raw signal older than this are deleted
SESSION_KEEP_S = 3600         # finished sessions stay readable in memory this long


def _prune_saved_sessions():
    """Saved session files pile up on disk; same approach as the analysis
    server's _prune_overlays."""
    cutoff = time.time() - SESSION_FILES_DAYS * 86400
    try:
        names = os.listdir(SESSIONS_DIR)
    except OSError:
        return   # nothing saved yet
    for name in names:
        if not (name.endswith(".json") or name.endswith("_raw.npz")):
            continue
        path = os.path.join(SESSIONS_DIR, name)
        try:
            if os.path.getmtime(path) < cutoff:
                os.remove(path)
        except OSError:
            pass


def _owner():
    """Who owns a session: the signed-in uid, or "local" when login is off."""
    return getattr(g, "uid", None) or "local"


class _Session:
    def __init__(self, stream, exercise, kind, duration_s, owner):
        self.id = uuid.uuid4().hex[:12]
        self.stream = stream
        self.owner = owner
        self.exercise, self.kind, self.duration_s = exercise, kind, duration_s
        self.start = stream.next_index
        fs = stream.fs
        self.squeeze_at = self.start + int(RELAX_S * fs)
        self.ready_at = self.squeeze_at + int(SQUEEZE_S * fs)
        self.record_at = self.ready_at + int(READY_S * fs)
        self.end_at = self.record_at + int(duration_s * fs)
        self.calibration = None
        self.report = None
        self.failed = None   # "weak_squeeze" | "sensor_lost"
        self.created = time.time()

    def _calibrate(self):
        fs = self.stream.fs
        # Skip the start of each phase while the user reacts to the prompt.
        rest_raw, rest_ok = self.stream.range(self.start + fs // 2, self.squeeze_at)
        sq_raw, sq_ok = self.stream.range(self.squeeze_at + fs, self.ready_at)
        self.calibration = calibrate(rest_raw, sq_raw, fs, rest_ok, sq_ok)
        if not self.calibration["ok"]:
            self.failed = "weak_squeeze"

    def _level(self, now):
        """Raw signal level (causal envelope, ADC counts) of the last moment, so
        the app can show the sensor responding before calibration gives a scale."""
        fs = self.stream.fs
        raw, ok = self.stream.range(now - int(1.5 * fs), now)
        if not ok.any():
            return 0.0
        view = live_view(raw, ok, fs, warm_s=1.0)
        env = view["envelope"]
        return round(float(np.mean(env[-5:])), 1) if env else 0.0

    def _effort(self, start, end):
        """Causal effort timeline of [start, end). The first second before
        `start` is filter warm-up and is dropped."""
        fs = self.stream.fs
        warm = int(LIVE_WARMUP_S * fs)
        raw, ok = self.stream.range(start - warm, end)
        eff, _ = effort_series(raw, ok, fs, self.calibration["rest"], self.calibration["max"],
                               self.calibration["deadband"], causal=True)
        return eff[int(LIVE_WARMUP_S * TIMELINE_HZ):]

    def _finish(self):
        # One second of the "get ready" phase runs the filters in; it is cut
        # from the report.
        lead = int(LIVE_WARMUP_S * self.stream.fs)
        full_raw, full_ok = self.stream.range(self.record_at - lead, self.end_at)
        raw, ok = full_raw[lead:], full_ok[lead:]
        rep = analyze_session(full_raw, full_ok, self.stream.fs, self.calibration["rest"],
                              self.calibration["max"], self.kind,
                              self.calibration["deadband"], lead_s=LIVE_WARMUP_S)
        rep.update(id=self.id, exercise=self.exercise, duration_s=self.duration_s,
                   device=self.stream.device, fs=self.stream.fs,
                   calibration=self.calibration, created=self.created)
        self.report = rep
        try:
            os.makedirs(SESSIONS_DIR, exist_ok=True)
            with open(os.path.join(SESSIONS_DIR, f"{self.id}.json"), "w") as f:
                json.dump(rep, f)
            np.savez_compressed(os.path.join(SESSIONS_DIR, f"{self.id}_raw.npz"),
                                raw=raw, valid=ok, fs=self.stream.fs)
        except OSError as e:
            print(f"[emg] could not save session {self.id}: {e}", flush=True)

    def state(self):
        """Phase + whatever the app needs for that phase. Call with _lock held."""
        if self.report is not None:
            return dict(id=self.id, phase="done", report=self.report)
        # The device's buffer was replaced (ESP32 rebooted, or it was dropped).
        current_stream = _streams.get(self.stream.device)
        if self.failed is None and (current_stream is not self.stream or
                                    time.time() - self.stream.last_seen > SENSOR_LOST_AFTER_S):
            self.failed = "sensor_lost"
        if self.failed:
            return dict(id=self.id, phase="failed", reason=self.failed)

        fs = self.stream.fs
        now = self.stream.next_index
        if now < self.squeeze_at:
            return dict(id=self.id, phase="relax", level=self._level(now),
                        phase_left_s=round((self.squeeze_at - now) / fs, 2),
                        phase_total_s=RELAX_S)
        if now < self.ready_at:
            return dict(id=self.id, phase="squeeze", level=self._level(now),
                        phase_left_s=round((self.ready_at - now) / fs, 2),
                        phase_total_s=SQUEEZE_S)
        if self.calibration is None:
            self._calibrate()
            if self.failed:
                return dict(id=self.id, phase="failed", reason=self.failed)
        if now < self.record_at:
            return dict(id=self.id, phase="ready",
                        phase_left_s=round((self.record_at - now) / fs, 2),
                        phase_total_s=READY_S)
        if now < self.end_at:
            # Causal (past samples only), so the newest point is real and
            # does not move when the next poll arrives.
            settled = self._effort(self.record_at, now)
            trace = settled[-int(LIVE_TRACE_S * TIMELINE_HZ):]
            return dict(id=self.id, phase="recording",
                        elapsed_s=round((now - self.record_at) / fs, 2),
                        phase_left_s=round((self.end_at - now) / fs, 2),
                        phase_total_s=float(self.duration_s),
                        effort_now=round(float(settled[-1]), 1) if settled.size else 0.0,
                        trace=[round(float(v), 1) for v in trace],
                        trace_hz=TIMELINE_HZ,
                        trace_window_s=LIVE_TRACE_S,
                        contractions=len(contractions(settled, kind=self.kind)))
        self._finish()
        return dict(id=self.id, phase="done", report=self.report)


_sessions = {}   # session id -> _Session (at most one per owner)


emg_bp.after_request(allow_browser)


@emg_bp.post("/emg/ingest")
def ingest():
    if not device_allowed():
        return jsonify(error="unknown device"), 403
    if (request.content_length or 0) > MAX_BODY_BYTES:
        return jsonify(error="packet too large"), 413
    j = request.get_json(silent=True)
    try:
        device = str(j["device"])[:64]
        fs = int(j["fs"])
        first = int(j["first_index"])
        samples = np.asarray(j["samples"], dtype=np.int64)
        dropped = int(j.get("dropped", 0) or 0)
        late = int(j.get("late", 0) or 0)
    except (TypeError, KeyError, ValueError, AttributeError, OverflowError):
        return jsonify(error="expected device, fs, first_index, samples"), 400
    if not (100 <= fs <= 10000) or not (0 <= first <= MAX_INDEX) or samples.ndim != 1 \
            or samples.size == 0 or samples.size > fs \
            or samples.min() < 0 or samples.max() > ADC_MAX:
        return jsonify(error="values out of range"), 400

    with _lock:
        s = _streams.get(device)
        # New device, new rate, or the ESP32 rebooted (index went backwards):
        # start a fresh recording for this device instead of mixing sessions.
        if s is None or s.fs != fs \
                or (s.next_index is not None and first < s.next_index):
            if s is None and len(_streams) >= MAX_DEVICES:
                oldest = min(_streams.values(), key=lambda x: x.last_seen)
                del _streams[oldest.device]
            s = _streams[device] = _Stream(device, fs)
        s.add(first, samples.astype(np.uint16))
        s.device_dropped = dropped
        s.device_late = late
    return jsonify(ok=True)


@emg_bp.get("/emg/status")
@require_user
def status():
    with _lock:
        s = _pick_stream(request.args.get("device"))
        if s is None:
            return jsonify(connected=False, device=None,
                           hint="No data yet. Is the ESP32 in Wi-Fi mode and on the same network?")
        now = time.time()
        span = max(s.last_seen - s.first_seen, 1e-6)
        return jsonify(
            connected=(now - s.last_seen) < CONNECTED_WITHIN_S,
            device=s.device,
            fs=s.fs,
            seconds_since_last_packet=round(now - s.last_seen, 2),
            packets=s.packets,
            samples_received=s.received,
            # Samples that arrived after the first packet, over the time since it.
            # Should sit near fs; much lower means packets are being lost.
            received_rate_hz=(round((s.received - s.first_packet_samples) / span, 1)
                              if s.packets > 1 else None),
            missing_samples=s.missing,
            device_dropped=s.device_dropped,
            device_late=s.device_late,
        )


@emg_bp.get("/emg/latest")
@require_user
def latest():
    seconds = request.args.get("seconds", 5, type=float)
    if not math.isfinite(seconds):
        return jsonify(error="seconds must be a finite number"), 400
    seconds = min(max(seconds, 0.5), KEEP_SECONDS - LIVE_WARMUP_S)
    with _lock:
        s = _pick_stream(request.args.get("device"))
        if s is None or not s.next_index:
            return jsonify(device=None, samples=0)
        raw, valid = s.window(seconds + LIVE_WARMUP_S)
        raw, valid, fs, device = raw.copy(), valid.copy(), s.fs, s.device
        age = time.time() - s.last_seen

    good = raw[valid].astype(float)
    if good.size == 0:
        return jsonify(device=device, fs=fs, samples=0)
    view = live_view(raw, valid, fs, warm_s=LIVE_WARMUP_S, bins=PLOT_BINS)
    view.pop("envelope_gap")
    shown = view.pop("shown")
    return jsonify(
        device=device,
        fs=fs,
        samples=int(shown),
        seconds=round(shown / fs, 2),
        seconds_since_last_packet=round(age, 2),
        missing=int((~valid[-shown:]).sum()) if shown else 0,
        dc_counts=round(float(good.mean()), 1),
        clipping=round(clipping_fraction(raw[valid]), 4),
        **view,
    )


@emg_bp.post("/emg/session")
@require_user
def start_session():
    j = request.get_json(silent=True)
    if not isinstance(j, dict):
        j = {}
    exercise = str(j.get("exercise") or "")[:64]
    device = str(j.get("device") or "")[:64] or None
    kind = j.get("kind") if j.get("kind") in ("rep", "hold") else "rep"
    try:
        duration = int(j.get("duration_s", 30))
    except (TypeError, ValueError, OverflowError):
        duration = 0
    if not exercise or duration not in SESSION_DURATIONS:
        return jsonify(error="expected exercise and duration_s in 30, 60, 90"), 400
    owner = _owner()
    _prune_saved_sessions()
    with _lock:
        s = _pick_stream(device)
        if s is None or not s.next_index or time.time() - s.last_seen > CONNECTED_WITHIN_S:
            return jsonify(error="sensor_offline"), 409
        # One session per owner: a new one replaces only this owner's old one.
        # Sessions nobody has started again within the hour are dropped too.
        stale = time.time() - SESSION_KEEP_S
        for sid in [k for k, v in _sessions.items()
                    if v.owner == owner or v.created < stale]:
            del _sessions[sid]
        session = _Session(s, exercise, kind, duration, owner)
        _sessions[session.id] = session
        return jsonify(id=session.id, relax_s=RELAX_S, squeeze_s=SQUEEZE_S,
                       ready_s=READY_S, record_s=duration)


@emg_bp.get("/emg/session/<sid>")
@require_user
def session_state(sid):
    with _lock:
        session = _sessions.get(sid)
        # Someone else's session looks exactly like one that doesn't exist.
        if session is None or session.owner != _owner():
            return jsonify(error="unknown session"), 404
        return jsonify(session.state())


@emg_bp.delete("/emg/session/<sid>")
@require_user
def cancel_session(sid):
    with _lock:
        session = _sessions.get(sid)
        if session is None or session.owner != _owner():
            return jsonify(error="unknown session"), 404
        del _sessions[sid]
    return jsonify(ok=True)


if __name__ == "__main__":
    app = Flask(__name__)
    app.register_blueprint(emg_bp)

    @app.get("/health")
    def health():
        return jsonify(ok=True, service="emg-receiver")

    enable_keep_alive()
    port = int(os.environ.get("FITIFY_PORT", "8000"))
    print(f"Fitify EMG receiver on http://0.0.0.0:{port}  (ESP32 -> http://<this laptop's IP>:{port})",
          flush=True)
    start_discovery_beacon(port)
    app.run(host="0.0.0.0", port=port, threaded=True)
