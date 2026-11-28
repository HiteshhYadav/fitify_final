# Development guide

Day-to-day workflow, tests, conventions and step-by-step recipes for common
changes.

## Workflow

1. Pull the latest `main`.
2. Make the change in the smallest sensible scope. Don't refactor unrelated
   code in the same change.
3. Run the checks:

   ```bash
   flutter analyze
   flutter test
   ```

4. If you touched the analysis server or form metrics, run a real clip through
   it (see "Checking the analysis pipeline" below).
5. Commit with a clear message. **Commits are authored by the team member who
   made them, with no AI co-author trailers.**
6. Never commit `assets/.env`, `results/`, `checkpoints/`, `.venv312/`, the raw
   dataset, or video files. The `.gitignore` already covers these; check
   `git status` before committing anyway.

## Tests

| File | What it proves |
|---|---|
| `test/plan_completion_test.dart` | Completing today's workout marks the day done and advances the active day; a second workout on the same date still advances; completion persists across a provider reload (simulated app restart) |
| `test/multi_user_test.dart` | Two accounts on one device keep separate profiles and progress; a failed profile read never wipes saved progress; sign-out survives a Google sign-out error; the coach keeps its personal context through sign-in |
| `test/server_assistant_test.dart` | The coach sends the question and brief to the server, and falls back to offline replies when it can't answer |
| `test/emg_session_test.dart` | An EMG session report parses and survives the Firestore round-trip; live poll states parse; rep spread and early-vs-late effort are computed from the contraction peaks; the rule-based highlights show at most 3 items with real numbers only; hold sessions report time held; zone thresholds match the server; all 8 exercises have calibration cues |
| `test/score_color_test.dart` | The shared helper in `lib/core/theme/score_colors.dart`: overall score colours (60+ green, below orange) and ROM thresholds |
| `test/user_data_persistence_test.dart` | `AnalysisReport` (metrics + overlay video reference) and `ChatMessage` survive a JSON round-trip; completing a workout writes progress and exercise-level history exactly once |
| `test/widget_test.dart` | **Skipped on purpose.** Pumping the real app root needs Firebase, which is not initialised in the plain test VM. Re-enable with Firebase test mocks, never by weakening the auth flow |

Tests use fakes for storage, so they run without Firebase or a network.

Animated widgets with infinite animations (the pulse on the active day, the
session timer) do not settle under `pumpAndSettle`. Prefer provider-level unit
tests for logic, as the existing tests do.

## Conventions

- **State:** Provider + `ChangeNotifier` only.
- **Per-user state:** implement `loadForCurrentUser()` and `reset()`, and add
  both calls to `AuthGate`.
- **Persistence:** go through `LocalStorageService` and `FirestoreService`.
  Use a `WriteBatch` when two writes must succeed or fail together.
- **Styling:** `AppColors`, `AppTextStyles`, `AppRadius`, `AppSpacing`. No
  colour literals in widgets. Check light and dark.
- **Copy:** hand-written, in `CoachCopy` when reusable. No em dashes.
- **Honesty:** never show fabricated numbers. Use an empty state.
- **Comments:** explain *why*, especially around non-obvious invariants (the
  existing code does this well; keep the same density).
- **Python:** the server must keep reusing `shadow_trainer.py` and
  `form_metrics.py`; fix logic in one place.

## Recipes

### Add a screen

1. Create it under `lib/features/app/screens/`.
2. Use `Scaffold(backgroundColor: AppColors.background)` with an
   `AmbientBackground`, and `GlassSurface` for cards.
3. Navigate with `Navigator.push`, using the transitions in
   `core/navigation/page_transitions.dart` for consistency.
4. To jump to a tab from anywhere: `MainShell.requestTab(index)`.

### Add a new kind of per-user data

1. Model with `toJson` / `fromJson` in `lib/data/models/`.
2. Save/load methods in `FirestoreService` under `users/{uid}/<collection>`.
   The existing rules already cover everything under `users/{uid}/**`.
3. If it needs an offline copy, add a **uid-scoped** key in
   `LocalStorageService` (use `_scoped`).
4. Hold it in a provider with `loadForCurrentUser()` and `reset()`.
5. Wire both into `AuthGate`.
6. Add a JSON round-trip test like those in `user_data_persistence_test.dart`.

### Add an exercise to the plan library

