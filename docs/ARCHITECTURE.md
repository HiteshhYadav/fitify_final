# Architecture

Fitify has three tiers: a Flutter client, one Python server, and Firebase. The
server can run on a laptop (the default) or hosted in the cloud (Docker plus
Caddy for HTTPS, see [DEPLOYMENT.md](DEPLOYMENT.md)). It does video analysis,
receives the EMG sensor stream, and proxies the external LLM API for the coach.
A small wearable EMG sensor (ESP32) is a second client of the same server.

## System overview

```mermaid
flowchart LR
    subgraph Client["Flutter app (iOS, Android, Web, desktop)"]
        UI["Screens and tabs"]
        P["Providers<br/>(ChangeNotifier)"]
        PE["Plan engine<br/>(offline, deterministic)"]
        LS["Local cache<br/>(shared_preferences, uid-scoped)"]
        UI --> P
        P --> PE
        P --> LS
    end

    subgraph Server["Server (Python, Flask on Waitress, local or hosted)"]
        F["Flask API :8000"]
        MP["MediaPipe BlazePose<br/>33 landmarks / frame"]
        GRU["Bi-GRU classifier<br/>(ONNX Runtime)"]
        FM["form_metrics<br/>reps, ROM, tempo, symmetry"]
        OV["Overlay renderer<br/>(OpenCV + ffmpeg)"]
        EM["EMG receiver + sessions<br/>(emg_receiver, emg_signal)"]
        F --> MP --> GRU --> FM --> OV
        F --> EM
    end

    ESP["EMG sensor<br/>ESP32 + BioAmp Patchy"]

    subgraph Firebase["Firebase (cloud)"]
        AUTH["Authentication<br/>email + Google"]
        FS["Cloud Firestore<br/>users/{uid}/..."]
    end

    LLM["Groq LLM API<br/>(optional)"]

    P -- "POST /analyze (video)" --> F
    F -- "JSON report + overlay URL" --> P
    P -- "sign in / out" --> AUTH
    P -- "read / write own data" --> FS
    P -- "POST /coach/chat" --> F
    F -- "chat prompt + user context" --> LLM
    ESP -- "POST /emg/ingest (raw samples)" --> F
    P -- "POST /emg/session, poll" --> F
```

When the server is hosted, Caddy sits in front of it and terminates HTTPS
(`deploy/Caddyfile`); the Flask process itself only listens inside Docker.

| Tier | Responsibility | Why it lives there |
|---|---|---|
| Flutter app | All UI, plan generation, session flow, local cache, auth state | Plan generation is cheap and deterministic, so it runs offline on the device |
| Server | Pose estimation, classification, form scoring, overlay video, EMG stream and sessions, coach proxy | Per-frame pose estimation plus a recurrent model is too heavy for a phone; one shared pipeline is easier to iterate on; the sensor and the app both need one place that holds the live signal |
| EMG sensor (ESP32) | Samples the muscle signal at 2000 Hz and posts raw samples to the server | The phone never talks to the sensor, so there is no Bluetooth code for iOS or Android |
| Firebase | Identity and per-user cloud storage | Accounts follow the user across devices; security rules isolate each uid |
| Groq (optional) | Natural-language coaching | Free, OpenAI-compatible; the app works without it |

The plan engine and the coach's offline fallback mean that **everything except
video analysis and muscle monitoring works with no server and no network**
(after first sign-in).

## Main data flows

### 1. App start and sign-in

```mermaid
sequenceDiagram
    participant M as main()
    participant G as AuthGate
    participant FA as Firebase Auth
    participant P as Providers
    participant FS as Firestore

    M->>M: Firebase.initializeApp
    M->>M: AppColors.setMode(saved theme) before first frame
    M->>G: runApp (home = AuthGate)
    G->>FA: listen authStateChanges()
    FA-->>G: User (or null)
    alt signed in
        G->>P: Onboarding.loadForCurrentUser()
        P->>FS: users/{uid}.profile
        G->>P: Plan.loadForCurrentUser()
        P->>FS: users/{uid}.planProgress, workoutHistory
        G->>P: Analysis.loadForCurrentUser()
        P->>FS: users/{uid}/analysisHistory
        G->>P: Emg.loadForCurrentUser()
        P->>FS: users/{uid}/emgSessions
        G->>P: Assistant.loadForCurrentUser()
        P->>FS: users/{uid}/chats
        G->>G: route to MainShell (onboarding complete) or WelcomeScreen
    else signed out
        G->>P: reset() on all five providers
        G->>G: show LoginScreen
    end
```

