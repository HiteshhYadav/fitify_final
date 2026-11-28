# Design decisions and lessons learned

The choices that shaped Fitify, why they were made, and the bugs that taught
us something. Read this before proposing to change one of them.

## Architecture decisions

### Pose landmarks instead of raw video for classification

**Decision:** Reduce each frame to 33 BlazePose landmarks and classify the
sequence, rather than training a video model on pixels.

**Why:** About 840 training clips is far too few for a pixel-level video model,
which would also be hundreds of MB. Joint geometry over time is exactly the
signal that distinguishes exercises. The result is a 1.9 MB model at about 1 ms
per clip on CPU, and the same landmarks feed form scoring for free.

### Bi-GRU over LSTM, 1-D CNN or Transformer

**Decision:** A 2-layer bidirectional GRU, hidden 128, mean-pooled.

**Why:** Exercise identity is temporal. GRU matches LSTM on short sequences
with fewer parameters. Bidirectional is free because clips are analysed offline.
A Transformer is data-hungry and 32 steps is too short for it to help. The 1-D
CNN was kept as a controlled baseline on identical features; the GRU won.

### Analysis runs on a server, not on the phone

**Decision:** The app uploads the clip to a Flask service that runs the
pipeline and returns JSON plus an overlay video. The same server runs on a
laptop for development and hosted in the cloud for the demo.

**Why:** Per-frame pose estimation dominates the cost, not the 1 ms classifier.
Running it on-device would be slow and would mean shipping a heavy runtime.
Also, iOS cannot spawn a Python process: the original in-app
`Process.run('python', ...)` always failed silently and fell back to random
results. One server pipeline is shared with the offline Shadow Trainer, so
there is a single source of truth.

### ONNX for deployment

**Decision:** Export to ONNX and serve with ONNX Runtime on CPU.

**Why:** No PyTorch in the serving environment, a small artifact, and a clear
path to TFLite if inference ever moves on-device.

### Plan generation is a rule engine, not an LLM

**Decision:** `PlanEngine` deterministically builds plans from the profile.

**Why:** Predictable, explainable, testable, offline and free. The same profile
always yields the same plan, which matters for progress tracking and for
demoing.

### Hand-written microcopy, not generated

**Decision:** Greetings, session lines and completion messages come from curated
pools in `CoachCopy`.

**Why:** Generated filler reads like "AI slop". Short, factual, human lines feel
premium and never hallucinate.

### Firebase for accounts and data, with per-uid isolation

**Decision:** Firebase Auth + Firestore, everything under `users/{uid}`,
rules enforcing `request.auth.uid == userId`, uid-scoped local cache.

**Why:** Accounts must follow the user across devices, and one user must never
see another's data. Isolation is enforced in three places: rules, cache keys,
and `AuthGate` reloading every provider on each auth change.

### Groq for the coach, behind a server proxy, with an offline fallback

**Decision:** Groq's free OpenAI-compatible API (now `openai/gpt-oss-120b`; the
original `llama-3.3-70b-versatile` was retired). The **Groq key lives only on the
server**: the app calls `POST /coach/chat` (`scripts/coach_api.py`), the server
adds the system prompt and calls Groq, and `MockAssistantRepository` answers
offline if the server or Groq cannot.

**Why:** Free and fast for a class project, and the feature never breaks
without a key. The key used to be bundled into the app, where anyone can unpack
it from an APK; the proxy removed that. The server also limits each user to 20
messages per 10 minutes, so one account cannot drain the Groq quota.

### Light theme by default, dark optional

**Decision:** Light by default, dark as a Settings toggle, onboarding always
light. Theme applied before the first frame.

**Why:** Matches the reference design, avoids a flash of the wrong theme, and
keeps the onboarding look consistent.

### Discover as the default tab

**Decision:** The app opens on Discover (streak, weekly completion, activity,
recommendations); Home is purely the 28-day plan.

**Why:** The first screen should show progress at a glance. Home stays focused
on "what do I do today".

### No gender in recommendations

**Decision:** The recommender ignores gender.

