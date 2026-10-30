# Fitify : AI-Driven Virtual Fitness Trainer Using Pose Estimation and Muscle Signal Analysis

Fitify is a cross-platform fitness app built with Flutter. It writes a
personalised 28-day training program from a short questionnaire, guides the
user through each day's workout, analyses exercise form from an uploaded
video using a trained pose classifier, and includes an AI coach that knows the
user's own plan and progress.

Every number on screen comes from the user's own data or a real model run.
Nothing is mocked: when there is no data yet, the app shows an empty state.

## Features

- **Accounts and cloud sync.** Email/password and Google sign-in via Firebase.
  Each user's profile, plan progress, workout history, analysis reports and
  coach chat are stored under their own uid in Firestore.
- **Personalised 28-day program.** A deterministic plan engine builds a
  day-by-day timeline in four stages. Finishing a session marks the day done
  and immediately activates the next one.
- **Video form analysis.** Upload or record a clip of one of 12 exercises.
  MediaPipe extracts the skeleton, a Bi-GRU classifier (95.1% held-out test
  accuracy, 1.9 MB ONNX) identifies the exercise, and a metrics module scores
  range of motion, consistency, symmetry and tempo into a 0-100 form score with
  a skeleton-overlay video.
- **Discover dashboard.** Current streak, weekly completion, a Mon-to-Sun
  activity strip, recent analyses and recommendations ranked from the user's
  goals and preferences (gender is deliberately not used).
- **AI coach.** Personalised answers through the Groq API when a key is set;
  an offline rule-based coach otherwise, so the feature never breaks.
- **Polish.** Apple-style liquid-glass UI, light theme by default with an
  optional dark theme, metric and imperial units.

## Quick start

```bash
git clone https://github.com/VishardMehta/Fitify.git
cd Fitify
flutter pub get
printf 'GROQ_API_KEY=\n' > assets/.env      # required file; key is optional
flutter run -d chrome                        # or any device from `flutter devices`
```

For video analysis, start the local analysis server in a second terminal:

```bash
python3.12 -m venv .venv312
.venv312/bin/pip install -r requirements.txt
.venv312/bin/python scripts/analysis_server.py   # serves on port 8000
```

Full setup (Firebase, emulators, iOS simulator, physical devices,
troubleshooting) is in **[docs/SETUP.md](docs/SETUP.md)**.

## Documentation

| Doc | What it covers |
|---|---|
| [docs/README.md](docs/README.md) | Documentation index and suggested reading order |
| [docs/SETUP.md](docs/SETUP.md) | Installing, configuring and running everything |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | System design and the main data flows |
| [docs/FRONTEND.md](docs/FRONTEND.md) | Flutter app structure, screens, providers, navigation |
| [docs/DESIGN_SYSTEM.md](docs/DESIGN_SYSTEM.md) | Colours, typography, glass surfaces, theming |
| [docs/BACKEND.md](docs/BACKEND.md) | Analysis server API, Firebase Auth, Firestore schema and rules |
| [docs/ML_PIPELINE.md](docs/ML_PIPELINE.md) | Dataset, landmark extraction, model, training, form scoring |
| [docs/PLAN_ENGINE.md](docs/PLAN_ENGINE.md) | How plans, progress and streaks are computed |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Workflow, tests, conventions, how-to recipes |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Key design decisions and the bugs that shaped them |
| [docs/EMG_HARDWARE.md](docs/EMG_HARDWARE.md) | Planned muscle-signal hardware module |
| [docs/PROJECT_HISTORY.md](docs/PROJECT_HISTORY.md) | What was built, in order |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Known limitations and next steps |

Academic deliverables (SRS, design diagrams, technical report) are in
[`docs/`](docs/) as PDF, HTML and PlantUML sources.

## Tech stack

- **App:** Flutter (Dart), Provider, shared_preferences, google_fonts,
  liquid_glass_renderer, video_player, image_picker, file_picker, share_plus
- **Cloud:** Firebase Authentication, Cloud Firestore, Google Sign-In
- **ML:** MediaPipe (BlazePose), PyTorch (training), ONNX / ONNX Runtime
  (serving), NumPy, SciPy, OpenCV
- **Analysis service:** Python 3.12, Flask, imageio-ffmpeg
- **AI coach:** Groq API (now `openai/gpt-oss-120b`; the original `llama-3.3-70b-versatile` was retired), optional

## Project status

| Part | Status |
|---|---|
| Auth, onboarding, per-user cloud data | Working |
| 28-day plan engine and guided sessions | Working |
| Video form analysis (12 exercises) | Working, needs the local server running |
| AI coach | Working (online with key, offline without) |
| EMG muscle-signal analysis | Planned. Hardware chosen, UI placeholder only. See [docs/EMG_HARDWARE.md](docs/EMG_HARDWARE.md) |

## Team

- **Vishard Mehta** (team lead)
- Hitesh Yadav
- Parth Gogia
- Mrinal Seth

## License

This project is private and intended for educational use.
