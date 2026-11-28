# Hardware (EMG module)

**Start here: [BUILD_GUIDE.md](BUILD_GUIDE.md)** (shopping list, wiring,
step-by-step build with checkpoints, troubleshooting).

| Path | What it is |
|---|---|
| `fitify_emg/fitify_emg.ino` | Current firmware. USB mode (Serial Plotter bench test) and Wi-Fi mode (streams to the server, a laptop or the hosted one). |
| `fitify_emg/config.example.h` | Wi-Fi, server URL and device key template. Copy to `config.h` (gitignored). |
| `fitify_emg/le_roots.h` | Let's Encrypt root certificates, used to check the hosted server's HTTPS certificate. |
| `BUILD_GUIDE.md` | How to build and test the sensor (the single shopping list). |
| `esp32_bioamp_bench_test/` | The first bench-test sketch (see below), kept unchanged. This is the canonical copy. |
| `EMG_BENCH_TEST_GUIDE.md` | The guide for that first sketch, kept as written (only a broken file link was fixed). This is the canonical copy. |

Server side: `scripts/emg_receiver.py` (also built into
`scripts/analysis_server.py`), `models/emg_signal.py` (band-pass 20-450 Hz, 50 Hz
notch and harmonics, artifact rejection, linear envelope, %MVC, reps, fatigue; needs
numpy and scipy), `scripts/emg_live_view.py`, and `scripts/test_emg_signal.py`
(synthetic-signal checks). The processing is described in
[`docs/EMG_HARDWARE.md`](../docs/EMG_HARDWARE.md).

## The first bench-test sketch

`esp32_bioamp_bench_test/` and `EMG_BENCH_TEST_GUIDE.md` are the team's
earlier bench-test work. **The copies in this folder are the canonical ones.**
`firmware/esp32_bioamp_bench_test/` is a legacy byte-for-byte duplicate of the
sketch, and `docs/EMG_BENCH_TEST_GUIDE.md` is now only a pointer to the guide
here. Edit the copies in `hardware/`, not the old ones.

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
| Wi-Fi | No | Optional, streams raw samples to `/emg/ingest` (finds a laptop server by itself, or posts to the hosted server over HTTPS with a device key) |
| ADC attenuation | `#if defined(...)` checks never match, so the call is skipped (harmless: 11 dB is the default) | Set directly |