**Why:** Gender-based steering is a stereotype. Everyone gets the full catalog,
scored by goals, activities and level.

### Honest empty states, no mock data

**Decision:** No fabricated numbers anywhere. No mock analysis fallback, no
seeded fake reports.

**Why:** Fake numbers that look real destroy trust, and they hid real bugs. The
team explicitly asked for this after random results appeared in demos.

### Wi-Fi for the EMG sensor (built)

See [EMG_HARDWARE.md](EMG_HARDWARE.md). The ESP32 posts to the same analysis
server, so the phone never talks to the sensor and the design is identical on
iOS and Android. It is working end to end with one sensor for 8 exercises.

### Raw samples go to the server, which does the filtering

**Decision:** The ESP32 sends raw ADC samples at 2000 Hz with a running index.
Filtering (DC and 50 Hz removal), the envelope and the report are computed on the
server (`models/emg_signal.py`).

**Why:** Fatigue is measured from the median frequency of the raw signal, which
an envelope-only stream would throw away. Filters are also easier to fix in one
server file than in firmware on every sensor. The running index makes lost
packets visible, so gaps are shown as zero signal and never invented.

### Calibrate each session, not once per person

**Decision:** Each EMG session starts with 5 s relaxed and 5 s of squeezing as
hard as possible. Effort is then shown as a percentage of that squeeze.

**Why:** The signal size depends on electrode placement, skin and the day, so a
saved maximum voluntary contraction (MVC) would go stale. A fresh squeeze per
session is quick and always matches the current placement. It replaced the
earlier MVC-calibration plan.

### UDP discovery on laptops, a device key on the hosted server

**Decision:** On a laptop the server broadcasts `FITIFY1 <port>` on UDP 47800
every 2 s and the sensor sends to whoever announced it. On the hosted server the
firmware uses a fixed `FITIFY_SERVER_URL` and sends an `X-Device-Key` header that
must match `FITIFY_DEVICE_KEY`.

**Why:** A laptop's address changes with every hotspot, and re-flashing the ESP32
each time would break demos. The cloud address never changes, but the internet
is open to everyone, so only a sensor holding the key may post data (the docker
stack refuses to start without a key). The sensor has no signed-in user, so it
cannot use the login check.

### Check Firebase logins on the server without a service account

**Decision:** `scripts/server_auth.py` verifies the app's Firebase ID token
using Google's public certificates and the project id. No service-account file,
no cloud credentials on the server. It is switched on with
`FITIFY_REQUIRE_AUTH=1` (default in the Docker image) and off on a laptop.

**Why:** A hosted server must not let strangers burn CPU and the Groq quota, but
a service-account key is one more secret that could leak. Public certificates
are enough to prove a token is valid. Off by default on a laptop so a hotspot
demo works with no internet.

### HTTPS with Caddy and a sslip.io address

**Decision:** Docker Compose runs the server behind Caddy, which gets and renews
a Let's Encrypt certificate by itself. With no domain, the server's IP written
with dashes (`203-0-113-10.sslip.io`) is used as the address.

**Why:** Android release builds block plain `http://`, and the sensor firmware
checks the certificate, so the hosted server needs real HTTPS. Caddy needs no
certificate setup, and sslip.io gives a valid name for an IP for free. See
[DEPLOYMENT.md](DEPLOYMENT.md).

## Bugs that shaped the code

### 1. Portrait vs landscape skew corrupted training

**Symptom:** A portrait shoulder press classified as a squat.

**Cause:** MediaPipe normalises x by width and y by height separately, so
non-square frames are stretched (about 3x between orientations). About 20% of
the dataset was portrait, so training data itself was distorted.

**Fix:** Convert to true-aspect pixel space (`x*W, y*H, z*W`) before saving
landmarks, and apply the same transform at inference.

**Lesson:** When a prediction is wrong, check the data representation before
blaming the model, and keep training and serving transforms identical.

### 2. "Everything is a squat"

**Symptom:** Non-squat clips came back as squat with high confidence.

**Cause:** MediaPipe returns all-zero landmarks when it finds no person. Those
blank frames went into the classifier, which collapsed to its most-biased
class.

