# Backend

Fitify has two back ends:

1. **The server**: a Python (Flask) service that turns a workout video into a
   form report, receives the EMG sensor stream and proxies the AI coach. It runs
   on a laptop (default) or hosted in Docker behind Caddy
   ([DEPLOYMENT.md](DEPLOYMENT.md)).
2. **Firebase**: Authentication for accounts and Cloud Firestore for each
   user's data.

Plus one external API, **Groq**, for the AI coach (called only by the server,
so the key never ships in the app).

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
- Hosted, it runs from the `Dockerfile` (Python 3.11) behind Caddy, which adds
  HTTPS. See [DEPLOYMENT.md](DEPLOYMENT.md).
- Settings (environment variables, all optional on a laptop):

  | Variable | Meaning |
  |---|---|
  | `FITIFY_PORT` | Port, default 8000 |
  | `FITIFY_MAX_ANALYSES` | Clips analysed at once, default 2, each holds up to about 800 MB. Use 1 on 2 vCPU. |
  | `FITIFY_REQUIRE_AUTH` | `1` = every route except `/health`, `/video` and `/emg/ingest` needs a Firebase login. On in the Docker image. |
  | `FITIFY_FIREBASE_PROJECT` | Firebase project id the tokens must be for, default `fitify-975c2` |
  | `FITIFY_DEVICE_KEY` | If set, `/emg/ingest` requires this value in the `X-Device-Key` header |
  | `FITIFY_EMG_BEACON` | `0` = do not broadcast the UDP discovery beacon (the Docker image sets this) |
  | `FITIFY_OVERLAY_DAYS` | Delete overlay videos older than this, default 30 |
  | `GROQ_API_KEY` | Coach key (or `GROQ_API_KEY=` in `assets/.env` on a laptop) |
  | `FITIFY_GROQ_MODEL` | Coach model, default `openai/gpt-oss-120b` |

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
`video` field, `401` without a valid login when auth is on, and `429`
(`error_code: "busy"`) when 4 jobs are already queued or running (`MAX_PENDING`).
Uploads over 300 MB are refused.

#### `GET /analyze/<job_id>`

Poll this for progress and the result.

| Key | Meaning |
|---|---|
| `status` | `queued`, `processing`, `done` or `failed` |
| `stage`, `progress` | `queued`, `pose` (with `progress` 0-1), `scoring`, `overlay` |
| `result` | The report below, as soon as `status` is `done` |
| `overlay` | `pending`, `rendering`, `ready` or `failed`. It finishes after the score |
| `error_code`, `error` | When failed: a code (`unreadable`, `no_person`, `no_reps` or `error`) and a message the app can show as is. `no_person` means fewer than 3 frames had a detected pose; `no_reps` means a rep exercise had zero counted reps. In both cases **no score is produced** (plank and Russian twist keep their own scoring and are not failed for reps). |
| `reason` | Repeats `error_code`, kept for older app builds |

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
| `metrics` | `{label, score}[]` | Radar metrics, 4 to 6 (see below) |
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

| Kind | Radar metrics |
|---|---|
| `rep` | Range of Motion, then the sub-scores the form score is built from: Depth, Lockout, Tempo, Consistency, Symmetry (each only when it could be measured) |
| `hold` | Body Line, Stability, Endurance (45 s = 100), Alignment, Control |
| `twist` | Rotation Volume, Pace, Form, Rhythm, Range |

How the `rep` metrics are computed: Range of Motion is the average ROM across
reps, capped at 100%. The rest are the `sub_scores` of `models/form_metrics.py`
(depth 55, consistency 15, lockout 10, tempo 10, symmetry 10 points of the
form score; see [ML_PIPELINE.md](ML_PIPELINE.md)), so the radar and the overall
score always agree. A part that cannot be measured, such as symmetry on a
side-on clip, is **left out** rather than shown as a made-up 100, and the form
score re-weights the parts that remain.