Add an `Exercise(...)` entry to `lib/data/exercise_catalog.dart` with its muscle
group, modality and reps or duration. The plan engine and recommender pick it up
automatically. No ML changes are needed; the plan library is separate from the
12 analysable exercises.

### Add a new *analysable* exercise (video recognition)

This is a bigger change because the model has a fixed set of classes.

1. Collect labelled clips filmed so all limbs are visible.
2. Re-run `scripts/extract_landmarks.py` with the new class folder.
3. Retrain with `scripts/train.py` and check per-class accuracy in
   `results/test_report.txt`.
4. Replace `fitify_pose_gru.onnx`, `data/id_to_label.json` and
   `data/label_map.json`.
5. Add the exercise's joint config to `EXERCISES` in `models/form_metrics.py`
   (joints, low/high, target, rest, unit, cue).
6. Add it to `AnalyzableExercise` in `lib/data/models/analysis.dart` with a
   matching `slug` and an image in `assets/images/exercises/`.
7. Run a real clip through the server end to end.

### Change the analysis server's JSON

1. Update `_result_json` (and `_metrics_and_issues` if needed) in
   `scripts/analysis_server.py`. Keep `_clean()` on the output.
2. Update `AnalysisProvider._reportFromJson` and `AnalysisReport`
   (`toJson`/`fromJson`) so the field is parsed and stored.
3. Update the round-trip test.
4. Document the field in [BACKEND.md](BACKEND.md).

### Retrain the model

See [ML_PIPELINE.md](ML_PIPELINE.md#5-training-scriptstrainpy). Keep the split
seed (42) unless you intend to change the benchmark, and report the new test
accuracy honestly in the docs.

### Edit a diagram or a PDF in `docs/`

Edit the `.puml` or `.html` source and re-render; commands are in
[docs/README.md](README.md).

## Checking the analysis pipeline

```bash
.venv312/bin/python scripts/analysis_server.py &
curl http://127.0.0.1:8000/health
curl -F "video=@some_clip.mp4" http://127.0.0.1:8000/analyze     # returns a job_id
curl http://127.0.0.1:8000/analyze/<job_id> | python3 -m json.tool
```

Or offline, with a full report written to `results/shadow/<clip>/`:

```bash
.venv312/bin/python scripts/shadow_trainer.py some_clip.mp4
```

Things to confirm: the exercise and confidence are sensible, `rep_count`
matches what you see, and `overlay_url` plays.

## Demo checklist

Pick one server, then check the rest.

**Hosted server and release APK (no laptop needed)**

1. The EC2 machine is running and `curl https://<address>/health` returns `ok`
   (see [DEPLOYMENT.md](DEPLOYMENT.md)). `deploy/.env` has the Groq key and the
   device key.
2. The APK was built with `--dart-define=FITIFY_SERVER=https://<address>` and
   installed on the phone, which has internet.
3. The sensor's `config.h` has `FITIFY_SERVER_URL` and the same
   `FITIFY_DEVICE_KEY` as the server, and the hotspot is 2.4 GHz.

**Laptop server**

1. `assets/.env` has the Groq key if you want the online coach.
2. Analysis server running, `/health` returns `ok`.
3. Phone and laptop on a network you control (hotspot or travel router), and
   the app built with `--dart-define=FITIFY_SERVER=http://<laptop-ip>:8000` for a
   real phone (the default address only works for a simulator, emulator, web or
   desktop). The laptop firewall allows TCP 8000 and does not block UDP 47800 (the sensor discovery beacon).

**Both**

1. Firestore rules are deployed.
2. A test account that has finished onboarding, plus a fresh account to show
   onboarding.
3. A short, well-lit clip of a supported exercise, full body in frame.
4. **EMG sensor:** the electrodes are on clean skin, the sensor is on a power
   bank (never plugged into a mains-powered laptop while worn), and the blue LED
   has blinked its 3 s calibration while you stayed relaxed. In the app,
   Analyze > Muscle Monitoring shows the sensor as connected before you start a
   session. Rehearse one full session (5 s relax, 5 s squeeze as hard as you
   can, 3 s get ready, then record).

## Git on a Mac after an Xcode update

If git refuses to run with "You have not agreed to the Xcode license
agreements", run `sudo xcodebuild -license accept` once. Until then this works:

```bash
DEVELOPER_DIR=/Library/Developer/CommandLineTools git status
```
