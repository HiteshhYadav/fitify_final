"""
Fitify analysis server.

The app can't run Python, so it uploads the clip here. This runs the SAME
pipeline as shadow_trainer.py (MediaPipe landmarks -> GRU exercise classifier ->
form_metrics.analyze -> skeleton/rep-counter overlay).

An upload becomes a background job, so a slow clip never ties up a request. The
score is ready as soon as the metrics are; the overlay video renders after it,
because that is the slowest part and the user doesn't need it to see the result.

Run:
    .venv312/bin/python scripts/analysis_server.py     # 0.0.0.0:8000

Environment (all optional):
    FITIFY_PORT            port (8000)
    FITIFY_MAX_ANALYSES    clips processed at once (2); each holds up to ~800 MB
    FITIFY_REQUIRE_AUTH    1 = require a Firebase login (see server_auth.py)
    FITIFY_DEVICE_KEY      require this X-Device-Key on /emg/ingest
    FITIFY_OVERLAY_DAYS    delete overlay videos older than this (30)
    GROQ_API_KEY           coach key (see coach_api.py)

Endpoints:
    GET  /health              -> {"ok": true, "model": "..."}
    POST /analyze  (video=@)  -> 202 {"job_id": "..."}, or 429 when the queue is full
    GET  /analyze/<job_id>    -> {"status": queued|processing|done|failed, ...}
                                 a failed job also has "error_code" + "error":
                                 unreadable | no_person | no_reps | error
    GET  /video/<job_id>      -> the H.264 overlay .mp4 (202 while rendering)
    POST /coach/chat          -> AI coach reply (see coach_api.py)
    /emg/...                  -> EMG sensor stream (see emg_receiver.py)
"""
import os
import sys
import json
import math
import uuid
import time
import queue
import shutil
import tempfile
import threading
import subprocess
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, ROOT)

import numpy as np
from flask import Flask, g, request, jsonify, send_file, abort
from waitress import serve

from extract_landmarks import ensure_model, make_landmarker
from shadow_trainer import dense_extract, classify, render_overlay, score_failure
from models.form_metrics import analyze, EXERCISES
from coach_api import coach_bp
from emg_receiver import emg_bp, start_discovery_beacon
from server_auth import allow_browser, auth_required, require_user

ONNX = os.path.join(ROOT, "fitify_pose_gru.onnx")
DATA_DIR = os.path.join(ROOT, "data")
MODEL_PATH = os.path.join(ROOT, "pose_landmarker_full.task")
OUT_DIR = os.path.join(ROOT, "results", "server")
os.makedirs(OUT_DIR, exist_ok=True)

MAX_ANALYSES = max(1, int(os.environ.get("FITIFY_MAX_ANALYSES", "2")))
MAX_UPLOAD_MB = 300
MAX_FRAMES = 360
OVERLAY_DAYS = float(os.environ.get("FITIFY_OVERLAY_DAYS", "30"))
KEEP_JOBS = 200
MAX_PENDING = 4          # jobs queued or running at once; more get HTTP 429

# Why a job failed: a code the app can map, and a message it can show as is.
FAILURES = {
    "unreadable": "That clip could not be read. Try a different video.",
    "no_person": "No person was detected in this clip. Film your whole body "
                 "in good light and try again.",
    "no_reps": "No complete reps were detected. Keep your whole body in frame "
               "and do a few full reps.",
    "error": "Something went wrong while analysing this clip. Please try again.",
}

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = MAX_UPLOAD_MB * 1024 * 1024
app.after_request(allow_browser)   # CORS for the Flutter web build, on every route
app.register_blueprint(emg_bp)     # the ESP32 EMG sensor streams to this same server
app.register_blueprint(coach_bp)

# ---- load the heavy models once, at startup ----
print("loading id_to_label + pose landmarkers ...", flush=True)
_ID_TO_LABEL = json.load(open(os.path.join(DATA_DIR, "id_to_label.json")))
# One landmarker per worker: a landmarker must not run two clips at once.
_LANDMARKERS = queue.Queue()
for _ in range(MAX_ANALYSES):
    _LANDMARKERS.put(make_landmarker(ensure_model(MODEL_PATH)))
_POOL = ThreadPoolExecutor(MAX_ANALYSES, thread_name_prefix="analysis")
print("ready.", flush=True)

# job_id -> {status, stage, progress, uid, result, overlay, overlay_path,
#            reason, error_code, error}
_JOBS = OrderedDict()
_jobs_lock = threading.Lock()


def _ffmpeg_exe():
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return None


