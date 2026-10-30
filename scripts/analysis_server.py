"""
Fitify — local analysis server.

The Flutter app (running in the iOS simulator) can't spawn Python, so it POSTs the
recorded clip here. This server runs the SAME pipeline as shadow_trainer.py
(MediaPipe landmarks -> GRU exercise classifier -> form_metrics.analyze ->
skeleton/rep-counter overlay) and returns the REAL result as JSON, plus a URL to
the overlay video (skeleton + live rep counter + joint-angle HUD).

Run (before demoing the app):
    .venv312/bin/python scripts/analysis_server.py
    # serves on http://0.0.0.0:8000  — reachable from the iOS simulator at 127.0.0.1

Endpoints:
    GET  /health              -> {"ok": true, "model": "..."}
    POST /analyze  (video=@)  -> full analysis JSON (see _result_json)
    GET  /video/<job_id>      -> the H.264 overlay .mp4
    /emg/...                  -> EMG sensor stream (see emg_receiver.py)
"""
import os
import sys
import json
import math
import uuid
import time
import tempfile
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, ROOT)

import numpy as np
from flask import Flask, request, jsonify, send_file, abort

from extract_landmarks import ensure_model, make_landmarker
from shadow_trainer import dense_extract, classify, render_overlay
from models.form_metrics import analyze, EXERCISES
from emg_receiver import emg_bp, enable_keep_alive

ONNX = os.path.join(ROOT, "fitify_pose_gru.onnx")
DATA_DIR = os.path.join(ROOT, "data")
MODEL_PATH = os.path.join(ROOT, "pose_landmarker_full.task")
OUT_DIR = os.path.join(ROOT, "results", "server")
os.makedirs(OUT_DIR, exist_ok=True)

app = Flask(__name__)
app.register_blueprint(emg_bp)   # the ESP32 EMG sensor streams to this same server

# ---- load the heavy models once, at startup ----
print("loading id_to_label + pose landmarker ...", flush=True)
_ID_TO_LABEL = json.load(open(os.path.join(DATA_DIR, "id_to_label.json")))
_LANDMARKER = make_landmarker(ensure_model(MODEL_PATH))
print("ready.", flush=True)

# job_id -> overlay mp4 path
_JOBS = {}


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
    whole result — so scrub them before sending."""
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
    computed numbers — no randomness. Returns (metrics, issues)."""
    kind = res["kind"]
    metrics, issues = [], []

    if kind == "rep":
        avg_rom = res.get("avg_rom", 0.0)
        cons = res.get("rom_consistency", 0.0)
        sym = res.get("symmetry")
        tempo = res.get("avg_tempo", 0.0)
        roms = res.get("rom_pcts", []) or [avg_rom]

        rom_score = _clampi(min(1.0, avg_rom) * 100)
        depth_score = _clampi(min(1.0, max(roms)) * 100)
        cons_score = _clampi(max(0.0, 1 - cons / 0.35) * 100)
        sym_score = 100 if sym is None else _clampi(max(0.0, 1 - sym / 25) * 100)
        # ideal tempo ~2.0s; penalise both rushed and grindy
        tempo_score = _clampi(100 - abs((tempo or 2.0) - 2.0) * 32)

        metrics = [
            {"label": "Range of Motion", "score": rom_score},
            {"label": "Depth", "score": depth_score},
            {"label": "Consistency", "score": cons_score},
            {"label": "Symmetry", "score": sym_score},
            {"label": "Tempo", "score": tempo_score},
        ]
        if avg_rom < 0.85:
            sev = "major" if avg_rom < 0.6 else ("moderate" if avg_rom < 0.75 else "minor")
            issues.append({"title": f"Partial range of motion (~{rom_score}% of full)", "severity": sev})
        if cons > 0.18:
            issues.append({"title": "Reps vary in depth", "severity": "moderate" if cons > 0.28 else "minor"})
        if sym is not None and sym > 14:
            issues.append({"title": f"Left/right imbalance (~{sym:.0f}° apart)", "severity": "major" if sym > 22 else "moderate"})
        if tempo and tempo < 1.0:
            issues.append({"title": "Reps are rushed — add control", "severity": "minor"})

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


@app.get("/health")
def health():
    return jsonify(ok=True, model=os.path.basename(ONNX),
                   exercises=list(EXERCISES.keys()))


@app.post("/analyze")
def analyze_endpoint():
    if "video" not in request.files:
        return jsonify(error="no video file (field name must be 'video')"), 400
    f = request.files["video"]
    exercise_override = request.form.get("exercise") or None

    job_id = uuid.uuid4().hex[:12]
    tmp_dir = tempfile.mkdtemp(prefix="fitify_")
    src_path = os.path.join(tmp_dir, "clip.mp4")
    f.save(src_path)
    t0 = time.time()
    print(f"[{job_id}] received {os.path.getsize(src_path)//1024} KB, extracting ...", flush=True)

    arr, frames, fps = dense_extract(src_path, _LANDMARKER, max_frames=360)
    if arr is None:
        return jsonify(error="could not read video"), 422

    if exercise_override and exercise_override in EXERCISES:
        ex, conf = exercise_override, 1.0
    else:
        ex, conf = classify(arr, ONNX, _ID_TO_LABEL)
    print(f"[{job_id}] {ex} ({conf:.0%}) in {time.time()-t0:.1f}s, analyzing ...", flush=True)

    res = analyze(arr, ex, fps)

    # overlay video (skeleton + rep counter + angle HUD)
    raw_mp4 = os.path.join(tmp_dir, f"{job_id}_raw.mp4")
    final_mp4 = os.path.join(OUT_DIR, f"{job_id}.mp4")
    try:
        render_overlay(frames, arr, res, raw_mp4)
        _JOBS[job_id] = _to_h264(raw_mp4, final_mp4)
    except Exception as e:
        print(f"[{job_id}] overlay render failed: {e}", flush=True)
        _JOBS[job_id] = None

    payload = _result_json(res, conf, job_id)
    if _JOBS[job_id] is None:
        payload["overlay_url"] = None
    print(f"[{job_id}] done in {time.time()-t0:.1f}s "
          f"(score {payload['form_score']}, {payload.get('rep_count', payload.get('hold_seconds'))})", flush=True)
    return jsonify(_clean(payload))


@app.get("/video/<job_id>")
def video(job_id):
    path = _JOBS.get(job_id)
    if not path or not os.path.exists(path):
        # _JOBS is in-memory; after a server restart, fall back to the file on
        # disk so overlay videos in older reports keep playing.
        safe = "".join(c for c in job_id if c.isalnum())
        candidate = os.path.join(OUT_DIR, f"{safe}.mp4")
        if safe and os.path.exists(candidate):
            path = candidate
        else:
            abort(404)
    return send_file(path, mimetype="video/mp4", conditional=True)


if __name__ == "__main__":
    enable_keep_alive()   # the ESP32 reuses one connection for its EMG packets
    port = int(os.environ.get("FITIFY_PORT", "8000"))
    print(f"Fitify analysis server on http://0.0.0.0:{port}  (iOS sim -> 127.0.0.1:{port})", flush=True)
    app.run(host="0.0.0.0", port=port, threaded=True)
