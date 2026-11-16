# Deployment

How to put Fitify online for the capstone demo. This covers everything except
the EMG sensor: on a hosted server the Muscle Monitoring screen shows the sensor
as offline, which is expected for now.

## What runs where

| Part | Where it runs |
|---|---|
| Accounts and user data | Firebase (already live, nothing to deploy) |
| Video analysis and AI coach | One Docker server, this guide |
| App | Release APK, pointed at the server's address |

No AWS credentials are needed. The server only needs a Groq key. It checks
Firebase logins with Google's public keys, so it needs no Firebase service
account either.

## Server size

The demo runs on AWS EC2 in Mumbai (`ap-south-1`), on a free-plan
`c7i-flex.large` (2 vCPU, 4 GB RAM) with 30 GB of gp3 disk and a 2 GB swap
file. It runs on CPU, so no GPU is needed. The server uses about 350 MB when
idle. Each clip being analysed uses a full core or more, so with 2 vCPU
`FITIFY_MAX_ANALYSES` is 1 and extra clips wait in a queue. On a 4 vCPU
machine, set it to 2.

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

# 2. Fill in the settings (only you can read this file)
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

- `deploy/.env` holds the Groq key. It is gitignored and stays on the server.
- `FITIFY_REQUIRE_AUTH=1` is on by default in the image. Don't turn it off.
- If the Groq key leaks, make a new one, update `deploy/.env`, then run
  `sudo docker compose up -d`.
- Stop the server after the demo if it is billed by the hour. Stopping may not
  end all charges, because some providers still bill for the disk.

## Adding the sensor later

The ESP32 would post to the hosted server instead of the laptop. That needs
firmware changes first (HTTPS, and sending `X-Device-Key`), and the real-time
stream over the internet has not been tested.