def _to_h264(src, dst):
    """Transcode the OpenCV mp4v overlay to H.264 (baseline, yuv420p) so iOS
    AVPlayer plays it. Falls back to the raw file if no ffmpeg is available."""
    exe = _ffmpeg_exe()
    if not exe:
        return src
    try:
        subprocess.run(
            [exe, "-y", "-i", src, "-vcodec", "libx264", "-pix_fmt", "yuv420p",
             "-profile:v", "baseline", "-level", "3.0", "-movflags", "+faststart",
             "-an", dst],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        return dst
    except Exception as e:
        print(f"  ffmpeg transcode failed ({e}); serving raw mp4v", flush=True)
        return src


def _clean(o):
    """Recursively replace NaN/Inf floats with None. Flask's jsonify emits bare
    `NaN`/`Infinity` tokens that Dart's JSON parser rejects, which would fail the
    whole result - so scrub them before sending."""
    if isinstance(o, float):
        return o if math.isfinite(o) else None
    if isinstance(o, dict):
        return {k: _clean(v) for k, v in o.items()}
    if isinstance(o, list):
        return [_clean(v) for v in o]
    return o


def _clampi(v, lo=0, hi=100):
    if v is None or (isinstance(v, float) and not math.isfinite(v)):
        v = lo
    return int(max(lo, min(hi, round(v))))


def _downsample(sig, n=64):
    """Downsample a 1-D signal to at most n points for the app line chart."""
    s = np.asarray(sig, float)
    s = s[~np.isnan(s)] if np.isnan(s).any() else s
    if len(s) == 0:
        return []
    if len(s) <= n:
        return [round(float(v), 2) for v in s]
    idx = np.linspace(0, len(s) - 1, n).astype(int)
    return [round(float(s[i]), 2) for i in idx]


def _metrics_and_issues(res):
    """Turn the raw analyze() result into (radar-metrics, issues) using REAL
    computed numbers - no randomness. Returns (metrics, issues)."""
    kind = res["kind"]
    metrics, issues = [], []

    if kind == "rep":
        avg_rom = res.get("avg_rom", 0.0)
        cons = res.get("rom_consistency", 0.0)
        sym = res.get("symmetry")
        tempo = res.get("avg_tempo", 0.0)
        roms = res.get("rom_pcts", []) or [avg_rom]

        rom_score = _clampi(min(1.0, avg_rom) * 100)
        # The radar shows the same sub-scores the overall form score is built
        # from (models/form_metrics.py), so the two never disagree. A part that
        # could not be measured (for example symmetry on a side-on clip) is left
        # out instead of shown as a made-up 100.
        sub = res.get("sub_scores") or {}
        metrics = [{"label": "Range of Motion", "score": rom_score}] + [
            {"label": label, "score": _clampi(sub[key])}
            for key, label in (("depth", "Depth"), ("lockout", "Lockout"),
                               ("tempo", "Tempo"), ("consistency", "Consistency"),
                               ("symmetry", "Symmetry"))
            if key in sub
        ]
        if avg_rom < 0.85:
            sev = "major" if avg_rom < 0.6 else ("moderate" if avg_rom < 0.75 else "minor")
            issues.append({"title": f"Partial range of motion (~{rom_score}% of full)", "severity": sev})
        if cons > 0.18:
            issues.append({"title": "Reps vary in depth", "severity": "moderate" if cons > 0.28 else "minor"})
        if sym is not None and sym > 14:
            issues.append({"title": f"Left/right imbalance (~{sym:.0f}° apart)", "severity": "major" if sym > 22 else "moderate"})
        if tempo and tempo < 1.0:
            issues.append({"title": "Reps are rushed, add control", "severity": "minor"})

    elif kind == "hold":
        mean_line = res.get("mean_line", 180.0)
        stability = res.get("stability", 0.0)
        dev = res.get("deviation", abs(180 - mean_line))
        hold_s = res.get("hold_seconds", 0.0)

        line_score = _clampi(100 - dev * 2.2)
        stab_score = _clampi(100 - stability * 6)
        endur_score = _clampi(hold_s / 45.0 * 100)     # 45s hold = 100%
        align_score = _clampi(100 - dev * 3.0)
        control_score = _clampi(100 - stability * 4)

        metrics = [
            {"label": "Body Line", "score": line_score},
            {"label": "Stability", "score": stab_score},
            {"label": "Endurance", "score": endur_score},
            {"label": "Alignment", "score": align_score},
            {"label": "Control", "score": control_score},
        ]
        if mean_line < 172:
            issues.append({"title": "Hips sagging below the line", "severity": "moderate"})
        elif mean_line > 188:
            issues.append({"title": "Hips piking up", "severity": "moderate"})
        if stability > 4:
            issues.append({"title": "Body is wobbling", "severity": "moderate" if stability > 7 else "minor"})

    else:  # twist
        n = res.get("rep_count", 0)
        tempo = res.get("tempo", 0.0)
        form = res.get("form_score", 60)
        vol_score = _clampi(n / 20.0 * 100)
        pace_score = _clampi(100 - abs((tempo or 1.2) - 1.2) * 40)
        metrics = [
            {"label": "Rotation Volume", "score": vol_score},
            {"label": "Pace", "score": pace_score},
            {"label": "Form", "score": _clampi(form)},
            {"label": "Rhythm", "score": _clampi((pace_score + form) / 2)},
            {"label": "Range", "score": _clampi(form)},
        ]
        if n < 4:
            issues.append({"title": "Limited rotation volume", "severity": "minor"})

    return metrics, issues


def _result_json(res, conf, job_id):
    kind = res["kind"]
    metrics, issues = _metrics_and_issues(res)
    cfg = EXERCISES[res["exercise"]]

    out = {
        "exercise": res["exercise"],            # slug, e.g. "push-up"
        "confidence": round(float(conf), 3),     # 0..1
        "kind": kind,                            # rep | hold | twist
        "form_score": int(res["form_score"]),    # REAL overall score 0..100
        "unit": res.get("unit"),
        "target": cfg.get("target"),
        "rest": cfg.get("rest"),
        "signal": _downsample(res.get("signal", [])),
        "metrics": metrics,
        "issues": issues,
        "recommendations": res.get("tips", []),
        "overlay_url": f"/video/{job_id}",
        "job_id": job_id,
    }
    if kind == "rep":
        out.update(
            rep_count=int(res.get("rep_count", 0)),
            avg_rom=round(float(res.get("avg_rom", 0.0)), 3),
            avg_tempo=round(float(res.get("avg_tempo", 0.0)), 2),
            symmetry=None if res.get("symmetry") is None else round(float(res["symmetry"]), 1),
            rom_pcts=[round(min(1.2, float(p)) * 100, 0) for p in res.get("rom_pcts", [])],
            tempos=[round(float(t), 2) for t in res.get("tempos", [])],
        )
    elif kind == "hold":
        out.update(
            hold_seconds=round(float(res.get("hold_seconds", 0.0)), 0),
            mean_line=round(float(res.get("mean_line", 0.0)), 0),
            stability=round(float(res.get("stability", 0.0)), 1),
        )
    else:
        out.update(rep_count=int(res.get("rep_count", 0)),
                   tempo=round(float(res.get("tempo", 0.0)), 2))
    return out


def _update(job_id, **fields):
    with _jobs_lock:
        job = _JOBS.get(job_id)
        if job is not None:
            job.update(fields)


def _fail(job_id, code):
    """Final 'failed' state. reason repeats error_code for older app builds."""
    _update(job_id, status="failed", reason=code, error_code=code,
            error=FAILURES[code], overlay="failed")


def _active(job):
    """Still holding (or waiting for) a worker: queued, scoring, or rendering
    the overlay after the score is out."""
    return job["status"] in ("queued", "processing") or job["overlay"] == "rendering"


def _prune_overlays():
    """Overlay videos pile up on disk; old reports then just show no video."""
    cutoff = time.time() - OVERLAY_DAYS * 86400
    for name in os.listdir(OUT_DIR):
        path = os.path.join(OUT_DIR, name)
        try:
            if os.path.getmtime(path) < cutoff:
                os.remove(path)
        except OSError:
            pass


def _run_job(job_id, src_path, tmp_dir, exercise_override):
    """Background worker: score first, then the overlay. Always removes the
    upload, and always leaves the job in a final state."""
    t0 = time.time()
    try:
        landmarker = _LANDMARKERS.get()
        try:
            _update(job_id, status="processing", stage="pose", progress=0.0)
            arr, frames, fps = dense_extract(
                src_path, landmarker, max_frames=MAX_FRAMES,
                on_progress=lambda n, total: _update(job_id, progress=round(n / total, 2)))
        finally:
            _LANDMARKERS.put(landmarker)
        if arr is None:
            _fail(job_id, "unreadable")
            return
        # No pose in the clip: there is nothing real to score (invariant 7).
        if score_failure(arr) == "no_person":
            print(f"[{job_id}] no person detected", flush=True)
            _fail(job_id, "no_person")
            return

        _update(job_id, stage="scoring", progress=1.0)
        if exercise_override and exercise_override in EXERCISES:
            ex, conf = exercise_override, 1.0
        else:
            ex, conf = classify(arr, ONNX, _ID_TO_LABEL)
        res = analyze(arr, ex, fps)
        # No countable reps (or fewer than 2 twists) would get a made-up
        # looking score (invariant 16). A plank hold keeps its own scoring.
        if score_failure(arr, res) == "no_reps":
            print(f"[{job_id}] {ex}: no reps detected", flush=True)
            _fail(job_id, "no_reps")
            return
        payload = _clean(_result_json(res, conf, job_id))
        _update(job_id, status="done", stage="overlay", result=payload, overlay="rendering")
        print(f"[{job_id}] {ex} ({conf:.0%}), score {payload['form_score']} "
              f"in {time.time() - t0:.1f}s, rendering overlay ...", flush=True)

        # The score is out; the video follows.
        raw_mp4 = os.path.join(tmp_dir, f"{job_id}_raw.mp4")
        final_mp4 = os.path.join(OUT_DIR, f"{job_id}.mp4")
        try:
            render_overlay(frames, arr, res, raw_mp4)
            if _to_h264(raw_mp4, final_mp4) != final_mp4:
                shutil.move(raw_mp4, final_mp4)   # tmp_dir is about to be deleted
            _update(job_id, overlay="ready", overlay_path=final_mp4)
        except Exception as e:
            print(f"[{job_id}] overlay render failed: {e}", flush=True)
            _update(job_id, overlay="failed")
        print(f"[{job_id}] done in {time.time() - t0:.1f}s", flush=True)
    except Exception as e:
        print(f"[{job_id}] failed: {e}", flush=True)
        _fail(job_id, "error")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


@app.get("/health")
def health():
    return jsonify(ok=True, model=os.path.basename(ONNX),
                   exercises=list(EXERCISES.keys()))


@app.post("/analyze")
@require_user
def analyze_endpoint():
    if "video" not in request.files:
        return jsonify(error="no video file (field name must be 'video')"), 400
    f = request.files["video"]
    exercise_override = request.form.get("exercise") or None

    job_id = uuid.uuid4().hex[:12]
    # Check the queue and claim a place in one step, so two uploads at once
    # can't both squeeze past the limit.
    with _jobs_lock:
        if sum(1 for j in _JOBS.values() if _active(j)) >= MAX_PENDING:
            return jsonify(error="server busy, try again in a minute",
                           error_code="busy"), 429
        _JOBS[job_id] = dict(status="queued", stage="queued", progress=0.0, uid=g.uid,
                             result=None, overlay="pending", overlay_path=None,
                             reason=None, error_code=None, error=None)
        # Forget the oldest finished jobs; never one that is still running.
        for old in [k for k, j in _JOBS.items() if not _active(j)]:
            if len(_JOBS) <= KEEP_JOBS:
                break
            del _JOBS[old]

    tmp_dir = tempfile.mkdtemp(prefix="fitify_")
    src_path = os.path.join(tmp_dir, "clip.mp4")
    try:
        f.save(src_path)
    except Exception as e:
        print(f"[{job_id}] could not save upload: {e}", flush=True)
        shutil.rmtree(tmp_dir, ignore_errors=True)
        _fail(job_id, "error")
        return jsonify(error="could not save the upload"), 500
    print(f"[{job_id}] received {os.path.getsize(src_path) // 1024} KB", flush=True)
    _prune_overlays()
    _POOL.submit(_run_job, job_id, src_path, tmp_dir, exercise_override)
    return jsonify(job_id=job_id, status="queued"), 202


@app.get("/analyze/<job_id>")
@require_user
def job_status(job_id):
    with _jobs_lock:
        job = dict(_JOBS.get(job_id) or {})
    if not job or (auth_required() and job["uid"] != g.uid):
        return jsonify(error="unknown job"), 404
    return jsonify({k: job[k] for k in ("status", "stage", "progress", "result",
                                        "overlay", "reason", "error_code", "error")})


@app.get("/video/<job_id>")
def video(job_id):
    # Not behind a login: the video player can't always send headers. The
    # 12-character random id is what keeps it private.
    with _jobs_lock:
        job = dict(_JOBS.get(job_id) or {})
    if job and job["overlay"] in ("pending", "rendering"):
        return "", 202
    path = job.get("overlay_path")
    if not path or not os.path.exists(path):
        # _JOBS is in-memory; after a server restart, fall back to the file on
        # disk so overlay videos in older reports keep playing.
        safe = "".join(c for c in job_id if c.isalnum())
        path = os.path.join(OUT_DIR, f"{safe}.mp4")
        if not safe or not os.path.exists(path):
            abort(404)
    return send_file(path, mimetype="video/mp4", conditional=True)


if __name__ == "__main__":
    port = int(os.environ.get("FITIFY_PORT", "8000"))
    print(f"Fitify analysis server on http://0.0.0.0:{port}  "
          f"(login required: {auth_required()})", flush=True)
    start_discovery_beacon(port)   # lets the ESP32 find this laptop on its own
    # Waitress: production server, one process with many threads. One process
    # matters: the EMG stream and sessions live in this process's memory.
    serve(app, host="0.0.0.0", port=port, threads=16,
          max_request_body_size=MAX_UPLOAD_MB * 1024 * 1024)
