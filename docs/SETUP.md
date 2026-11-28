# Setup and running

How to get Fitify running from a fresh clone: the Flutter app, Firebase, the
local analysis server and the optional AI coach key. The EMG sensor and the
hosted (cloud) server have their own guides, linked in sections 7 and 8.

## 1. Prerequisites

| Tool | Version | Needed for |
|---|---|---|
| Flutter SDK | 3.41.5 or newer (Dart 3.11+) | the app |
| Git | any recent | cloning |
| Python | **3.12** | the analysis server and ML scripts |
| Google Chrome | any | Web target, and rendering doc PDFs |
| Android Studio | any recent | Android emulator |
| Xcode (Mac only) | with the matching iOS platform installed | iOS simulator, macOS desktop |
| Firebase CLI | optional | deploying Firestore rules |

Python must be 3.12. MediaPipe does not ship wheels for newer versions (the
system Python on recent macOS is 3.14 and will fail to install it).

Check the Flutter toolchain:

```bash
flutter doctor
```

You only need green checks for the platform you intend to use.

## 2. Clone and install

```bash
git clone https://github.com/VishardMehta/Fitify.git
cd Fitify
flutter pub get
```

## 3. Add the coach key (optional)

The AI coach runs through the analysis server. `scripts/coach_api.py` reads
`GROQ_API_KEY` from the environment or, on a laptop, from `assets/.env`. The key
lives **only on the server**: the app sends the question to `/coach/chat` and
never sees the key. The file is gitignored on purpose (the app still needs it to
exist, because it is declared as an asset).

macOS / Linux:

```bash
printf 'GROQ_API_KEY=\n' > assets/.env
```

Windows (PowerShell):

```powershell
Set-Content -Path assets/.env -Value "GROQ_API_KEY="
```

Without a key the app uses the built-in offline coach. To enable the full AI
coach, create a free key at <https://console.groq.com> and paste it after the
`=`. The server picks it up on the next message. On the hosted server the key
comes from `deploy/.env` instead (see [DEPLOYMENT.md](DEPLOYMENT.md)).

## 4. Firebase

The repository already contains the Firebase client configuration for the
team's shared project (`fitify-975c2`):

- `lib/firebase_options.dart`
- `android/app/google-services.json`
- `ios/Runner/GoogleService-Info.plist`
- `macos/Runner/GoogleService-Info.plist`

These are client identifiers, not secrets; access is protected by the
Firestore security rules. With them, sign-in works out of the box against the
shared project.

**To use your own Firebase project instead:**

```bash
dart pub global activate flutterfire_cli
flutterfire configure        # regenerates the four files above
```

Then in the Firebase console:

1. **Authentication > Sign-in method:** enable Email/Password, and Google if
   you want the Google button.
2. **Firestore Database:** create the database (Native mode).
3. **Deploy the rules** from this repo:

   ```bash
   firebase deploy --only firestore:rules
   ```

   Without this every read and write is denied and the app looks empty after
   signing in.

## 5. Run the app

```bash
flutter devices        # see what is available
```

### Web (quickest)

```bash
flutter run -d chrome
```

### Android emulator

1. Android Studio > Device Manager > Create Device (for example Pixel 7) and
   download a recent system image.
2. Start the emulator and wait for the home screen.
3. `flutter run` (or `flutter run -d emulator-5554` if several devices are
   connected; use the id from `flutter devices`).

### Android physical device

Enable Developer Options and USB debugging, connect, accept the prompt, then
`flutter run`.

### iOS simulator (Mac only)

```bash
open -a Simulator        # Xcode 26 and older
flutter run -d <simulator-udid>
```

On **Xcode 27 and newer**, the Simulator app is replaced by DeviceHub
(`open /Applications/Xcode.app/Contents/Applications/DeviceHub.app`), and the
minimum iOS deployment target is 15.0, which `ios/Podfile` already sets. If
`flutter run` stops with "CocoaPods not installed" (for example an Intel
CocoaPods on an Apple Silicon Mac without Rosetta), build and install with
Xcode's tools instead:

```bash
cd ios && xcodebuild -workspace Runner.xcworkspace -scheme Runner \
  -configuration Debug -sdk iphonesimulator \
  -destination 'id=<simulator-udid>' -derivedDataPath ../build/ios_dd build && cd ..
xcrun simctl install <simulator-udid> build/ios_dd/Build/Products/Debug-iphonesimulator/Runner.app
xcrun simctl launch <simulator-udid> com.vishard.fitify
```

This needs `ios/Pods` from an earlier `pod install`.

The team's working setup is an iPhone 17 simulator. A few things that save time:

- **Xcode refuses to build for any iOS destination until the iOS platform that
  matches your Xcode version is installed** (Xcode > Settings > Components).
- The first cold build can take a long time. If the simulator shuts down during
  it and the install fails with "Unable to lookup in current state: Shutdown",
  boot it and install the already-built app:

  ```bash
  xcrun simctl boot <udid>
  xcrun simctl install <udid> build/ios/iphonesimulator/Runner.app
  xcrun simctl launch <udid> com.vishard.fitify
  ```

- To drive hot reload from another terminal or a script:

  ```bash
  flutter run -d <udid> --pid-file /tmp/fitify.pid
  kill -USR1 $(cat /tmp/fitify.pid)    # hot reload
  kill -USR2 $(cat /tmp/fitify.pid)    # hot restart
  xcrun simctl io <udid> screenshot /tmp/shot.png
  ```

- Edits to `ios/Runner/Info.plist` (permissions, the localhost HTTP exception)
  need a full `flutter run`, not a hot restart.

### Desktop

