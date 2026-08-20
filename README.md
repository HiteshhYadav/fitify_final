# Fitify : AI-Driven Virtual Fitness Trainer Using Pose Estimation and Muscle Signal Analysis


Fitify is a cross-platform fitness application built with Flutter. It generates a
personalised training program from a short onboarding questionnaire, guides the
user through workouts day by day, analyses exercise form from an uploaded video,
and includes an AI coach for questions about training and nutrition.

The interface uses an Apple-style "liquid glass" design with a light theme by
default and an optional dark theme that can be toggled in Settings.

## Features

- Accounts with Firebase Authentication (email/password and Google). Each user's
  data is stored per `uid` in Cloud Firestore, so signing in on any device
  restores that account's profile, plan, history, reports, and chat.
- Personalised 28-day training program, organised into stages and a day-by-day
  timeline. Completed days collapse automatically so the plan opens on the
  current day, and finishing a session advances to the next day immediately.
- Discover dashboard with current streak, weekly completion, a Mon-to-Sun
  activity strip, recent form-analysis results, personalised recommendations,
  and a searchable workout library.
- Video form analysis for twelve exercises (upload from Photos or Files, or
  record up to sixty seconds). Detection, rep counting and form scoring are done
  by a real pose classifier - see "Form analysis server" below.
- AI coach chat. With a free API key it gives personalised answers using the
  signed-in user's profile, plan and progress; without one it runs an offline
  rule-based assistant so the app always works.
- Light and dark themes, metric and imperial units, and onboarding that adapts
  the plan to the user's goals, experience, and preferred activities.

All dashboard numbers come from the user's own saved data. Nothing is mocked:
when there is no data yet, the app shows an empty state instead of a fake value.

## Tech stack

- Flutter 3.41.5 (Dart 3.x)
- State management: `provider`
- Auth and cloud data: `firebase_core`, `firebase_auth`, `cloud_firestore`,
  `google_sign_in`
- Local storage: `shared_preferences`
- Networking: `http`
- Configuration: `flutter_dotenv`
- Fonts: `google_fonts`
- Media: `image_picker`, `file_picker`, `video_player`, `share_plus`
- Visual effects: `liquid_glass_renderer`
- Form analysis service: Python (Flask, ONNX Runtime, MediaPipe)

## Supported platforms

Android, iOS, Web, macOS, Linux, and Windows are all supported from the single
codebase. The easiest way to try the app on any laptop is the Web target
(Google Chrome). iOS and macOS builds require a Mac.

## Prerequisites

Install these before running the app:

1. Flutter SDK 3.41.5 or newer. Follow the official guide for your operating
   system: https://docs.flutter.dev/get-started/install
2. Git.
3. One of the following run targets:
   - Google Chrome, for the Web target (works on Windows, macOS, and Linux).
   - Android Studio, for the Android emulator (works on Windows, macOS, Linux).
   - Xcode, for the iOS Simulator or macOS desktop (Mac only).

After installing, confirm the toolchain is healthy:

```bash
flutter doctor
```

Resolve any items marked with an x for the platform you intend to use. A few
green checks are enough; you do not need every platform configured.

## Setup

```bash
# 1. Clone the repository
git clone https://github.com/VishardMehta/Fitify.git
cd Fitify

# 2. Install dependencies
flutter pub get

# 3. Create the local config file (required, see below)
```

### Required: create the configuration file

The app reads an `assets/.env` file at startup. This file is intentionally not
committed to the repository, so you must create it once after cloning. The build
will fail if the file is missing, because it is declared as an asset.

Create a file at `assets/.env` with the following content:

```
GROQ_API_KEY=
```

Leaving the key empty is fine. The app will run with the built-in offline coach.
To enable the full AI coach, paste a free Groq API key after the equals sign (see
the "AI coach" section below).

On macOS and Linux you can create the file from the terminal:

```bash
mkdir -p assets
printf 'GROQ_API_KEY=\n' > assets/.env
```

On Windows (PowerShell):

```powershell
New-Item -ItemType Directory -Force assets | Out-Null
Set-Content -Path assets/.env -Value "GROQ_API_KEY="
```

### Required: Firebase configuration

Sign-in and cloud sync need the Firebase config files for your own project.
These are not committed either. Using the Firebase CLI:

```bash
dart pub global activate flutterfire_cli
flutterfire configure
```

That writes `lib/firebase_options.dart`, `android/app/google-services.json`, and
`ios/Runner/GoogleService-Info.plist`.

Then, in the Firebase console for the project:

1. Authentication -> Sign-in method: enable **Email/Password** (and **Google** if
   you want the Google button to work).
2. Firestore Database: create the database in Native mode.
3. Deploy the access rules from this repository, so each user can only read and
   write their own document tree:

   ```bash
   firebase deploy --only firestore:rules
   ```

   Without this step every read and write is denied and the app will look empty
   after signing in.

## Running the app

List the devices Flutter can currently see:

```bash
flutter devices
```

Then run on the target you want. The sections below explain how to set up each
one.

### Web (recommended for the quickest start)

No emulator is needed. This works on Windows, macOS, and Linux as long as Chrome
is installed.

```bash
flutter run -d chrome
```

### Android emulator (Windows, macOS, or Linux)

