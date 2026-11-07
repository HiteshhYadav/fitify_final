# Backend

Fitify has two back ends:

1. **The analysis server**: a small local Python (Flask) service that turns a
   workout video into a form report.
2. **Firebase**: Authentication for accounts and Cloud Firestore for each
   user's data.

Plus one external API, **Groq**, for the AI coach (called by the server).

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

- Served by Waitress (production server): `0.0.0.0:8000`, override with
  `FITIFY_PORT`. One process with many threads, because the EMG stream and
  sessions live in this process's memory. Don't run several processes.
- Prints `ready.` once models are loaded.
- Writes overlay videos to `results/server/<job_id>.mp4` (gitignored).
- Needs `fitify_pose_gru.onnx`, `pose_landmarker_full.task` and
  `data/id_to_label.json` at the repo root.
- Settings: `FITIFY_MAX_ANALYSES` (clips at once, default 2, each holds up to
  about 800 MB), `FITIFY_REQUIRE_AUTH=1`, `FITIFY_DEVICE_KEY`,
  `FITIFY_OVERLAY_DAYS` (default 30), `GROQ_API_KEY`.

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

Returns `202 {"job_id", "status": "queued"}` straight away; the clip is processed
in the background, at most `FITIFY_MAX_ANALYSES` at a time. `400` if there is no
`video` field, `401` without a valid login when auth is on. Uploads over 300 MB
are refused.

#### `GET /analyze/<job_id>`

Poll this for progress and the result.

| Key | Meaning |
|---|---|
| `status` | `queued`, `processing`, `done` or `failed` |
| `stage`, `progress` | `queued`, `pose` (with `progress` 0-1), `scoring`, `overlay` |
| `result` | The report below, as soon as `status` is `done` |
| `overlay` | `pending`, `rendering`, `ready` or `failed`. It finishes after the score |
| `reason` | When failed: `unreadable` or `error` |

With auth on, another user's job answers `404`.

`result` (all exercises):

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

Serves the overlay MP4 (`video/mp4`, range requests supported), or `202` while it
is still rendering. Jobs are kept in an in-memory map; after a server restart it falls back to
`results/server/<job_id>.mp4`, so overlays in older reports keep playing.

#### EMG endpoints (`scripts/emg_receiver.py`)

The ESP32 sensor (`hardware/fitify_emg/`, Wi-Fi mode) is a second client of
this server. The routes live in a Flask blueprint that `analysis_server.py`
registers; `python scripts/emg_receiver.py` also runs them alone (flask + numpy
only, no MediaPipe). Data is kept in memory only (last 60 s, one device).

| Endpoint | Meaning |
|---|---|
| `POST /emg/ingest` | Sent by the ESP32 about 10 times a second: `{device, fs, first_index, samples: [0-4095, ...], dropped, late}`. `first_index` is a running sample number, so lost packets are counted as `missing` rather than stitched together. An index that goes backwards (ESP32 rebooted) starts a fresh session. `400` on malformed or out-of-range data. |
| `GET /emg/status` | `connected` (packet within 2 s), `device`, `fs`, `packets`, `samples_received`, `received_rate_hz`, `missing_samples`, `device_dropped`, `device_late` |
| `GET /emg/latest?seconds=5` | Filtered signal (peak per bin) and 100 ms RMS envelope, 400 bins each, plus `rms`, `envelope_peak`, `clipping`, `dc_counts`, `missing`. Values are ADC counts (no MVC calibration yet). |

Processing (`models/emg_signal.py`, numpy): remove DC and everything under
20 Hz, notch 50 Hz and its harmonics, then moving RMS. Missing samples are
shown as zero signal, never filled with made-up values.

**Timed sessions** (what the app uses):

