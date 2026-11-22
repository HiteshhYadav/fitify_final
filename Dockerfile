# Fitify analysis server (video analysis + AI coach). Runs anywhere Docker does.
# Nothing secret is baked in: pass GROQ_API_KEY when starting the container.
FROM python:3.11-slim

# System libraries OpenCV and MediaPipe load at runtime.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       libgl1 libglib2.0-0 libegl1 libgles2 libportaudio2 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY requirements-server.txt .
RUN pip install --no-cache-dir -r requirements-server.txt

COPY fitify_pose_gru.onnx pose_landmarker_full.task ./
COPY data/id_to_label.json data/
COPY models/__init__.py models/form_metrics.py models/emg_signal.py models/
COPY scripts/analysis_server.py scripts/shadow_trainer.py scripts/extract_landmarks.py \
     scripts/emg_receiver.py scripts/coach_api.py scripts/server_auth.py scripts/

# Runs as a normal user. results/ holds the overlay videos.
RUN useradd -m -u 1000 fitify && mkdir -p results && chown -R fitify /app
USER fitify

ENV PYTHONUNBUFFERED=1 \
    FITIFY_PORT=8000 \
    FITIFY_REQUIRE_AUTH=1 \
    FITIFY_EMG_BEACON=0

EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s \
    CMD python -c "import os,urllib.request as u; u.urlopen('http://127.0.0.1:'+os.environ['FITIFY_PORT']+'/health',timeout=4)"

CMD ["python", "scripts/analysis_server.py"]
