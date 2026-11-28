# ML pipeline

How Fitify recognises an exercise from a video and scores the form. This is
the technical core of the project.

| Fact | Value |
|---|---|
| Classes | 12 exercises |
| Input | 32 frames x 99 features (33 landmarks x xyz) |
| Model | Bidirectional GRU, ~0.47M parameters |
| Deployed file | `fitify_pose_gru.onnx`, 1,907,424 bytes (1.9 MB) |
| Held-out test accuracy | **95.1%** (reproduced with the deployed ONNX) |
| Classifier latency | 1.06 ms per clip on CPU, batch 1 (~940 clips/s) |
| Pose model | MediaPipe BlazePose, `pose_landmarker_full.task` |

## The big idea

Instead of feeding raw pixels to a large video model, every frame is reduced to
**33 body landmarks**, normalised so body size and camera position stop
mattering, and a small recurrent network classifies the sequence. The same
landmarks then drive rep counting and form scoring.

Why: with roughly 840 training clips, a pixel-based video model would overfit
and weigh hundreds of MB. Landmarks are a strong, low-dimensional description of
exactly what matters (joint geometry over time), which gives a 1.9 MB model that
runs on a plain CPU.

```mermaid
flowchart LR
    V[Video clip] --> E[MediaPipe BlazePose<br/>33 landmarks per frame]
    E --> PX[True-aspect pixel space<br/>x*W, y*H, z*W]
    PX --> G[Detection gating<br/>drop frames with < 8 visible joints]
    G --> S[Resample to 32 frames]
    S --> N[Normalise<br/>hip-centre + torso scale]
    N --> M[Bi-GRU ONNX<br/>12-class softmax]
    M --> C[Exercise + confidence x coverage]
    PX --> FM[form_metrics.analyze<br/>joint angles]
    C --> FM
    FM --> R[Score, reps, ROM,<br/>tempo, symmetry, tips]
```

## 1. Dataset

- **Source:** Kaggle `philosopher0808/gym-workoutexercises-video`.
- **Training data:** the `verified_data` folders only (`data_btc_10s` and
  `data_crawl_10s`, about 843 clips). Extraction merges same-named class
  folders across both roots.
- **Class balance:** uneven, roughly 67 to 195 clips per class.

### The 12 classes

`data/id_to_label.json`:

| id | label | id | label |
|---|---|---|---|
| 0 | deadlift | 6 | pull up |
| 1 | hammer curl | 7 | push-up |
| 2 | hip thrust | 8 | romanian deadlift |
| 3 | lateral raise | 9 | russian twist |
| 4 | leg raises | 10 | shoulder press |
| 5 | plank | 11 | squat |

**Dropped on purpose:** bench press, incline bench, tricep dips and barbell
biceps curl. They are usually filmed lying down or side-on, so limbs are hidden
and landmark visibility was poor. Twelve classes that work beat sixteen with
four adding noise.

The raw dataset, `data/landmarks.npz`, `checkpoints/` and `results/` are
gitignored (large and regenerable). Only the label maps, the ONNX model and the
pose model are committed.

## 2. Landmark extraction (`scripts/extract_landmarks.py`)

For each clip:

1. Run BlazePose (MediaPipe Tasks `PoseLandmarker`) on sampled frames to get 33
   landmarks, each `(x, y, z, visibility)`.
2. Resample to a fixed 32 frames across the clip.
3. **Convert to true-aspect pixel space**: `x*W, y*H, z*W`.
4. Filter by a visibility threshold (default 0.7) and a minimum brightness
   (default 50) so dark or poorly tracked clips do not pollute training.
5. Tag a rough camera angle (`angle_flag`: 0 front, 1 non-front, 2 unclear)
   from the shoulder-width to torso-length ratio. Clips are **not** dropped by
   angle; the flag is used to report test accuracy split by angle.

Output: `data/landmarks.npz` (`X`, `y`, `angle`) plus the label maps.

```bash
.venv312/bin/python scripts/extract_landmarks.py \
  --dataset "archive/verified_data/verified_data/data_btc_10s" \
            "archive/verified_data/verified_data/data_crawl_10s" \
  --num-frames 32 --vis-thresh 0.7 --min-brightness 50
```

### The aspect-ratio fix (important)