**Fix:** Detection gating (keep frames with at least 8 visible landmarks) and
confidence scaled by pose coverage. Clean clips unchanged; 95.1% intact.

**Lesson:** Think about how a model fails, not only how accurate it is.

### 3. Random analysis results

**Symptom:** Wrong exercises and scores that changed on every run.

**Cause:** The app tried to spawn Python on iOS (impossible), caught the error,
and silently generated a random report.

**Fix:** The local HTTP analysis server, and removing the mock fallback
entirely. If the server is down, the user is told so.

### 4. Side-filmed reps flagged as lopsided

**Cause:** Filming from the side hides the far limb, so MediaPipe guesses its
position and the left/right gap looks huge.

**Fix:** Score symmetry only when both sides have visibility of at least 0.6;
otherwise mark it unscored and give full points.

### 5. Overlay videos would not play on iOS

**Cause:** OpenCV writes `mp4v`, which AVPlayer cannot play.

**Fix:** Transcode to baseline H.264 with the ffmpeg bundled in
`imageio-ffmpeg` (no system ffmpeg needed).

### 6. One bad metric broke the whole report

**Cause:** NaN/Infinity in the JSON is invalid; Dart rejected the entire
response.

**Fix:** `_clean()` turns non-finite floats into `null` on the server.

### 7. Users saw each other's data

**Cause:** Cache keys were not scoped by user, and providers were not reloaded
on account switch.

**Fix:** uid-scoped local keys, `AuthGate` reloading all providers per uid and
resetting them on sign-out, and Firestore rules for isolation.

### 8. Saved plan progress wiped on sign-in

**Cause:** `OnboardingProvider.loadForCurrentUser` reset to a blank profile and
called `notifyListeners()`, which fired the `PlanProvider` proxy with an empty
profile.

**Fix:** No intermediate notify during the load.

### 9. Finished workout did not show as finished

**Symptom:** After completing a session, Home still showed the same day as
active, and the app returned to the completed day's detail page.

**Cause, round 1:** The cached 28-day program was not rebuilt after completion.
**Cause, round 2:** The active day was computed as "today is done, so tomorrow",
which advanced only once per calendar date; a second workout on the same day
left the timeline stuck.

**Fix:** Track completed **program day numbers** (`completedDays`), compute
`activeDayNumber` as the first unfinished day, capture it before mutating state,
rebuild the program, then navigate to Home with `popUntil` +
`MainShell.requestTab`. Covered by `plan_completion_test.dart`.

### 10. Progress without history (or the reverse)

**Cause:** Plan progress and the history entry were two separate writes.

**Fix:** One Firestore `WriteBatch`, with an idempotent history document id.

### 11. Everyone shared one EMG session on the server

**Symptom:** With two users on the hosted server, one user's session could be
read, replaced or cancelled by the other.

**Cause:** The first EMG receiver kept a single global session, with no owner.

**Fix:** Sessions are tied to the signed-in user who started them. Each user has
at most one, a new one replaces only that user's old one, and anyone else gets
the same `404 unknown session` as for a session that does not exist. Sensors
also got their own buffers, so two devices do not reset each other.

### 12. A clip with no person still got a score

**Symptom:** A clip with nobody in it, or a rep exercise with no reps, could
still come back with a form score.

**Cause:** With no pose, the pipeline still produced numbers, and a rep exercise
with zero counted reps still went through scoring. This broke the "no fabricated
results" rule on the server side.

**Fix:** The job now fails with `error_code` `no_person` (fewer than 3 frames
with a detected pose) or `no_reps` (a rep exercise with zero reps), and the app
shows a message instead of a number.

### 13. The 28-day plan had no rest days

**Symptom:** The timeline asked for a workout every day, even for a
3-sessions-a-week plan.

**Cause:** The weekly split was cycled across all 28 days without looking at
weekdays, so "sessions per week" was ignored in practice.

**Fix:** Only the schedule's weekdays are training days. The rest are rest days
with an optional recovery session. The active day skips rest days and the streak
does not break on them. See [PLAN_ENGINE.md](PLAN_ENGINE.md).