`AuthGate` loads and resets **five** providers: Onboarding, Plan, Analysis, Emg
and Assistant. Because every provider reloads for the new uid on each auth
change, one account can never see another account's data, even on the same
device.

### 2. Onboarding to plan

1. The user answers 13 onboarding screens. Each answer goes through
   `OnboardingProvider._update`, which saves a **local-only** draft
   (`saveProfileLocal`) so closing the app mid-way resumes where they left off.
2. `finish()` sets `onboardingComplete = true` and saves the profile locally and
   to Firestore.
3. `PlanProvider` is a proxy of `OnboardingProvider`, so the profile change
   triggers `updateProfile`, which runs the plan engine and builds the 28-day
   timeline. See [PLAN_ENGINE.md](PLAN_ENGINE.md).
4. `AuthGate` watches `onboardingComplete` and swaps to `MainShell`.

### 3. Completing a workout

```mermaid
sequenceDiagram
    participant S as WorkoutSessionScreen
    participant PP as PlanProvider
    participant LS as LocalStorageService
    participant FS as Firestore
    participant SH as MainShell

    S->>S: last exercise done, _finish() (guarded against double taps)
    S->>PP: markCompleteById(id, performed: workout)
    PP->>PP: capture activeDayNumber BEFORE changing state
    PP->>PP: add date, session id, day number to completed sets
    PP->>PP: rebuild 28-day program, notifyListeners()
    PP->>LS: saveWorkoutCompletion(progress, history entry)
    LS->>LS: write local cache first
    LS->>FS: ONE WriteBatch: planProgress + workoutHistory/{date_id}
    S->>S: show completion dialog
    S->>SH: popUntil(first route), requestTab(Home)
    SH->>SH: Home shows day done, next day active
```

### 4. Video analysis

```mermaid
sequenceDiagram
    participant U as User
    participant A as AnalyzeTab
    participant AP as AnalysisProvider
    participant SV as Flask server
    participant FS as Firestore

    U->>A: pick from Photos / Files or record up to 60 s
    A->>AP: submit(videoPath)
    AP->>SV: POST /analyze (multipart field "video")
    SV-->>AP: 202 job_id, then AP polls GET /analyze/<job_id>
    SV->>SV: dense landmark extraction (~14 fps, max 360 frames)
    SV->>SV: detection gating, classify with Bi-GRU (32 frames)
    SV->>SV: form_metrics.analyze -> score, reps, ROM, tempo, symmetry
    Note over SV: No person or no reps found: job fails with<br/>error_code no_person / no_reps, no score
    SV-->>AP: status done: JSON report + overlay_url
    AP->>FS: users/{uid}/analysisHistory/{reportId}
    AP-->>A: AnalysisReport
    A->>U: Analysis Report screen (score, radar, charts)
    SV->>SV: render skeleton overlay, transcode to H.264
    A->>SV: player polls /video/<job_id> (202 until ready), then plays it
    Note over AP,SV: Server unreachable: submit() returns null,<br/>UI shows "Analysis unavailable", clip kept for retry
```

### 5. Muscle monitoring (EMG)

```mermaid
sequenceDiagram
    participant E as ESP32 + Patchy
    participant SV as Server (/emg/...)
    participant A as App (EmgProvider)
    participant FS as Firestore

    E->>SV: POST /emg/ingest, raw 12-bit samples + running index
    Note over E,SV: Laptop: no address configured, the ESP32 finds the server<br/>from a UDP beacon. Hosted: HTTPS + X-Device-Key header.
    A->>SV: GET /emg/status, /emg/latest (live signal, sensor connected?)
    A->>SV: POST /emg/session {exercise, kind, duration_s}
    loop every poll
        A->>SV: GET /emg/session/<id>
        SV-->>A: phase: relax, squeeze, ready, recording (live effort)
    end
    SV->>SV: calibrate from relax + squeeze, then analyse the recording
    SV-->>A: phase done + report
    A->>FS: users/{uid}/emgSessions/{sessionId}
```

1. **Sensor to server.** The ESP32 posts raw samples to `/emg/ingest`, about
   5 packets a second to a laptop (400 samples each) or 2 a second to a hosted
   server (1000 samples each). On a laptop the server broadcasts
   `FITIFY1 <port>` on UDP 47800 every 2 s and the sensor sends to whoever
   announced it, so the laptop's address can change. On the hosted server the
   firmware uses `FITIFY_SERVER_URL` and sends the `X-Device-Key` header, which
   the server checks against `FITIFY_DEVICE_KEY`.