MediaPipe normalises `x` by frame **width** and `y` by frame **height**,
independently. For any non-square video that space is stretched, so the same
pose filmed in portrait vs landscape comes out skewed by roughly 3x, and the
later normalisation cannot undo it. About 20% of the dataset is portrait, so
this was corrupting **training**, not just inference: a portrait shoulder press
was being read as a squat.

Fix: multiply back by the real frame size (`x*W, y*H, z*W`, z shares the x
scale) before saving. **Every inference path must apply the same transform**,
using that clip's own width and height, or the bug returns at prediction time.

## 3. Normalisation (`models/dataset.py::normalize_sequence`)

Per frame:

1. **Re-origin to the hip centre** (midpoint of landmarks 23 and 24): removes
   where the person stands in the frame.
2. **Divide by torso length** (hip centre to shoulder centre, landmarks 11 and
   12): removes body size and distance from the camera.
3. Keep `x, y, z` and drop visibility: 33 x 3 = **99 features**.

Result: `(32, 99)` per clip. A tall person far away and a short person close up
doing the same squat produce nearly the same numbers.

## 4. Model (`models/nets.py`)

```
input (B, 32, 99)
  -> GRU(99 -> 128, 2 layers, bidirectional, dropout 0.3)   -> (B, 32, 256)
  -> mean pool over time                                     -> (B, 256)
  -> LayerNorm -> Dropout(0.3) -> Linear(256 -> 12)          -> logits
```

A `CNN1DClassifier` (three Conv1d blocks + global average pool) over the same
features is kept as a smaller, faster ablation baseline. The GRU won and is the
deployed model.

### Why these choices

| Choice | Reason |
|---|---|
| Landmarks, not pixels | Small data; geometry is the signal; tiny model; landmarks reused for scoring |
| Recurrent model | Exercise identity is a pattern over time; one frame is ambiguous mid-rep |
| GRU over LSTM | Fewer parameters, similar accuracy on short (32-step) sequences |
| Bidirectional | Clips are analysed offline as a whole, so future frames are free context |
| Not a Transformer | Data-hungry; 32 steps is too short for attention to pay off |
| Mean pooling | Identity is spread over the clip; robust to where the clip starts and ends |
| Class-weighted loss, not oversampling | Duplicating minority clips on a small set invites memorisation |

## 5. Training (`scripts/train.py`)

| Setting | Value |
|---|---|
| Split | Stratified per class, 70 / 15 / 15, seed 42, test set touched once at the end |
| Loss | Cross-entropy with inverse-frequency class weights, label smoothing 0.05 |
| Optimiser | AdamW, lr 1e-3, weight decay 1e-4 |
| Schedule | Cosine annealing |
| Batch size | 32 |
| Early stopping | On validation accuracy; the best checkpoint is restored before testing |
| Defaults | `--epochs 80 --patience 15`; the reported model was trained with `--epochs 120 --patience 20` |

```bash
.venv312/bin/python scripts/train.py --model gru --epochs 120 --patience 20
.venv312/bin/python scripts/train.py --model cnn --epochs 120 --patience 20
```

Outputs: `checkpoints/best.pt`, the ONNX export, `results/test_report.txt`
(test accuracy, classification report, confusion matrix, front vs non-front
breakdown), `results/confusion_matrix.npy`, `results/history.json`.

**ONNX export:** opset 17, input `landmarks`, output `logits`, dynamic batch and
frame axes. Served with ONNX Runtime on CPU, so the server needs no PyTorch.

**Kaggle:** `python scripts/make_notebook.py` generates
`fitify_pose_kaggle.ipynb`, a self-contained notebook that writes the modules,
extracts, trains both models and renders confusion matrices. This is how the
model was trained on a GPU.

## 6. Evaluation

- **95.1%** on the held-out 15% test split. `scripts/kaggle_eval.py` in
  `test_split` mode re-scores that split with the deployable ONNX file and
  reproduces the number, so it reflects what actually ships.
- `kaggle_eval.py` `external` mode and `scripts/eval_external.py` score
  untouched folders from the original dataset (`test/test`, `raw_data`) as a
  generalisation check. `raw_data` may overlap the verified set, so treat that
  number with care.
- Honest caveats: the test split is only about 125 clips, so the error bars are
  wider than "95.1" suggests; the split is per clip, not grouped by source
  video; the 1-D CNN's exact accuracy delta is not recorded.

## 7. Inference in production (`scripts/shadow_trainer.py`)

`dense_extract` reads the clip at a fixed ~14 fps (seek-based, frames resized to
640 px wide, capped at 360 frames on the server) and runs BlazePose on each
frame, returning pixel-space landmarks.

