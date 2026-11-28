# Project history

What was built, roughly in order, and why. Dates come from the git history and
the team's working notes. For the reasoning behind each choice, see
[DECISIONS.md](DECISIONS.md).

## The goal

Build an AI virtual fitness trainer that helps people train safely without a
human trainer: personalised plans, form feedback from video, and a coach that
knows the user. The working title also includes muscle-signal (EMG) analysis,
which is now a working hardware module.

Fitify is a **guided-workout plus post-workout video analysis** app. It is not
a live camera coach that gives real-time feedback during a set.

## Timeline

### March 2026: project setup

- Flutter project created with all six platforms (iOS, Android, Web, macOS,
  Windows, Linux).
- Initial README and project overview.

### June 2026: the ML pipeline

- Chose the "pose landmarks, then a small temporal classifier" approach over a
  pixel-based video model.
- Locked the 12 exercises; dropped bench press, incline bench, tricep dips and
  barbell curl because their filming angles hide limbs.
- Built landmark extraction, normalisation (hip-centre + torso scale), the
  Bi-GRU and 1-D CNN models, and training with class weighting.
- **Found and fixed the aspect-ratio bug** (portrait clips stretched relative
  to landscape), which was corrupting the training data.
- Trained on Kaggle via a generated notebook. **95.1% held-out test accuracy**;
  exported `fitify_pose_gru.onnx` (1.9 MB, ~1 ms per clip on CPU).
- Built the **Shadow Trainer** (`scripts/shadow_trainer.py` +
  `models/form_metrics.py`): auto-detects the exercise, counts reps, grades
  ROM, tempo, symmetry and consistency, renders a skeleton overlay, a dashboard
  PNG and a markdown report.

### June 2026: the app

- **First full app build (8 June):** onboarding, guided workouts, a video
  analysis screen, an AI assistant, a dark main theme.
- **iOS simulator working (11 June)** after installing the matching iOS
  platform for Xcode.
- **AI revamp (16 June):** the deterministic plan engine, the Groq-powered coach
  with an offline fallback, hand-written microcopy (`CoachCopy`), the swipeable
  liquid tab bar, and the Space Grotesk / Inter / Bebas Neue type system.
- **Overhaul (23 June):** a runtime light/dark theme (light default), the hybrid
  glass system (`LiquidPanel` for hero surfaces, `GlassSurface` for cards),
  Home redesigned as a 28-day day-by-day timeline with collapsing completed
  days, the Discover tab, Analyze upload from Photos / Files / camera, units,
  settings, charts, chat formatting.