| Endpoint | Meaning |
|---|---|
| `POST /emg/session` | `{exercise, kind: "rep"\|"hold", duration_s: 30\|60\|90}`. `409 sensor_offline` if no live stream. Returns `{id, relax_s, squeeze_s, ready_s, record_s}` |
| `GET /emg/session/<id>` | `phase`: `relax` / `squeeze` (with `level`, the live raw signal level for the app's meter) / `ready` (all with `phase_left_s`, `phase_total_s`), `recording` (plus `elapsed_s`, `effort_now`, `trace` = last 8 s of effort at 20 Hz, `contractions`), `done` (plus `report`), or `failed` (`reason`: `weak_squeeze` / `sensor_lost`) |
| `DELETE /emg/session/<id>` | Cancel |

The timeline is counted in the ESP32's own samples, so phases line up exactly
with the signal: relax 5 s (resting floor = median envelope, first 0.5 s
skipped), squeeze 5 s (max = 90th percentile, first 1 s skipped; must clearly exceed rest or the session fails with
`weak_squeeze`), 3 s get-ready, then the recording. Effort is
`(envelope - rest) / (max - rest)`, with a 4% resting deadband so a relaxed
muscle reads a flat 0. The report holds: `timeline` (effort % at 20 Hz),
`peak`, `avg_working` (mean while above 10%), `contractions` (hysteresis
20% on / 10% off, at least 0.25 s, each with `start_s`, `end_s`, `peak`),
`time_under_tension`, `fatigue_pct` (drop in median frequency, 80-500 Hz,
from the first to the last third of the working windows; null with too little
signal), `mdf_times` / `mdf_hz`, and `zones` (seconds in rest under 10%, light
10-30%, moderate 30-60%, hard 60%+). Each report and its raw signal are also
written to `results/emg/<id>.json` and `<id>_raw.npz` (gitignored).

### Robustness details

- **H.264 transcode.** OpenCV writes `mp4v`, which iOS AVPlayer will not play.
  The server re-encodes to baseline-profile H.264 (`yuv420p`, `+faststart`)
  with the ffmpeg bundled in `imageio-ffmpeg`. If ffmpeg is missing it serves
  the raw file instead of failing.
- **NaN scrubbing.** Some metrics can be NaN or infinite. Flask would emit bare
  `NaN`, which is invalid JSON and makes Dart's decoder reject the whole
  response. `_clean()` replaces non-finite floats with `null` recursively.
- **Detection gating.** See [ML_PIPELINE.md](ML_PIPELINE.md#detection-gating).
- **Login check** (`scripts/server_auth.py`). With `FITIFY_REQUIRE_AUTH=1` every
  route except `/health`, `/video` and `/emg/ingest` needs the app's Firebase ID
  token. Checking it only needs Google's public certificates: no service account
  and no cloud credentials. Set it on any server reachable from the internet.
- **Cleanup.** Uploads are deleted when a job ends; overlay videos are deleted
  after `FITIFY_OVERLAY_DAYS`.
- **One pose model per worker.** A landmarker never runs two clips at once, and
  the ONNX classifier is loaded once and shared.

### How the app calls it

`AnalysisProvider._analyzeOnServer` posts to `$kAnalysisServer/analyze`, polls the
job every second (up to 4 minutes in total) and maps the result into an
`AnalysisReport`. The report opens as soon as the score is ready; the overlay
player waits for `/video/<job_id>` to stop answering `202`, then plays it with
`VideoPlayerController.networkUrl` (`overlayIsNetwork = true`). If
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

users/{uid}/emgSessions/{sessionId}
  id, exercise (slug), createdAt (ISO), durationS, kind (rep | hold),
  timelineHz, timeline (effort %), peak, avgWorking,
  contractions: [ {start_s, end_s, peak} ], timeUnderTension, fatiguePct,
  mdfTimes, mdfHz, zones: {rest, light, moderate, hard},
  updatedAt (server timestamp)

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

## 4. AI coach API (`scripts/coach_api.py`)

`POST /coach/chat` with `{message, context, history}` returns `{reply}`, or `503`
when Groq can't answer. The app calls this; only the server talks to Groq.

| Setting | Value |
|---|---|
| Endpoint | `https://api.groq.com/openai/v1/chat/completions` (OpenAI-compatible) |
| Model | `openai/gpt-oss-120b` (reasoning effort low; `llama-3.3-70b-versatile` was retired by Groq) |
| Temperature / max tokens | 0.7 / 420 |
| Timeout | 20 s |
| Context sent | System prompt + personalization brief + last 10 messages + the new message |
| Key | `GROQ_API_KEY` environment variable, or in `assets/.env` on a laptop |

The system prompt asks for a warm, concise human-trainer tone, 2 to 4 short
sentences, `- ` bullets for lists, no em dashes, no headings, and to point form
questions to the Analyze tab. If the server or Groq can't answer,
`MockAssistantRepository` answers offline.