```bash
flutter run -d macos     # Mac
flutter run -d windows   # Windows
flutter run -d linux     # Linux
```

## 6. The form analysis server

Video analysis runs in a small local Python service, because pose estimation
over every frame is too heavy for a phone. Only Analyze, the online coach and
Muscle Monitoring need it; the rest of the app works without it.

```bash
python3.12 -m venv .venv312
.venv312/bin/pip install -r requirements.txt
.venv312/bin/python scripts/analysis_server.py
```

It loads the models once and prints `ready.`, then serves on port 8000 (set
`FITIFY_PORT` to change it). Check it:

```bash
curl http://127.0.0.1:8000/health
```

The model files it needs are committed at the repo root:
`fitify_pose_gru.onnx`, `pose_landmarker_full.task`, and the label maps in
`data/`.

### Pointing the app at the server

The app reads `kAnalysisServer` from
`lib/data/services/analysis_server_config.dart`. It is platform aware and can be
overridden at build time with `--dart-define=FITIFY_SERVER=<address>`:

| Where the app runs | Address used | Extra setup |
|---|---|---|
| iOS simulator | `http://127.0.0.1:8000` (default) | None. `Info.plist` already allows local HTTP. |
| Web / desktop on the same machine | `http://127.0.0.1:8000` (default) | None |
| Android emulator | `http://10.0.2.2:8000` (default on Android) | None for debug builds (see below) |
| Physical phone | Pass the computer's Wi-Fi address | Same network as the computer: `flutter run --dart-define=FITIFY_SERVER=http://192.168.1.50:8000` |
| Any device, hosted server | Pass the HTTPS address | `flutter run --dart-define=FITIFY_SERVER=https://<address>`, see [DEPLOYMENT.md](DEPLOYMENT.md) |

**Android and plain HTTP.** Debug builds allow cleartext (plain `http://`)
through `android/app/src/debug/AndroidManifest.xml`
(`android:usesCleartextTraffic="true"`), so a laptop server works. **Release
builds keep Android's default and block plain HTTP**, so a release APK needs an
`https://` server address.

When signed in, the app sends its Firebase ID token with every server call. A
laptop server ignores it; the hosted server requires it.

For a demo, put the computer and phone on a network you control (a phone
hotspot or travel router). Campus Wi-Fi often isolates clients from each other.

If the server is not running, the app says "Analysis unavailable", keeps the
selected clip, and lets you retry. It never invents a result.

## 7. The EMG muscle sensor (optional)

The Muscle Monitoring feature needs the wearable sensor (ESP32 + Muscle BioAmp
Patchy). Build and flash it with [`hardware/BUILD_GUIDE.md`](../hardware/BUILD_GUIDE.md);
the design is in [EMG_HARDWARE.md](EMG_HARDWARE.md). On a laptop, start
`scripts/analysis_server.py` (it already includes the EMG routes) and leave
`FITIFY_SERVER_URL` unset in the sensor's `config.h`: the server announces itself
on the network and the sensor finds it. Without a sensor the app shows it as
offline, and nothing else is affected.

## 8. Hosted server (optional)

To run the server in the cloud (Docker, Caddy HTTPS, AWS) so the app works
without a laptop nearby, follow [DEPLOYMENT.md](DEPLOYMENT.md).

## 9. Tests and checks

```bash
flutter analyze
flutter test
```

See [DEVELOPMENT.md](DEVELOPMENT.md) for what the tests cover.

## 10. Release builds

```bash
flutter build apk --release --dart-define=FITIFY_SERVER=https://<address>   # Android (needs HTTPS)
flutter build ios      # iOS (Mac only)
flutter build web
flutter build macos
flutter build windows
flutter build linux
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| Signed in but everything is empty | Deploy the Firestore rules and check the sign-in provider is enabled. |
| "Analysis unavailable" in Analyze | Start the analysis server (section 6), or pass the hosted address with `--dart-define=FITIFY_SERVER=...`, and check the address for your platform. |
| `pip install mediapipe` fails | You are not on Python 3.12. Recreate the venv with `python3.12`. |
| `.venv312/bin/python: bad CPU type in executable` | The venv was built from an Intel (x86_64) Python and this Apple Silicon Mac has no Rosetta (a macOS update can remove it). Either install Rosetta (`softwareupdate --install-rosetta --agree-to-license`) or delete `.venv312` and recreate it with an arm64 Python 3.12 (python.org installer or `/opt/homebrew`), then reinstall `requirements.txt`. |
| `flutter devices` shows nothing | Start an emulator/simulator, or use `flutter run -d chrome`. |
| `flutter` not found | Add the Flutter `bin` directory to your PATH and restart the terminal. |
| Flutter says `Bad CPU type in executable` | The Flutter cache is an Intel build. Move `/usr/local/share/flutter/bin/cache` aside and run `flutter --version` to download the Apple Silicon one. |
| iOS: "iOS XX is not installed" / no destinations | Install the matching iOS platform in Xcode > Settings > Components. |
| git: "You have not agreed to the Xcode license agreements" | Run `sudo xcodebuild -license accept` once. As a temporary workaround: `DEVELOPER_DIR=/Library/Developer/CommandLineTools git <command>`. |
| Console shows `Infinity or NaN toInt` from the glass layer | Known, non-fatal, caught by the framework. Comes from a `LiquidPanel` measured without bounds. See [DESIGN_SYSTEM.md](DESIGN_SYSTEM.md). |
| Impeller `SetInheritedOpacity` warnings | Known, harmless rendering validation noise from the glass shader. |
| Overlay video will not play on iOS | The server transcodes to H.264 via `imageio-ffmpeg`; make sure it is installed in the venv. |