- **Team contributions (late June to July):** analysis UI and graph
  improvements, a prediction fix, a redesigned profile page, the settings page,
  and illustrations for the 12 exercises (merged via pull requests #1 to #3).

### July 2026: real analysis in the app

- **Local analysis server (1 July):** discovered that the app's attempt to run
  Python on iOS always failed and fell back to random results. Replaced it with
  `scripts/analysis_server.py` (Flask), which runs the real Shadow Trainer
  pipeline and returns JSON plus an H.264 overlay video that iOS can play.
- **Honesty pass (2 July):** removed every mock fallback and seeded fake report;
  the app now says "Analysis unavailable" instead of inventing results. Light
  theme contrast overhaul and real achievements.

### August 2026: accounts, data and reliability

- **"Everything is a squat" fix:** detection gating plus coverage-scaled
  confidence in the classifier. Clean clips unchanged.
- **Authentication and per-user data:** Firebase Auth (email + Google),
  `AuthGate` as the single routing and loading point, fixed landing and sign
  out, onboarding progress that survives closing the app, uid-scoped local
  cache, per-user AI coach context, and `firestore.rules` for isolation.
- **UI refinement:** Discover as the default tab, a dashboard with streak,
  weekly completion and a Mon-Sun activity strip from real data,
  recommendations without gender stereotypes, light mode by default with no
  dark flash.
- **Targeted fixes:** trimmed the analysis report (removed the "Detected
  Issues" and "Recommendations" sections), one score colour rule (60+ green,
  below orange), a ROM colour ramp, a factual Home header.
- **Workout completion flow:** finishing a session now returns to Home, marks
  the day done and activates the next day immediately, including a second
  workout on the same date. Fixed in two rounds (see DECISIONS.md, bug 9) and
  covered by tests.
- **Firestore audit:** completed the per-user database (exercise-level workout
  history, analysis history with the overlay reference, saved chat), made
  completion writes atomic with a `WriteBatch`, restored everything per uid on
  sign-in. Unit tests added.
- README updated for Firebase setup and the analysis server.

### August 2026: academic deliverables

- **SRS and project report** (`docs/Fitify_SRS.pdf`).
- **Design diagrams** for sections 4.1 to 4.3 in PlantUML: architecture, tech
  stack, use case, analysis sequence, DFD level 1, class diagram, navigation
  flowchart.
- **Technical deep-dive report** for the presentation
  (`docs/Fitify_Technical_Report.pdf`).
- Written content for SRS section 1.5 (assumptions and constraints) and an
  expanded project overview.

### September 2026: EMG hardware planning

- Researched and agreed the hardware for the muscle-signal module: ESP32,
  ADC1 on GPIO34, Wi-Fi to the analysis server, and the **Muscle BioAmp Patchy
  v0.2** (MyoWare 2.0 ruled out on cost and shipping time). Identified that the
  Patchy's 5 V output needs a voltage divider before the ESP32's 3.3 V ADC. Full
  plan in [EMG_HARDWARE.md](EMG_HARDWARE.md).

### October 2026: documentation

- This documentation set: a shorter README, and the `docs/`
  guides, so anyone joining can understand and run the project quickly.

### Late October 2026: EMG built

- **EMG firmware and receiver (30 October).** ESP32 firmware
  (`hardware/fitify_emg/`): a 2000 Hz timer-driven sampler, a USB bench-test mode
  and a Wi-Fi mode that streams raw samples with a running index. On the server,
  `scripts/emg_receiver.py` and `models/emg_signal.py` filter the signal
  (DC, 50 Hz notch, envelope), and `hardware/BUILD_GUIDE.md` was written for
  people new to electronics.
- **EMG sessions in the app (30 October).** A Muscle Monitoring screen and timed
  sessions (relax, squeeze to calibrate, record 30/60/90 s) for 8 exercises, with
  a report (effort, reps or hold time, fatigue, zones) saved per user in
  Firestore. Android emulator support and a repo cleanup landed in the same step.

### November 2026: hosting, release and polish

- **Multi-account fixes (7 November):** two accounts on one device keep
  separate data, and the duplicate name prompt was fixed.
- **Server auth, Docker, Caddy and AWS (7 to 17 November).** The server moved to
  Waitress with background analysis jobs (score first, overlay after), a Firebase
  login check without a service account (`scripts/server_auth.py`), and a Groq
  proxy so the key no longer ships in the app. The `Dockerfile` and `deploy/`
  (Docker Compose plus Caddy HTTPS) put it on an AWS EC2 machine in Mumbai; the
  live deployment is written up in [DEPLOYMENT.md](DEPLOYMENT.md).
- **Release APK (7 November).** Release signing, and the server address set at
  build time with `--dart-define=FITIFY_SERVER`.
- **Promo film and tutorial video (16 and 18 November).** An animated promo
  (`docs/Fitify_Promo_Film.html`) and a 48-second tutorial video built from real
  app recordings (`docs/Fitify_Tutorial.mp4`).
- **Sensor on battery (22 November).** The sensor can post to the hosted server
  over HTTPS with a device key, or find a laptop server by itself through a UDP
  broadcast, so no laptop or re-flash is needed at a demo.
- **Final audit and polish pass (late November).** A multi-agent audit of the
  code and docs led to: rest days in the 28-day program (with the streak
  surviving them), a personal-best marker on analysis reports, one score-colour
  helper, server hardening (EMG sessions per owner, clips with no person or no
  reps fail instead of getting a score, a limit on queued clips, a coach rate
  limit, a memory cap on the container), UI and UX fixes, and this documentation
  update.

## Where things stand

| Area | State |
|---|---|
| Auth, onboarding, per-user data | Done |
| Plan engine, 28-day timeline, sessions, streaks | Done |
| Video analysis for 12 exercises | Done (local or hosted server) |
| AI coach | Done (online through the server's key, offline without) |
| Academic documents and diagrams | Done |
| EMG module | Done end to end with one sensor, 8 exercises |
| Hosted server and release APK | Done (AWS, Docker, Caddy HTTPS) |

Next steps are in [ROADMAP.md](ROADMAP.md).
