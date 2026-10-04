# Backend

Fitify has two back ends:

1. **The analysis server**: a small local Python (Flask) service that turns a
   workout video into a form report.
2. **Firebase**: Authentication for accounts and Cloud Firestore for each
   user's data.

Plus one optional external API, **Groq**, for the AI coach.

---

## 1. Analysis server (`scripts/analysis_server.py`)

### What it does

The Flutter app cannot run Python (iOS forbids spawning processes), so it
uploads the clip over HTTP. The server runs the **same pipeline** as the
offline Shadow Trainer tool (`scripts/shadow_trainer.py`):

```
video -> dense_extract (MediaPipe, ~14 fps, max 360 frames)
      -> classify (detection gating + Bi-GRU ONNX on 32 frames)
      -> form_metrics.analyze (reps / hold / twists, ROM, tempo, symmetry, score)
      -> render_overlay (skeleton + rep counter + angle HUD, OpenCV)
      -> H.264 transcode (imageio-ffmpeg)
      -> JSON
```

The pose landmarker and the label map are loaded **once at startup** and kept
in memory, so each request only pays for inference.

### Running

```bash
.venv312/bin/python scripts/analysis_server.py
```

- Listens on `0.0.0.0:8000` (override with `FITIFY_PORT`), `threaded=True`.
- Prints `ready.` once models are loaded.
- Writes overlay videos to `results/server/<job_id>.mp4` (gitignored).
- Needs `fitify_pose_gru.onnx`, `pose_landmarker_full.task` and
  `data/id_to_label.json` at the repo root.

### Endpoints

#### `GET /health`

```json
{ "ok": true, "model": "fitify_pose_gru.onnx",
  "exercises": ["squat", "push-up", "hammer curl", "..."] }
```

Use it as a pre-demo check: `curl http://127.0.0.1:8000/health`.

#### `POST /analyze`

Multipart form upload.

| Field | Required | Meaning |
|---|---|---|
| `video` | yes | The clip file |
| `exercise` | no | Skip classification and force this exercise slug (confidence becomes 1.0) |

Errors: `400` if there is no `video` field, `422` if the video cannot be read.

Response (all exercises):

| Key | Type | Meaning |
|---|---|---|
| `exercise` | string | Slug, for example `"push-up"` |
| `confidence` | float 0-1 | Classifier probability scaled by pose coverage |
| `kind` | `"rep"` / `"hold"` / `"twist"` | Which scoring mode was used |
| `form_score` | int 0-100 | The overall score |
| `unit` | string | Label of the tracked signal, for example `"knee angle"` |
| `target`, `rest` | number | Target and resting angle for this exercise |
| `signal` | number[] | Tracked angle over the clip, down-sampled to at most 64 points |
| `metrics` | `{label, score}[]` | Five radar metrics (see below) |
| `issues` | `{title, severity}[]` | Detected issues (`minor` / `moderate` / `major`) |
| `recommendations` | string[] | Coaching tips derived from the numbers |
| `overlay_url` | string or null | `/video/<job_id>`, null if rendering failed |
| `job_id` | string | 12-char id |

Extra keys by kind:

| Kind | Extra keys |
|---|---|
| `rep` | `rep_count`, `avg_rom` (0-1.2), `avg_tempo` (s), `symmetry` (degrees or null), `rom_pcts` (per rep, %), `tempos` (per rep, s) |
| `hold` (plank) | `hold_seconds`, `mean_line` (degrees), `stability` |
| `twist` (russian twist) | `rep_count`, `tempo` |

Radar metrics by kind:

| Kind | The five metrics |
|---|---|
| `rep` | Range of Motion, Depth, Consistency, Symmetry, Tempo |
| `hold` | Body Line, Stability, Endurance (45 s = 100), Alignment, Control |
| `twist` | Rotation Volume, Pace, Form, Rhythm, Range |

How the `rep` metrics are computed:

| Metric | Formula |
|---|---|
| Range of Motion | average ROM across reps, capped at 100% |
| Depth | best single rep's ROM |
| Consistency | `1 - std(ROM) / 0.35`, so a lower spread scores higher |
| Symmetry | `1 - (L/R angle gap) / 25 degrees`; **100 when symmetry could not be judged** (one side hidden) |
| Tempo | `100 - |avg tempo - 2.0 s| * 32`, so about 2 s per rep is ideal |