2. **Server keeps the signal.** One ring buffer holds the last 150 s of the
   sensor's samples in memory. Lost packets are counted as missing, never filled in.
3. **App to server.** `EmgApi` calls `/emg/status` and `/emg/latest` for the live
   view and `/emg/session` to start a timed session (relax 5 s, squeeze 5 s,
   get ready 3 s, then record 30, 60 or 90 s). Every call carries the user's
   Firebase token. A session belongs to the user who started it.
4. **Report.** The server filters the raw signal (`models/emg_signal.py`),
   scales it by the user's own squeeze and returns effort, contractions, fatigue
   and zones. `EmgProvider` saves the finished report to Firestore, and
   `emg_insights.dart` writes the highlights from rules, not an LLM.

### 6. AI coach

1. `AssistantProvider` receives a context brief from the provider tree:
   `CoachCopy.assistantBrief(profile, plan)` plus a line about the current day
   and this week's completed sessions.
2. `send(text)` calls the repository. `ServerAssistantRepository` posts the
   question, the brief and the last 10 messages to `/coach/chat`, and the server
   adds the system prompt and calls `https://api.groq.com/openai/v1/chat/completions`
   (`openai/gpt-oss-120b`, low reasoning effort, temperature 0.7, max 420 tokens, 20 s timeout).
3. If the server or Groq can't answer, `MockAssistantRepository` answers with
   keyword-aware canned replies.
4. The conversation is saved to `users/{uid}/chats/main`.

## Security model

- Firestore rules allow a request to read or write `users/{userId}/**` only
  when `request.auth.uid == userId`. Everything else is denied.
- The local cache is keyed by uid, with a `guest` scope when signed out.
- Secrets: the Groq key stays on the server (`GROQ_API_KEY`, or the gitignored
  `assets/.env` on a laptop) and is not bundled into the app.
  The Firebase client config files are identifiers and are committed.
- The server checks the Firebase login on every request when
  `FITIFY_REQUIRE_AUTH=1` (the hosted setup, `scripts/server_auth.py`). It only
  needs Google's public certificates, no service account. It is off by default
  so a laptop on a hotspot works without internet. Overlay videos
  (`/video/<id>`) stay reachable by their random id, by design, because the
  video player cannot always send headers. `/emg/ingest` is protected by the
  device key (`X-Device-Key` against `FITIFY_DEVICE_KEY`) instead of a login,
  because the sensor has no user.
- Jobs and EMG sessions belong to the signed-in user that created them, so one
  user cannot read another's.

## Where each concern lives

| Concern | Code |
|---|---|
| Entry point and provider wiring | `lib/main.dart` |
| Auth routing and per-user loading | `lib/features/auth/auth_gate.dart` |
| Tabs and cross-tab navigation | `lib/features/app/main_shell.dart` |
| Plan generation | `lib/data/services/plan_engine.dart` |
| Plan state, completion, streaks | `lib/features/app/providers/plan_provider.dart` |
| Cloud persistence and auth calls | `lib/data/services/firestore_service.dart` |
| Local cache | `lib/data/services/local_storage_service.dart` |
| Analysis upload and report parsing | `lib/features/app/providers/analysis_provider.dart` |
| Server address and auth headers | `lib/data/services/analysis_server_config.dart` |
| EMG in the app | `lib/features/app/providers/emg_provider.dart`, `lib/data/services/emg_api.dart`, `emg_insights.dart`, `lib/data/models/emg.dart` |
| Analysis server | `scripts/analysis_server.py` |
| EMG receiver and sessions | `scripts/emg_receiver.py`, `models/emg_signal.py` |
| Login and device-key checks | `scripts/server_auth.py` |
| Sensor firmware | `hardware/fitify_emg/fitify_emg.ino` |
| Hosting | `Dockerfile`, `deploy/docker-compose.yml`, `deploy/Caddyfile` |
| Pose extraction, classification, overlay | `scripts/shadow_trainer.py` |
| Form scoring | `models/form_metrics.py` |
| Coach | `scripts/coach_api.py`, `lib/data/repositories/server_assistant_repository.dart`, `assistant_repository.dart` |
| Security rules | `firestore.rules` |
