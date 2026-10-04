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

Pure NumPy (plus SciPy peak finding). Works on the same pixel-space landmarks,
using 2-D image-plane joint angles so numbers match what the overlay shows.

### Per-exercise configuration

Each exercise defines the three joints whose angle drives a rep (angle measured
at the middle joint), whether a rep bottoms out at a low or high angle, the
target angle for full range, and the resting angle.

| Exercise | Joints (vertex in middle) | Active | Target | Rest |
|---|---|---|---|---|
| squat | hip - knee - ankle | low | 90 | 170 |
| push-up | shoulder - elbow - wrist | low | 90 | 165 |
| hammer curl | shoulder - elbow - wrist | low | 55 | 160 |
| pull up | shoulder - elbow - wrist | low | 70 | 165 |
| shoulder press | hip - shoulder - elbow | high | 160 | 80 |
| lateral raise | hip - shoulder - elbow | high | 85 | 20 |
| leg raises | shoulder - hip - knee | low | 95 | 170 |
| hip thrust | shoulder - hip - knee | high | 170 | 120 |
| deadlift | shoulder - hip - knee | low | 95 | 170 |
| romanian deadlift | shoulder - hip - knee | low | 110 | 170 |
| plank | shoulder - hip - ankle | hold | 180 | - |
| russian twist | wrist offset from hips | twist | - | - |

### Signal and rep counting

1. Compute the angle per frame for the left and right side (only where all three
   joints have visibility of at least 0.4), interpolate gaps, smooth with a
   7-frame moving average, and average the two sides.
2. Count reps with an **adaptive hysteresis state machine**: thresholds come
   from the clip's own 5th and 95th percentile angles, so it adapts to how deep
   a given person goes. A rep becomes "active" once the angle gets within 30%
   of the range from its deepest point, tracks the most extreme angle reached,
   and closes once the angle comes back within 30% of the resting end. Less
   than 8 degrees of total movement means no reps.

### Metrics and the score (rep exercises)

| Metric | How |
|---|---|
| ROM per rep | `|rest - extreme| / |rest - target|`, capped at 120% |
| Consistency | Standard deviation of ROM across reps |
| Symmetry | Left vs right angle gap at each rep's extreme, **only when both sides have visibility of at least 0.6**; otherwise not scored |
| Tempo | Seconds per rep |

**Form score = ROM (up to 55) + consistency (up to 25) + symmetry (up to 20).**
When symmetry cannot be judged (filmed side-on), it gets the full 20 so the user
is not penalised for the camera angle. This fixed a real bug where side-filmed
push-ups were flagged as lopsided because the far arm was hidden.

Tips are generated from the same numbers: depth cue under 85% ROM, consistency
cue over 0.18 spread, balance cue over 14 degrees, slow-down cue under 1 s per
rep, and a note when symmetry was not scored.

### Plank (hold)

Finds the longest continuous segment where the shoulder-hip-ankle line stays
between 150 and 195 degrees (at least 0.8 s), then scores
`100 - deviation from 180 x 2.2 - wobble x 1.5`. Tips cover sagging hips (under
172), piking (over 188) and wobble.

### Russian twist

Tracks the horizontal wrist offset from the hip centre, scaled by shoulder
width, and counts peaks and valleys (`scipy.signal.find_peaks`). Score is 80
with at least 4 twists, else 60.

### Known limitation

Very fast, very shallow partial reps (for example record-attempt push-ups) can
undercount, because the angle barely swings and the adaptive thresholds miss
them. Normal-paced, full-range reps count correctly.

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
| `scripts/analysis_server.py` | The Flask service the app calls (see [BACKEND.md](BACKEND.md)) |

```bash
.venv312/bin/python scripts/shadow_trainer.py "clip.mp4"            # auto-detect
.venv312/bin/python scripts/shadow_trainer.py "clip.mp4" --exercise squat
```
