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

### Analysis runs on a local server, not on the phone

**Decision:** The app uploads the clip to a Flask service that runs the
pipeline and returns JSON plus an overlay video.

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

### Groq for the coach, with an offline fallback

**Decision:** Groq's free OpenAI-compatible API (now `openai/gpt-oss-120b`; the original `llama-3.3-70b-versatile` was retired)
when a key exists; `MockAssistantRepository` otherwise.

**Why:** Free and fast for a class project, and the feature never breaks
without a key. The key in the client build is an accepted demo trade-off; a
server proxy is the production fix.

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

### Wi-Fi for the future EMG sensor

See [EMG_HARDWARE.md](EMG_HARDWARE.md). The ESP32 posts to the same analysis
server, so the phone never talks to the sensor and the design is identical on
iOS and Android.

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
