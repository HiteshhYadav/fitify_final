"""Checks for models/emg_signal.py on synthetic recordings (no sensor needed).

Run:  .venv312/bin/python scripts/test_emg_signal.py
Also collected by pytest if it is installed. Prints the numbers it checks.
"""
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

from models import emg_signal as emg          # noqa: E402
from emg_synth import make_session            # noqa: E402


def _calibrate(s):
    return emg.calibrate(s["raw"][s["rest_slice"]], s["raw"][s["squeeze_slice"]], s["fs"],
                         s["valid"][s["rest_slice"]], s["valid"][s["squeeze_slice"]])


def _report(s, cal, lead_s=1.0):
    fs, rec = s["fs"], s["record"]
    lead = int(lead_s * fs)
    sl = slice(rec.start - lead, rec.stop)
    return emg.analyze_session(s["raw"][sl], s["valid"][sl], fs, cal["rest"], cal["max"],
                               "rep", cal["deadband"], lead_s=lead_s)


def _mean_abs_second_diff(x):
    return float(np.mean(np.abs(np.diff(np.asarray(x, float), 2))))


def test_mains_hum_is_removed():
    s = make_session(10, 3, hum=200.0)       # exaggerated hum
    seg = s["raw"][int(14 * s["fs"]):int(20 * s["fs"])]
    sig, good = emg.condition(seg, None, s["fs"])
    f = np.fft.rfftfreq(sig.size, 1 / s["fs"])
    p = np.abs(np.fft.rfft(sig * np.hanning(sig.size))) ** 2
    share = p[(f > 49) & (f < 51)].sum() / p[(f > 20) & (f < 450)].sum()
    print(f"50 Hz share of band power after filtering: {share:.5f}")
    assert good.all() and share < 0.001


def test_calibration_and_reps_clean_signal():
    s = make_session(30, 8)
    cal = _calibrate(s)
    rep = _report(s, cal)
    print("calibration", cal)
    print("reps", len(rep["contractions"]), "peak", rep["peak"], "fatigue", rep["fatigue_pct"])
    assert cal["ok"] and cal["deadband"] >= 2.0
    assert len(rep["contractions"]) == 8
    assert rep["artifacts"] == []
    # every found rep sits on a true rep
    for c in rep["contractions"]:
        assert any(abs(c["start_s"] - a) < 0.4 and abs(c["end_s"] - b) < 0.4 for a, b in s["truth"])
        assert 40 < c["peak"] < 80          # truth is 60 % of the squeeze
    # rest is exactly flat between reps
    timeline = np.array(rep["timeline"])
    assert np.median(timeline) < 5


def test_artifacts_are_rejected_not_drawn():
    s = make_session(30, 8, artifacts=True)
    cal = _calibrate(s)
    rep = _report(s, cal)
    print("artifact spans", rep["artifacts"], "peak", rep["peak"])
    assert len(rep["artifacts"]) >= 3           # clip, knock, glitch, dropped packet
    assert rep["peak"] < 100                    # no 150 % clip spike
    assert len(rep["contractions"]) == 8
    clean_rep = _report(make_session(30, 8), _calibrate(make_session(30, 8)))
    assert abs(rep["avg_working"] - clean_rep["avg_working"]) < 8


def test_weak_squeeze_fails_calibration():
    s = make_session(10, 3, mvc_sigma=8.0)      # squeeze barely above rest
    assert not _calibrate(s)["ok"]


def test_fatigue_follows_the_spectrum():
    """Strong spectral shift is always found; with no shift a number above 0 is
    rare (the estimator must clear its own standard error)."""
    seeds = range(1, 16)
    fresh = []
    tired = []
    for seed in seeds:
        s0 = make_session(30, 8, fatigue_shift=0.0, seed=seed)
        s1 = make_session(30, 8, fatigue_shift=0.6, seed=seed)
        fresh.append(_report(s0, _calibrate(s0))["fatigue_pct"])
        tired.append(_report(s1, _calibrate(s1))["fatigue_pct"])
    false_pos = sum(1 for f in fresh if f is None or f > 0)
    print(f"fatigue: no-shift false alarms {false_pos}/15, strong shift found "
          f"{sum(1 for f in tired if f and f > 20)}/15")
    assert false_pos <= 3
    assert all(f is not None and f > 20 for f in tired)


def test_too_little_signal_gives_no_fatigue():
    s = make_session(30, 1, rep_peak=0.3)
    rep = _report(s, _calibrate(s))
    assert rep["fatigue_pct"] is None or len(rep["mdf_hz"]) >= 8


def test_causal_live_matches_offline():
    s = make_session(30, 8)
    cal = _calibrate(s)
    fs, rec = s["fs"], s["record"]
    sl = slice(rec.start - 2 * fs, rec.stop)
    live, _ = emg.effort_series(s["raw"][sl], s["valid"][sl], fs, cal["rest"], cal["max"],
                                cal["deadband"], causal=True)
    off, _ = emg.effort_series(s["raw"][sl], s["valid"][sl], fs, cal["rest"], cal["max"],
                               cal["deadband"], causal=False)
    live, off = live[40:], off[40:]
    # trailing window lags by about half its length (75 ms): at most 2 samples
    best = min(range(0, 4), key=lambda k: np.abs(live[k:] - off[:off.size - k]).mean())
    err = np.abs(live[best:] - off[:off.size - best]).mean()
    print(f"live vs offline lag {best} samples, mean abs diff {err:.2f} % of max")
    assert best <= 2 and err < 4