The app currently displays the score, the radar, the breakdown bars, the
charts and the overlay video. It no longer displays `issues` or
`recommendations` on the report screen (removed at the team's request); they
are still returned and stored.

#### `GET /video/<job_id>`

Serves the overlay MP4 (`video/mp4`, range requests supported). Jobs are kept in
an in-memory map; after a server restart it falls back to
`results/server/<job_id>.mp4`, so overlays in older reports keep playing.

### Robustness details

- **H.264 transcode.** OpenCV writes `mp4v`, which iOS AVPlayer will not play.
  The server re-encodes to baseline-profile H.264 (`yuv420p`, `+faststart`)
  with the ffmpeg bundled in `imageio-ffmpeg`. If ffmpeg is missing it serves
  the raw file instead of failing.
- **NaN scrubbing.** Some metrics can be NaN or infinite. Flask would emit bare
  `NaN`, which is invalid JSON and makes Dart's decoder reject the whole
  response. `_clean()` replaces non-finite floats with `null` recursively.
- **Detection gating.** See [ML_PIPELINE.md](ML_PIPELINE.md#detection-gating).
- **No authentication.** The server is meant for the developer's machine or a
  private network during this project phase. Do not expose it publicly as is.

### How the app calls it

`AnalysisProvider._analyzeOnServer` posts to `$kAnalysisServer/analyze` with a
150-second timeout and maps the JSON into an `AnalysisReport`. The overlay is
played with `VideoPlayerController.networkUrl` (`overlayIsNetwork = true`). If
the call fails, `submit()` returns `null` and the UI shows "Analysis
unavailable". There is no mock fallback.

---

## 2. Firebase

Project: **`fitify-975c2`**. Client config is committed (see
[SETUP.md](SETUP.md#4-firebase)).

### Authentication

All auth calls go through `lib/data/services/firestore_service.dart`:

| Method | What it does |
|---|---|
| `signInWithEmail(email, password)` | Email/password sign-in |
| `createAccount(email, password)` | Email/password sign-up |
| `signInWithGoogle()` | Google Sign-In, exchanged for a Firebase credential |
| `signOut()` | Signs out of Firebase (and Google) |
| `authStateChanges` | Stream that `AuthGate` listens to |

### Firestore schema

Everything for a user lives under their uid:

```
users/{uid}                          (document)
  profile: { ... }                   onboarding answers (UserProfile.toJson)
  planProgress: {                    plan state
    startDate: ISO-8601 string
    completedIds: [sessionId, ...]
    completedDates: ["YYYY-MM-DD", ...]
    completedDays: [1, 2, 3, ...]      program day numbers 1-28
  }

users/{uid}/workoutHistory/{YYYY-MM-DD_workoutId}
  workoutId, programDay, title, category, difficulty,
  completedAt (ISO), estMinutes, estCalories, exerciseCount,
  exercises: [ { name, muscle, modality, reps, durationSec } ],
  createdAt (server timestamp)

users/{uid}/analysisHistory/{reportId}
  id, exercise (slug), createdAt, status, overallScore, confidence,
  metrics: [ {label, score} ], issues: [ {title, severity} ], recommendations,
  repCount, holdSeconds, avgRom, avgTempo, symmetry,
  romPerRep, tempoPerRep, angleSignal, signalUnit,
  overlayVideoPath, overlayIsNetwork, videoPath

users/{uid}/chats/{threadId}         currently a single thread, "main"
  messages: [ ChatMessage.toJson() ],
  updatedAt (server timestamp)
```

Notes:

- **Workout completion is atomic.** `saveWorkoutCompletion` writes
  `planProgress` and the new `workoutHistory` document in **one `WriteBatch`**,
  so a workout can never be marked complete without its history entry (or the
  reverse). The history doc id is `date_workoutId`, so a retried write
  overwrites instead of duplicating.
- **Analysis reports** are keyed by report id for the same reason.
- **Chats** are pruned to the 3 most recent threads on save.
- Loads are limited to the latest 50 history and analysis documents.
- `videoPath` is the original clip's path on the device that recorded it; the
  overlay reference (`overlayVideoPath`) is what plays back on any device while
  the server still has the file.

### Security rules (`firestore.rules`)

```
match /users/{userId}/{document=**} {
  allow read, write: if request.auth != null && request.auth.uid == userId;
}
match /{document=**} { allow read, write: if false; }
```

A signed-in user can only touch their own tree. Everything else is denied.
Deploy with:

```bash
firebase deploy --only firestore:rules
```

If the rules are not deployed, every read and write fails and the app looks
empty after sign-in. **Never loosen these rules to get a demo working.**

---

## 3. Local cache (`lib/data/services/local_storage_service.dart`)

A thin layer over `shared_preferences` that sits in front of Firestore.

| Key | Scope | Holds |
|---|---|---|
| `user_profile_{uid}` | per user | Profile (including in-progress onboarding drafts) |
| `plan_progress_{uid}` | per user | Plan progress |
| `theme_dark` | device | Dark mode on/off |
| `units_imperial` | device | Imperial units on/off |

- Signed-out reads and writes use the scope `guest`.
- **Reads** try Firestore first and fall back to the local copy.
- **Writes** go local first, then to Firestore.
- Workout history, analysis reports and chats are cloud-only (no local copy).
- `clearUserCache()` wipes the current scope's profile and progress.

---

## 4. AI coach API (Groq)

| Setting | Value |
|---|---|
| Endpoint | `https://api.groq.com/openai/v1/chat/completions` (OpenAI-compatible) |
| Model | `llama-3.3-70b-versatile` |
| Temperature / max tokens | 0.7 / 320 |
| Timeout | 20 s |
| Context sent | System prompt + personalization brief + last 10 messages + the new message |
| Key | `GROQ_API_KEY` in `assets/.env` |

The system prompt asks for a warm, concise human-trainer tone, 2 to 4 short
sentences, `- ` bullets for lists, no em dashes, no headings, and to point form
questions to the Analyze tab. With no key or on any error,
`MockAssistantRepository` answers offline.

The key ships inside the client build, which is acceptable for a class demo.
For production, route the call through a server that holds the key.