### Detection gating

MediaPipe returns an **all-zero frame** when it cannot find a person (bad light,
body out of frame). The old classifier fed all 32 sampled frames to the GRU,
including blank ones, so poorly filmed clips collapsed to the most-biased class
and came back as a confident **"squat"**.

`classify()` now:

1. Keeps only frames where at least 8 of 33 landmarks have visibility above 0.3.
2. Samples 32 frames from those.
3. Reports `confidence = softmax probability x coverage`, where coverage is the
   fraction of the clip that contained a detected pose.

Clean clips have coverage near 1.0, so they are unaffected and the 95.1% stands.
Bad clips now get the right label with honestly low confidence.

## 8. Form scoring (`models/form_metrics.py`)

NumPy plus SciPy (peak finding, smoothing). Works on the same pixel-space
landmarks, using 2-D image-plane joint angles so numbers match what the overlay
shows. The offline check is `scripts/test_form_metrics.py` (synthetic clips, no
video needed): `.venv312/bin/python scripts/test_form_metrics.py`.

### Per-exercise configuration

Each exercise defines the three joints whose angle drives a rep (angle measured
at the middle joint), whether a rep bottoms out at a low or high angle, the
target angle for full range, the resting angle, and how fast a controlled rep is.

| Exercise | Joints (vertex in middle) | Active | Target | Rest | Controlled rep |
|---|---|---|---|---|---|
| squat | hip - knee - ankle | low | 90 | 170 | 2.4 s |
| push-up | shoulder - elbow - wrist | low | 90 | 165 | 1.6 s |
| hammer curl | shoulder - elbow - wrist | low | 55 | 160 | 2.2 s |
| pull up | shoulder - elbow - wrist | low | 65 | 165 | 2.0 s |
| shoulder press | hip - shoulder - elbow | high | 160 | 80 | 2.0 s |
| lateral raise | hip - shoulder - elbow | high | 85 | 20 | 2.0 s |
| leg raises | shoulder - hip - knee | low | 95 | 170 | 2.0 s |
| hip thrust | shoulder - hip - knee | high | 170 | 120 | 2.0 s |
| deadlift | shoulder - hip - knee | low | 95 | 170 | 2.4 s |
| romanian deadlift | shoulder - hip - knee | low | 110 | 170 | 2.6 s |
| plank | shoulder - hip - ankle | hold | 180 | - | - |
| russian twist | wrist offset from hips | twist | - | - | - |

### Signal (what is measured)

1. Angle per frame for the left and right side. A joint under 0.4 visibility is
   treated as unseen (not guessed).
2. Tracking glitches are removed: a frame more than 30 degrees away from its
   neighbours is dropped, and for exercises where both limbs move together a
   frame where left and right disagree by more than 45 degrees is resolved in
   favour of the clearly more visible side (or dropped if neither is).
3. The two sides are fused **weighted by visibility** (squared, so a barely
   visible limb gets almost no vote), after aligning them by their median
   offset, so the signal does not jump when one limb leaves the picture. An
   occluded far arm no longer drags the near arm's angle.
4. Gaps are interpolated, then smoothed with a 3-point median and a quadratic
   Savitzky-Golay filter (about 0.5 s window). The old moving average padded the
   clip edges with zeros, which invented a fake rep at the start and end of every
   clip; that is gone.

### Rep counting

SciPy peak detection on the signal. A rep is a clear excursion toward the active
end of the range:

- it must be at least about 10 degrees, or 22% of the exercise's real range, and
  at least 40% of the typical rep in the clip, so wobble never counts but partial
  reps still do (and are graded as partial);
- reps must be at least 0.6 s apart;
- a rep cut by the start or end of the clip is kept only if at least half of its
  approach or return was seen; reps living mostly on interpolated frames are
  dropped;
- hammer curls, presses and lateral raises are counted per arm and merged when
  both arms peak together, so alternating and one-arm sets count correctly.

Less than 8 degrees of total movement means no reps. The server then fails the
job with `no_reps`; the CLI exits with the same message.

### Score (rep exercises)

Five sub-scores, each 0 to 1 with a smooth curve (no cliffs), combined as a
weighted average. Reps are weighted by how well they were tracked.