An emulator is a virtual Android phone that runs on your computer, so a physical
phone is not required.

1. Install Android Studio.
2. Open Android Studio and go to the Device Manager (Tools menu, or the
   "More Actions" menu on the welcome screen).
3. Choose "Create Device", pick a phone such as Pixel 7, then select and
   download a system image (a recent stable Android version). Finish the wizard.
4. Press the play button next to the new device to start the emulator and wait
   for it to fully boot to the home screen.
5. With the emulator running, start the app:

   ```bash
   flutter run
   ```

   If more than one device is connected, target the emulator explicitly:

   ```bash
   flutter run -d emulator-5554
   ```

   (Use the exact id shown by `flutter devices`.)

### Android physical device

1. On the phone, enable Developer Options, then turn on USB debugging.
2. Connect the phone by USB and accept the debugging prompt.
3. Run `flutter run`.

### iOS Simulator (Mac only)

1. Install Xcode from the App Store.
2. Open the simulator with `open -a Simulator`, or run the app and let Flutter
   launch it.
3. Run the app:

   ```bash
   flutter run
   ```

### Desktop (macOS, Windows, Linux)

```bash
flutter run -d macos     # on a Mac
flutter run -d windows   # on Windows
flutter run -d linux     # on Linux
```

## Form analysis server

Video form analysis runs a real pose classifier, which is too heavy for the
phone, so the app uploads the clip to a small local service. Start it before
using the Analyze tab:

```bash
python -m venv .venv312
.venv312/bin/pip install -r requirements.txt
.venv312/bin/python scripts/analysis_server.py     # serves on port 8000
```

The app posts the clip to `http://127.0.0.1:8000/analyze` and plays back the
returned skeleton-overlay video. On the iOS Simulator this address reaches the
host machine; on a physical device, point `kAnalysisServer` in
`lib/features/app/providers/analysis_provider.dart` at your computer's LAN IP.

If the service is not running the app says so plainly and keeps the selected
clip so it can be retried. It never invents a result. Every other part of the
app works without it.

## AI coach (optional)

The AI coach works in two modes:

- Without a key: an offline, rule-based assistant. No setup, always available.
- With a key: a personalised assistant that uses the user's profile and plan.

To enable the full coach, create a free account at https://console.groq.com,
generate an API key, and place it in `assets/.env`:

```
GROQ_API_KEY=your_key_here
```

Then restart the app. Note that an API key placed in a client app is visible to
anyone who inspects the build; this is acceptable for a demo or class project,
but for production the request should be routed through a small server.

## Building release artifacts

```bash
flutter build apk      # Android
flutter build ios      # iOS (Mac only)
flutter build web      # Web
flutter build macos    # macOS
flutter build windows  # Windows
flutter build linux    # Linux
```

## Project structure

```
lib/
  core/
    navigation/        App routing
    theme/             Colors, text styles, light and dark themes
    widgets/           Shared widgets, including the liquid-glass surfaces
  data/
    models/            Plan, workout, profile, and analysis models
    repositories/      Workout, analysis, and assistant data sources
    services/          Plan engine, local storage, coach copy
  features/
    auth/              Auth gate and login screen
    onboarding/        First-run onboarding flow
    app/               Main app: tabs, screens, providers, widgets
  main.dart            Entry point and provider wiring
  firebase_options.dart  Generated by flutterfire (not committed)

assets/
  .env                 Local configuration (not committed)

scripts/               Python: analysis server, training, evaluation
models/                Python: network definitions, dataset, form metrics
firestore.rules        Per-user access rules (deploy before first sign-in)
test/                  Unit tests
```

Cloud data is stored per signed-in user:

```
users/{uid}/
  profile                  Onboarding answers
  planProgress             Start date and completed days
  workoutHistory/{id}      Sessions performed, with exercise-level detail
  analysisHistory/{id}     Form reports, metrics, and overlay video reference
  chats/{id}               AI coach conversation
```

## Machine-learning component

The pose-based exercise classifier and the "Shadow Trainer" form-analysis tool
are a separate Python pipeline. Setup and training instructions are documented
in `README_ML.md`.

A bidirectional GRU over MediaPipe pose landmarks classifies twelve exercises
and is exported to ONNX (`fitify_pose_gru.onnx`) for inference. Form metrics
(reps or hold time, range of motion, tempo, left/right symmetry) are derived
from the joint angles and combined into the 0-100 score shown in the report.

Only the Analyze tab depends on this pipeline, through the local service
described above. The rest of the app runs without it.

## Troubleshooting

- Build fails with a message about a missing `assets/.env`: create the file as
  described in the Setup section.
- `flutter devices` shows nothing: start an emulator or simulator first, or use
  `flutter run -d chrome` for the Web target.
- After installing Flutter, run `flutter doctor` and address the items flagged
  for your platform.
- If a command cannot find `flutter`, ensure the Flutter `bin` directory is on
  your system PATH and restart the terminal.
- Signed in but everything looks empty: deploy the Firestore rules
  (`firebase deploy --only firestore:rules`) and confirm the sign-in provider is
  enabled in the Firebase console.
- "Analysis unavailable" in the Analyze tab: start the form analysis server.

## License

This project is private and intended for educational use.
