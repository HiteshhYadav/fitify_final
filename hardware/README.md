# Hardware (EMG module)

**Start here: [BUILD_GUIDE.md](BUILD_GUIDE.md)** (shopping list, wiring,
step-by-step build with checkpoints, troubleshooting).

| Path | What it is |
|---|---|
| `fitify_emg/fitify_emg.ino` | Current firmware. USB mode (Serial Plotter bench test) and Wi-Fi mode (streams to the server). |
| `fitify_emg/config.example.h` | Wi-Fi settings template. Copy to `config.h` (gitignored). |
| `BUILD_GUIDE.md` | How to build and test the sensor. |
| `esp32_bioamp_bench_test/` | The first bench-test sketch (see below), kept unchanged. |
| `EMG_BENCH_TEST_GUIDE.md` | The guide for that first sketch, kept unchanged. |

Laptop side: `scripts/emg_receiver.py` (also built into
`scripts/analysis_server.py`), `models/emg_signal.py`, `scripts/emg_live_view.py`.

## The first bench-test sketch

`esp32_bioamp_bench_test/` and `EMG_BENCH_TEST_GUIDE.md` are the team's
earlier bench-test work. They are byte-for-byte copies; the originals also still live at
`firmware/esp32_bioamp_bench_test/` and `docs/EMG_BENCH_TEST_GUIDE.md`, and an
almost identical copy is in the Arduino IDE sketchbook
(`OneDrive/Documents/Arduino/sketch_nov10a/`).

It reads GPIO34 at 500 Hz, removes the offset, applies a 50 Hz notch and a
200 ms RMS envelope, then a noise gate (5.0) and a x3.5 gain, and prints
`Muscle_Activation` for the Serial Plotter. Serial only, no Wi-Fi.

What `fitify_emg` changes compared to it:

| | First sketch | `fitify_emg` |
|---|---|---|
| Sample rate | 500 Hz, timed in `loop()` | 2000 Hz from a hardware timer, measured and printed |
| Plotter view | Gated activation only (rest forced to 0) | Raw filtered signal, envelope and threshold, so noise and clipping stay visible |
| Wiring check | None | Reads the resting voltage at boot and says what's wrong |
| Feedback | None | Onboard LED lights while the muscle is active |
| Wi-Fi | No | Optional, streams raw samples to `/emg/ingest` |
| ADC attenuation | `#if defined(...)` checks never match, so the call is skipped (harmless: 11 dB is the default) | Set directly |
