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

About 4 vCPU and 8 GB RAM, in a region close to the users. The server uses about
650 MB when idle and runs on CPU, so no GPU is needed. Each clip being analysed
uses a full core or more, which is why `FITIFY_MAX_ANALYSES` stays at 2 here.
Extra clips wait in a queue.

Open ports 80 and 443 in the provider's firewall. Port 8000 stays closed.

## First deploy

On a fresh Ubuntu server:

```bash
# 1. Install Docker
curl -fsSL https://get.docker.com | sudo sh

# 2. Get the code
git clone <repo-url> fitify
cd fitify/deploy

# 3. Fill in the settings
cp .env.example .env
nano .env

# 4. Start it (the first build takes a few minutes)
sudo docker compose up -d --build

# 5. Check it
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

```bash
cd fitify
git pull
cd deploy
sudo docker compose up -d --build
```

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
