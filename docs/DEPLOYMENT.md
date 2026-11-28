# Deployment

How to put Fitify online for the capstone demo. This covers the server (video
analysis, AI coach and the EMG stream), the release APK, and how to point the
EMG sensor at the hosted server.

## What runs where

| Part | Where it runs |
|---|---|
| Accounts and user data | Firebase (already live, nothing to deploy) |
| Video analysis, AI coach, EMG stream | One Docker server (the analysis server plus Caddy for HTTPS), this guide |
| App | Release APK, pointed at the server's address |
| EMG sensor | The ESP32, set to post to the server's address (see "Connecting the sensor") |

No AWS credentials are needed. The server only needs a Groq key. It checks
Firebase logins with Google's public keys, so it needs no Firebase service
account either.

## Server size

The demo runs on AWS EC2 in Mumbai (`ap-south-1`), on a free-plan
`c7i-flex.large` (2 vCPU, 4 GB RAM) with 30 GB of gp3 disk and a 2 GB swap
file. It runs on CPU, so no GPU is needed. The server uses about 350 MB when
idle. Each clip being analysed uses a full core or more, so with 2 vCPU
`FITIFY_MAX_ANALYSES` is 1 and extra clips wait in a queue (the server refuses
new clips with `429` once 4 are queued or running). On a 4 vCPU machine, set it
to 2. `deploy/docker-compose.yml` also caps the server container at 3500 MB, so
a runaway clip is stopped instead of freezing the machine.

Measured on this server: the sample clip (1.2 MB) uploads in about 1 s, the
score is ready in about 17 s and the overlay video in about 20 s.

Open ports 80 and 443 to everyone in the security group. Allow SSH (22) only
from your own IP. Port 8000 stays closed.

## First deploy

The GitHub repo is private, so the server gets only the files it needs, copied
from your laptop over SSH. No GitHub login is stored on the server.

On the new Ubuntu 24.04 server:

```bash
# 1. Swap (helps a 4 GB machine) and Docker from Ubuntu's own packages
sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile
sudo mkswap /swapfile && sudo swapon /swapfile
echo "/swapfile none swap sw 0 0" | sudo tee -a /etc/fstab
sudo apt-get update && sudo apt-get install -y docker.io docker-compose-v2
sudo systemctl enable --now docker
```

From the repo folder on your laptop (Git Bash), copy the server files:

```bash
git archive --format=tar HEAD Dockerfile .dockerignore requirements-server.txt \
  fitify_pose_gru.onnx pose_landmarker_full.task data/id_to_label.json \
  models/__init__.py models/form_metrics.py models/emg_signal.py \
  scripts/analysis_server.py scripts/shadow_trainer.py scripts/extract_landmarks.py \
  scripts/emg_receiver.py scripts/coach_api.py scripts/server_auth.py deploy \
  | ssh -i ~/.ssh/fitify-key.pem ubuntu@<server-ip> 'mkdir -p ~/fitify && tar -x -C ~/fitify'
```

Back on the server:

```bash
cd ~/fitify/deploy

# 2. Fill in the settings (only you can read this file), see the table below
cp .env.example .env && chmod 600 .env
nano .env

# 3. Start it (the first build takes about 10 minutes on 2 vCPU)
sudo docker compose up -d --build

# 4. Check it
curl https://<your-address>/health
```

The last command should return JSON. If it fails, read the logs:

```bash
sudo docker compose logs -f
```

Video analysis and the coach need a login, so a `401` from those routes in a
browser or `curl` means the server is working as designed.

## Settings in `deploy/.env`

| Variable | Meaning |
|---|---|
| `FITIFY_DOMAIN` | The server's public address, **without** `https://`. Caddy gets and renews the HTTPS certificate for it. With no domain, use the server's IP with dashes plus `.sslip.io`, for example `203-0-113-10.sslip.io`. Compose refuses to start without it. |
| `GROQ_API_KEY` | Key for the AI coach. Compose refuses to start without it. |
| `FITIFY_DEVICE_KEY` | Long random text (`openssl rand -hex 32`). Only a sensor that sends it in the `X-Device-Key` header can post EMG data. **Compose refuses to start with it empty**, so strangers can never post. Use the same value in the sensor's `config.h`. |
| `FITIFY_MAX_ANALYSES` | Clips analysed at once. **1 on 2 vCPU**, 2 on 4 vCPU. Each clip in flight can hold up to about 800 MB. |

Set inside the Docker image (`Dockerfile`), not in `.env`:

| Variable | Value | Why |
|---|---|---|
| `FITIFY_REQUIRE_AUTH` | `1` | Every route except `/health`, `/video` and `/emg/ingest` needs a Firebase login. Don't turn it off. |
| `FITIFY_EMG_BEACON` | `0` | Turns off the UDP discovery broadcast. It only helps on a laptop's own Wi-Fi; a cloud server has no sensor next to it. |
| `FITIFY_PORT` | `8000` | Caddy forwards to it inside Docker. The port is not opened to the internet. |

`FITIFY_FIREBASE_PROJECT` (default `fitify-975c2`) is the Firebase project whose
logins the server accepts. Change it only if the team moves to another Firebase
project.

## About the image

- **Python 3.11 on purpose.** The `Dockerfile` starts from `python:3.11-slim`
  and installs the exact versions in `requirements-server.txt` (MediaPipe 1.2.0,
  OpenCV, ONNX Runtime, NumPy 2.4, Waitress and so on, no PyTorch). MediaPipe is
  the package that limits the Python version: it only ships wheels for some
  versions, which is also why development needs 3.12 and not the newest Python.
  If you change the Python version, rebuild and check that
  `pip install -r requirements-server.txt` still works before deploying.
- **One process.** The server runs under Waitress as a single process, because
  the EMG stream and sessions are held in memory. Do not scale it to several
  copies.
- **No secrets in the image.** `.dockerignore` only lets the needed files in, so
  `assets/.env` and signing keys cannot end up in it.
- **`/video/<job_id>` is not behind the login, by design.** The overlay video
  player cannot always send the login header. The 12-character random job id is
  what keeps a video private, so don't post overlay links publicly.

## Build the app

The app must be told the server's address when it is built:

```bash
flutter build apk --release --dart-define=FITIFY_SERVER=https://<your-address>
```

The result is `build/app/outputs/flutter-apk/app-release.apk`. Release builds
refuse plain `http://`, so the address must be `https://`.

The build needs `android/key.properties` and `android/app/fitify-release.jks`.
They are not in git. Keep the backup safe: a lost key means people must
uninstall the app before they can install a new version.

Google sign-in depends on this key's SHA-1 being in the Firebase console.

## Updating the server

Commit the change, run the same `git archive ... | ssh ...` copy as above (it
overwrites the old files and leaves `deploy/.env` alone), then on the server:

```bash
cd ~/fitify/deploy
sudo docker compose up -d --build
```

If SSH times out, your public IP has probably changed (a new Wi-Fi network,
or a campus network that switches between several IPs). Add your current IP
to the SSH rule in the EC2 security group.

A restart cancels any clip being analysed, so avoid it during a demo. Overlay
videos survive restarts because they live in a Docker volume. They are deleted
after 30 days (`FITIFY_OVERLAY_DAYS`).

## Keeping the demo safe

- `deploy/.env` holds the Groq key and the device key. It is gitignored and
  stays on the server.
- `FITIFY_REQUIRE_AUTH=1` is on by default in the image. Don't turn it off.
- If the Groq key leaks, make a new one, update `deploy/.env`, then run
  `sudo docker compose up -d`. If the device key leaks, make a new one with
  `openssl rand -hex 32`, update both `deploy/.env` and the sensor's `config.h`,
  then restart the server and re-flash the sensor.
- Stop the server after the demo if it is billed by the hour. Stopping may not
  end all charges, because some providers still bill for the disk.

## Connecting the sensor

The ESP32 can post to the hosted server. The firmware supports `https://` (it
checks the certificate against the Let's Encrypt roots in
`hardware/fitify_emg/le_roots.h`) and sends the `X-Device-Key` header. In
`hardware/fitify_emg/config.h` (copy of `config.example.h`, gitignored) set:

```c
#define FITIFY_SERVER_URL "https://<your-address>"   // no trailing slash
#define FITIFY_DEVICE_KEY "<the same value as FITIFY_DEVICE_KEY in deploy/.env>"
```

The sensor reaches the server through the Wi-Fi hotspot's internet, so the
hotspot must be 2.4 GHz and have mobile data. With a fixed URL the firmware
sends 1000 samples per packet, 2 packets a second. The server does not
broadcast its address in the cloud (`FITIFY_EMG_BEACON=0`), so a hosted sensor
always needs the URL above. For a laptop server, leave `FITIFY_SERVER_URL`
unset instead (see [`hardware/BUILD_GUIDE.md`](../hardware/BUILD_GUIDE.md)).

A wrong key gets `403 unknown device`. If the connection is weak, the sensor
queues about 4 s of samples and counts what it could not send; the app's
Muscle Monitoring screen shows the sensor offline if no packet arrives for 2 s.
