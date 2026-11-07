# Architecture

Fitify has three tiers: a Flutter client, a local Python analysis service, and
Firebase. The server also calls an external LLM API for the coach.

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

    subgraph Server["Analysis server (Python, local)"]
        F["Flask API :8000"]
        MP["MediaPipe BlazePose<br/>33 landmarks / frame"]
        GRU["Bi-GRU classifier<br/>(ONNX Runtime)"]
        FM["form_metrics<br/>reps, ROM, tempo, symmetry"]
        OV["Overlay renderer<br/>(OpenCV + ffmpeg)"]
        F --> MP --> GRU --> FM --> OV
    end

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
```

| Tier | Responsibility | Why it lives there |
|---|---|---|
| Flutter app | All UI, plan generation, session flow, local cache, auth state | Plan generation is cheap and deterministic, so it runs offline on the device |
| Analysis server | Pose estimation, classification, form scoring, overlay video | Per-frame pose estimation plus a recurrent model is too heavy for a phone; one shared pipeline is easier to iterate on |
| Firebase | Identity and per-user cloud storage | Accounts follow the user across devices; security rules isolate each uid |
| Groq (optional) | Natural-language coaching | Free, OpenAI-compatible; the app works without it |

The plan engine and the coach's offline fallback mean that **everything except
video analysis works with no server and no network** (after first sign-in).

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
        G->>P: Assistant.loadForCurrentUser()
        P->>FS: users/{uid}/chats
        G->>G: route to MainShell (onboarding complete) or WelcomeScreen
    else signed out
        G->>P: reset() on all four providers
        G->>G: show LoginScreen
    end
```

Because every provider reloads for the new uid on each auth change, one
account can never see another account's data, even on the same device.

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
    SV-->>AP: status done: JSON report + overlay_url
    AP->>FS: users/{uid}/analysisHistory/{reportId}
    AP-->>A: AnalysisReport
    A->>U: Analysis Report screen (score, radar, charts)
    SV->>SV: render skeleton overlay, transcode to H.264
    A->>SV: player polls /video/<job_id> (202 until ready), then plays it
    Note over AP,SV: Server unreachable: submit() returns null,<br/>UI shows "Analysis unavailable", clip kept for retry
```

### 5. AI coach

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
- The analysis server checks the Firebase login on every request when
  `FITIFY_REQUIRE_AUTH=1` (the hosted setup). It is off by default so a laptop
  on a hotspot works without internet. Overlay videos stay reachable by their
  random id, and `/emg/ingest` by `FITIFY_DEVICE_KEY` when set.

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
| Analysis server | `scripts/analysis_server.py` |
| Pose extraction, classification, overlay | `scripts/shadow_trainer.py` |
| Form scoring | `models/form_metrics.py` |
| Coach | `scripts/coach_api.py`, `lib/data/repositories/server_assistant_repository.dart`, `assistant_repository.dart` |
| Security rules | `firestore.rules` |