The app currently displays the score, the radar, the breakdown bars, the
charts and the overlay video. It no longer displays `issues` or
`recommendations` on the report screen (removed at the team's request); they
are still returned and stored.

#### `GET /video/<job_id>`

Serves the overlay MP4 (`video/mp4`, range requests supported), or `202` while it
is still rendering. It is **not** behind the login on purpose (the video player
cannot always send headers); the 12-character random job id keeps it private. Jobs are kept in an in-memory map; after a server restart it falls back to
`results/server/<job_id>.mp4`, so overlays in older reports keep playing.

#### EMG endpoints (`scripts/emg_receiver.py`)

The ESP32 sensor (`hardware/fitify_emg/`, Wi-Fi mode) is a second client of
this server. The routes live in a Flask blueprint that `analysis_server.py`
registers; `python scripts/emg_receiver.py` also runs them alone (flask + numpy
only, no MediaPipe). The live signal is kept in memory only: the last
`KEEP_SECONDS = 150` seconds (the longest session, 90 s, plus its 13 s lead-in,
with room to spare). Each sensor name has its own buffer (the 8 most recent
sensors are kept), so two sensors never reset each other. Finished session
reports are also written to disk and deleted after 60 days.

| Endpoint | Meaning |
|---|---|
| `POST /emg/ingest` | Sent by the ESP32: `{device, fs, first_index, samples: [0-4095, ...], dropped, late}`. At 2000 Hz the firmware sends 400 samples per packet to a laptop it found by itself (5 packets a second) and 1000 per packet to a fixed server URL (2 a second). `first_index` is a running sample number, so lost packets are counted as `missing` rather than stitched together. An index that goes backwards (ESP32 rebooted) starts a fresh recording. `400` on malformed or out-of-range data, `403` unknown device (wrong or missing `X-Device-Key` when `FITIFY_DEVICE_KEY` is set), `413` packet too large (over 64 KB). Not behind the login: the sensor has no user. |
| `GET /emg/status` | `connected` (packet within 2 s), `device`, `fs`, `packets`, `samples_received`, `received_rate_hz`, `missing_samples`, `device_dropped`, `device_late` |
| `GET /emg/latest?seconds=5` | A 25 Hz causal envelope (`envelope`, `envelope_hz`) and min/max bins of the filtered signal (`signal_min`, `signal_max`), plus `rms`, `envelope_peak`, `clipping`, `artifact_pct`, `dc_counts`, `missing`. Values are ADC counts; the percent-of-max scale only exists inside a session (see below). |

`status`, `latest` and the session routes need the app's login when auth is on.

**Finding the server (laptop only).** Every 2 s the server broadcasts the text
`FITIFY1 <port>` as a UDP beacon on port 47800 from each of its network
addresses. The ESP32 listens on that port and sends to whoever announced
itself, so the laptop's IP can change without re-flashing. On a hosted server
the beacon is off (`FITIFY_EMG_BEACON=0`) and the firmware uses a fixed
`FITIFY_SERVER_URL` plus `FITIFY_DEVICE_KEY` from `config.h`. The laptop's
firewall must not block UDP 47800.

Processing (`models/emg_signal.py`, numpy + scipy): reject artifacts first
(lost samples, ADC-rail clipping, cable-knock spikes), then a 20-450 Hz
band-pass with 50/100/150/200 Hz notches, a masked moving-RMS envelope and
rest-noise removal. Reports use zero-phase filtering; the live views use causal
filtering so the newest point never moves. The ESP32 sends raw samples; all
filtering happens on the server. Rejected stretches are listed as `artifacts`
and shaded in the app, never filled with made-up values. Details in
[EMG_HARDWARE.md](EMG_HARDWARE.md).

**Timed sessions** (what the app uses):

| Endpoint | Meaning |
|---|---|
| `POST /emg/session` | `{exercise, kind: "rep"\|"hold", duration_s: 30\|60\|90}`. `409 sensor_offline` if no live stream. Returns `{id, relax_s, squeeze_s, ready_s, record_s}`. A session belongs to the signed-in user who started it; each user has at most one, and a new one replaces only that user's old one. Optional `device` picks a sensor by name, otherwise the most recently active one is used. |
| `GET /emg/session/<id>` | Only the owner can read it (anyone else gets `404 unknown session`, the same as a session that does not exist). `phase`: `relax` / `squeeze` (with `level`, the live raw signal level for the app's meter) / `ready` (all with `phase_left_s`, `phase_total_s`), `recording` (plus `elapsed_s`, `effort_now`, `trace` = last 8 s of effort at `trace_hz` with `trace_window_s`, causal so points never move, `contractions`), `done` (plus `report`), or `failed` (`reason`: `weak_squeeze` / `sensor_lost`) |
| `DELETE /emg/session/<id>` | Cancel (owner only, otherwise `404`) |

The timeline is counted in the ESP32's own samples, so phases line up exactly
with the signal: relax 5 s (resting floor = median envelope, first 0.5 s
skipped), squeeze 5 s (max = the sustained peak of the squeeze envelope; must clearly exceed rest or the session fails with
`weak_squeeze`), 3 s get-ready, then the recording. Effort is the envelope as a
percent of that max, with the rest noise removed in quadrature, with a resting deadband (2 to 8%, set from the
measured rest noise) so a relaxed muscle reads a flat 0. The report holds: `timeline` (effort % at 20 Hz),
`peak`, `avg_working` (mean while above 10%), `contractions` (hysteresis
18% on / 9% off for reps, 10% / 5% for holds; dips under 0.35 s are merged and
bursts under 0.3 s dropped; each with `start_s`, `end_s`, `peak`),
`time_under_tension`, `fatigue_pct` (drop in median frequency from a robust
trend across the working windows; 0 when the drop is within its own noise,
null with too little signal), `artifacts` (rejected stretches as
`{start_s, end_s}`) and `artifact_s`, `mdf_times` / `mdf_hz`, and `zones` (seconds in rest under 10%, light
10-30%, moderate 30-60%, hard 60%+). Each report and its raw signal are also
written to `results/emg/<id>.json` and `<id>_raw.npz` (gitignored; in Docker, the `overlays` volume holds `results/`).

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
  token, checked against the project in `FITIFY_FIREBASE_PROJECT`. Checking it
  only needs Google's public certificates: no service account and no cloud
  credentials. Set it on any server reachable from the internet. Analysis jobs
  and EMG sessions are tied to the uid that created them.
- **Waitress, one process.** Flask is served by Waitress (16 threads). It must
  stay a single process, because the EMG stream and sessions live in memory.
- **Busy server.** At most `FITIFY_MAX_ANALYSES` clips are processed at once, and
  at most 4 jobs may be queued or running; past that `/analyze` answers `429`
  instead of queueing without limit. Finished jobs are forgotten oldest first
  (200 kept), never one that is still running.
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
  mdfTimes, mdfHz, zones: {rest, light, moderate, hard}, artifacts,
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
| Limits | Message and brief are cut to 2000 characters each. Rate limit: 20 messages per user per 10 minutes, then `429` with `error_code: "rate_limited"` and a `Retry-After` header (with login off, the caller is identified by address) |

The system prompt asks for a warm, concise human-trainer tone, 2 to 4 short
sentences, `- ` bullets for lists, no em dashes, no headings, and to point form
questions to the Analyze tab. If the server or Groq can't answer,
`MockAssistantRepository` answers offline.