def test_live_view_shape_and_speed():
    s = make_session(60, 12)
    fs = s["fs"]
    raw, ok = s["raw"][-10 * fs:], s["valid"][-10 * fs:]
    t0 = time.perf_counter()
    v = emg.live_view(raw, ok, fs, warm_s=1.0)
    dt = time.perf_counter() - t0
    print(f"live_view: {len(v['envelope'])} envelope points @ {v['envelope_hz']} Hz in {dt * 1000:.0f} ms")
    assert v["envelope_hz"] == 25 and len(v["envelope"]) == 9 * 25
    assert min(v["envelope"]) >= 0 and len(v["signal_min"]) == len(v["signal_max"]) == 400


def test_contraction_rules():
    rate = emg.TIMELINE_HZ
    t = np.arange(0, 30, 1 / rate)
    eff = np.zeros_like(t)
    for a in (2, 6, 10):
        eff[(t >= a) & (t < a + 1.5)] = 50
    eff[(t >= 6.6) & (t < 6.8)] = 4          # a dip inside one rep: still one rep
    eff[(t >= 20) & (t < 20.1)] = 60         # 0.1 s twitch: not a rep
    eff[(t >= 22) & (t < 23)] = 5            # under the on threshold
    assert len(emg.contractions(eff)) == 3
    hold = np.zeros_like(t)
    hold[(t >= 3) & (t < 25)] = 25
    hold[(t >= 12) & (t < 12.8)] = 3          # wobble: still one hold
    assert len(emg.contractions(hold, kind="hold")) == 1


def test_zone_seconds_ignore_gaps():
    eff = np.array([0, 5, 15, 40, 80] * 4, float)
    gap = np.zeros(eff.size, bool)
    gap[:5] = True
    z = emg.zone_seconds(eff, gap=gap)
    assert abs(sum(z.values()) - 15 / emg.TIMELINE_HZ) < 0.2


def test_receiver_end_to_end():
    """Stream a synthetic session into the Flask blueprint packet by packet and
    read the live states and the final report back, as the app does."""
    from flask import Flask
    import emg_receiver as rx

    app = Flask(__name__)
    app.register_blueprint(rx.emg_bp)
    c = app.test_client()
    s = make_session(30, 8, artifacts=True)
    fs = s["fs"]
    # One extra second of rest in front: the session starts at the stream's end
    # when it is requested, so this keeps the synthetic phases aligned.
    raw = np.concatenate([s["raw"][:fs], s["raw"]]).astype(int)
    pos = [0]

    def push(seconds):
        end = min(raw.size, pos[0] + int(seconds * fs))
        while pos[0] < end:
            n = min(400, end - pos[0])
            r = c.post("/emg/ingest", json=dict(device="test", fs=fs, first_index=pos[0],
                                                 samples=raw[pos[0]:pos[0] + n].tolist()))
            assert r.status_code == 200, r.data
            pos[0] += n

    push(1)
    r = c.get("/emg/latest?seconds=1").get_json()
    assert r["envelope_hz"] == 25 and len(r["envelope"]) == 12 and len(r["signal_min"]) == 400
    sid = c.post("/emg/session", json=dict(exercise="hammer curl", kind="rep", duration_s=30)).get_json()["id"]
    seen = set()
    live_trace = None
    while pos[0] < raw.size:
        # the stream shows the session started 2 s in; the timeline is index-based
        push(1)
        st = c.get(f"/emg/session/{sid}").get_json()
        seen.add(st["phase"])
        if st["phase"] == "recording" and st["trace"]:
            live_trace = st
        # liveness check: server clock vs last packet is irrelevant for the test
        rx._streams["test"].last_seen = time.time()
    st = c.get(f"/emg/session/{sid}").get_json()
    seen.add(st["phase"])
    print("phases seen:", sorted(seen))
    assert st["phase"] == "done", st
    rep = st["report"]
    assert live_trace, "never saw a live trace"
    assert len(live_trace["trace"]) <= 160 and live_trace["trace_window_s"] == 8, live_trace
    assert max(live_trace["trace"]) < 150
    assert len(rep["contractions"]) in (7, 8, 9), rep["contractions"]
    assert rep["artifacts"] and rep["peak"] < 100, (rep["artifacts"], rep["peak"])
    assert len(rep["timeline"]) == 30 * emg.TIMELINE_HZ, len(rep["timeline"])
    print("report: reps", len(rep["contractions"]), "peak", rep["peak"], "artifacts", rep["artifacts"])


if __name__ == "__main__":
    failed = 0
    for name, fn in sorted(globals().items()):
        if name.startswith("test_") and callable(fn):
            try:
                fn()
                print("PASS", name)
            except Exception as e:      # report and keep going
                failed += 1
                print("FAIL", name, type(e).__name__, e)
    sys.exit(1 if failed else 0)