| Sub-score | Weight | What it measures |
|---|---|---|
| Depth | 55 | Per-rep range reached vs the target. 92% of the range or better is full credit, 80% scores about 0.8, 50% about 0.3. Lateral raise also loses a little for going past shoulder height |
| Consistency | 15 | Spread of rep depth (65%) and of rep time (35%). Needs 3 or more reps, otherwise not scored |
| Lockout | 10 | How close the start/finish position gets to a full reset, after an exercise-specific tolerance |
| Tempo | 10 | Full rep time against the controlled-rep time in the table |
| Symmetry | 10 | Left vs right angle gap at the end of each rep, 4 degrees of free slack |

A sub-score that cannot be judged is left out and the rest are re-weighted, so
nobody gets a free 20 points (or a penalty) for something that was not measured.
Symmetry is judged only when the exercise is two-sided, both limbs are at least
0.6 visible, the camera sees both sides (shoulder width at least 0.45 of torso
length, so not filmed side-on) and the two signals move together. A clean set
lands in the 90s, uneven or partial sets land clearly lower; the same clip always
gives the same score and 2 degrees of landmark jitter moves it by about a point.

Extra result fields (additive, the app ignores them): `sub_scores`,
`tracking_quality` (mean visibility of the reps), `rep_durations`,
`partial_reps`. `tempos` / `avg_tempo` keep their old meaning (time spent in the
working half of a rep, about half of `rep_durations`) so the server's tempo
radar is unchanged.

### Tips

Generated from the same numbers and kept short: the worst two or three weak
sub-scores quote what was measured ("about 78% of full range, around 106
degrees, aim for 90"), plus notes for partial reps, fewer than 3 reps, a front
view on squat/deadlift (depth is hard to see), reps too quick for the video's
frame rate, and low tracking quality.

### Plank (hold)

The body line is a **signed** angle: 180 is straight, below 180 the hips sag,
above 180 they pike up (the plain angle cannot tell the two apart, so the side
of the shoulder-ankle line the hips sit on decides). The hold is the longest
steady stretch (rolling 1 s spread of 6 degrees or less, line between 140 and
215, blips under 0.5 s bridged). Score is line (50%, 4 degrees of free slack),
stability (35%, robust spread) and duration (15%, about 20 s for full credit).
No steady stretch means a low score and a tip to refilm.

### Russian twist

Tracks the horizontal wrist offset from the hip centre in torso lengths (one
constant scale per clip) and counts peaks and valleys (`scipy.signal.find_peaks`).
Score is range of rotation (40%), left/right balance (25%), rhythm (20%) and
volume (15%), smooth rather than the old 80/60 switch. Fewer than 2 twists means
no score (the CLI refuses it; see below).

### Known limitations

- Very fast reps in a long clip are sampled coarsely (the extractor caps frames),
  so counts can come out low; a tip says so when reps are only a few frames long.
- Angles are 2-D. Filmed from the front, squat and deadlift depth is
  under-measured; side-on is best (a tip appears for squat, deadlift and RDL).
- `analysis_server.py` only gates `rep` exercises on zero reps, so a russian
  twist with fewer than 2 twists comes back as score 0 rather than `no_reps`.
  `scripts/shadow_trainer.py::score_failure` already treats it as `no_reps`
  (the CLI uses it); the server can call the same helper.

## 9. Script reference

| Script | Purpose |
|---|---|
| `scripts/extract_landmarks.py` | Dataset clips to `data/landmarks.npz` |
| `scripts/train.py` | Train GRU or CNN, test once, export ONNX |
| `scripts/make_notebook.py` | Generate the Kaggle notebook from repo code |
| `scripts/kaggle_eval.py` | Re-score test split or external folders with the ONNX |
| `scripts/eval_external.py` | Local external generalisation test |
| `scripts/predict.py` | Classify one or more videos (no PyTorch needed) |
| `scripts/demo_predict.py` | App-shaped demo: rejects low confidence (< 0.65) inputs |
| `scripts/shadow_trainer.py` | Full offline analysis: overlay MP4, dashboard PNG, markdown report in `results/shadow/<clip>/` |
| `scripts/test_form_metrics.py` | Synthetic-curve checks of rep counting and scoring (no video, no pytest) |
| `scripts/analysis_server.py` | The Flask service the app calls (see [BACKEND.md](BACKEND.md)) |

```bash
.venv312/bin/python scripts/shadow_trainer.py "clip.mp4"            # auto-detect
.venv312/bin/python scripts/shadow_trainer.py "clip.mp4" --exercise squat
```
