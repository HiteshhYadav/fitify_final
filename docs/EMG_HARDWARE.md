# EMG muscle-signal module

**Status: working end to end with one sensor, for 8 exercises.** The ESP32
firmware (`hardware/fitify_emg/`) streams raw samples over Wi-Fi to the server
(`scripts/emg_receiver.py`, `models/emg_signal.py`), and the app runs timed
Muscle Monitoring sessions (calibrate, record 30, 60 or 90 s, report) for hammer
curl, pull-up, push-up, shoulder press, lateral raise, squat, Romanian deadlift
(RDL) and plank. To build the sensor, follow
[`hardware/BUILD_GUIDE.md`](../hardware/BUILD_GUIDE.md): it is the **single
shopping list and build guide**. This document records the hardware decisions
and why.

Not built yet: a second sensor for left/right balance, syncing EMG with the
analysis video, and exercises beyond the 8 (deadlift, hip thrust, leg raises,
Russian twist).

## Why add EMG at all

Video tells us the **shape** of a rep. It cannot tell whether the right muscle
did the work. EMG measures the electrical activity in the muscle, which closes
three specific gaps in the vision pipeline:

| Vision-only gap | What EMG adds |
|---|---|
| Symmetry cannot be scored when filmed side-on (one limb is hidden) | Two EMG channels would give left/right balance regardless of camera angle (needs a second sensor, not built) |
| Compensation is invisible (a squat driven by the lower back looks the same as one driven by the glutes) | Activation per muscle shows which muscle actually fired |
| No fatigue signal | The drop in EMG median frequency across a set is a standard fatigue marker |

## Agreed hardware

| Part | Choice | Notes |
|---|---|---|
| Sensor | **Muscle BioAmp Patchy v0.2** (Upside Down Labs) | MyoWare 2.0 was ruled out: too expensive and too slow to ship |
| Microcontroller | **ESP32 DevKit V1 / ESP32-WROOM-32** | Built-in Wi-Fi, 12-bit ADC, 240 MHz. An Arduino would need a separate wireless module |
| Connection to the system | **Wi-Fi** to the existing analysis server | See "Why Wi-Fi" below |

### Muscle BioAmp Patchy v0.2 specs

| Spec | Value |
|---|---|
| Supply | **5 V** |
| Gain | x2420 (fixed) |
| Filter | 72-720 Hz band-pass, in hardware |
| Channels | 1 |
| Pins | VCC, GND, OUT |
| Electrodes | Snaps directly onto gel electrodes |
| Output | **Raw EMG**, centred near VCC/2 (not an envelope) |

Because the output is raw, the filtering, rectification and smoothing are done
in software (on the server, see below). That is extra work, but raw signal is
what makes fatigue (median frequency) analysis possible.

## Wiring

```
Patchy VCC  ->  ESP32 5V (VIN, while powered over USB)
Patchy GND  ->  ESP32 GND
Patchy OUT  ->  10 kOhm  ->  GPIO34  ->  20 kOhm  ->  GND
                               |
                             10 nF ceramic to GND
```

### Rules that are easy to get wrong

1. **The voltage divider on OUT is mandatory.** The Patchy runs at 5 V and its
   output can swing towards 5 V. The ESP32 ADC tops out at 3.3 V. With 10 k on
   top and 20 k to ground, 5 V becomes 3.33 V. (Two 10 k in series work as the
   20 k.)
2. **Use 10 nF across the 20 k, not 100 nF.** 100 nF would put the filter
   cutoff near 240 Hz and cut into the 72-720 Hz EMG band. 10 nF puts it near
   2.4 kHz, which only helps the ADC.
3. **Use ADC1, never ADC2.** ADC2 is taken by the Wi-Fi driver, and ADC2 has no
   DMA mode. We need both Wi-Fi and fast sampling.
4. **GPIO34** (or 32, 33, 35). Avoid GPIO36 and GPIO39, which have a documented
   glitch erratum. GPIO34/35 are input-only, which is good for analog.
5. **Battery only when electrodes are on skin.** Never wear the sensor while
   the ESP32 is plugged into a mains-powered USB port.

## Why Wi-Fi (not Bluetooth)

- **Classic Bluetooth is out:** iOS does not allow Classic Bluetooth serial
  without Apple's MFi programme.
- **BLE works but is tight:** iOS caps the packet size, which makes raw EMG at
  1000+ samples per second awkward.
- **Wi-Fi fits the architecture:** the analysis server is already where video
  is processed, so it is the natural place to fuse EMG with video. The ESP32
  becomes a second client of the same server, and **the phone never talks to
  the sensor**, so there is no platform-specific Bluetooth code for iOS or
  Android.
- For demos, use a phone hotspot or travel router; campus Wi-Fi often blocks
  device-to-device traffic.

Do not run Wi-Fi and BLE together on the ESP32: they share one radio.

## Shopping list

See **[`hardware/BUILD_GUIDE.md`](../hardware/BUILD_GUIDE.md), section 1**. That
list is the only one to buy from. It is smaller than the early draft of this
document: the onboard blue LED replaces the external LEDs and buttons, and a USB
power bank replaces the LiPo, charger and boost-converter circuit.

Still optional for later: a second Patchy (and another 10 kOhm, 20 kOhm and
10 nF set) for left/right balance, and an enclosure or strap.

## Firmware and signal processing

**Firmware (`hardware/fitify_emg/fitify_emg.ino`).** Written fresh rather than
from the Upside Down Labs sketches.

- **Sample rate: 2000 Hz** (`SAMPLE_RATE_HZ`), which covers the Patchy's
  72-720 Hz band. A hardware timer wakes a high-priority task that reads GPIO34
  (`analogRead()` is not safe inside the interrupt itself). Serial and Wi-Fi run
  at lower priority so they cannot slow sampling. If they fall behind, samples
  wait in a queue of 8192 samples (about 4 s) and are counted as dropped if it
  overflows.
- **USB mode** (no `config.h`): prints a smooth Muscle line and a threshold for
  the Arduino Serial Plotter, and lights the onboard LED while the muscle is
  active. This is the bench test.
- **Wi-Fi mode**: sends the **raw** samples with a running index (so lost packets
  are visible) by HTTP POST to `/emg/ingest`: 400 samples per packet (5 packets a
  second) to a laptop it found by itself, 1000 per packet (2 a second) to a fixed
  `FITIFY_SERVER_URL`. A fixed `https://` URL is checked against the Let's
  Encrypt roots in `le_roots.h` and sends the `X-Device-Key` header
  (`FITIFY_DEVICE_KEY`). See [DEPLOYMENT.md](DEPLOYMENT.md) and
  `hardware/fitify_emg/config.example.h`.

**Signal processing (`models/emg_signal.py`, on the server).** The chain is the
standard surface-EMG one. Checked on synthetic recordings (noise, 50 Hz and
150 Hz hum, bursts, a clipped stretch, a cable knock, a one-sample glitch, a
dropped packet) by `scripts/test_emg_signal.py`.

1. **Artifact rejection first.** A sample is rejected when it was lost on the
   network, sits at the ADC rails (within 4 counts of 0 or 4095: clipping), or
   is an isolated spike (a jump in the sample-to-sample difference more than 10
   times its local average, which a real contraction never produces because it
   raises the whole neighbourhood). Rejected samples are widened by 30 ms,
   zeroed before filtering (so they cannot ring into their neighbours) and
   left out of every average. The report lists them as `artifacts` and the app
   shades them; the line is only joined across them for drawing. A knock never
   becomes "150 % effort".
2. **Band-pass 20-450 Hz** (4th-order Butterworth) plus **notches at 50, 100,
   150 and 200 Hz** (Q 35, India mains). Finished recordings are filtered
   **zero-phase** (no delay, so reps line up with the real time); the live view
   is **causal** (past samples only), so the newest point is real and does not
   move on the next update.
3. **Rectify and smooth into a linear envelope:** moving RMS, 150 ms trailing
   window for the live view, 180 ms centred Hann window (about 120 ms effective)
   inside finished sessions. Masked samples are skipped, so there is no dip at
   the edge of a glitch. The envelope is sent at a fixed low rate (20 points a
   second for sessions, 25 for the home-screen line), never raw 2000 Hz.
4. **Per-session calibration instead of a saved MVC.** Each session starts with
   5 s relaxed and 5 s of squeezing as hard as possible. The relaxed noise floor
   is the median envelope with a robust spread (MAD). The maximum is the best
   sustained half second of the squeeze (a rolling median, so one knock cannot
   inflate it). Effort is "% of your max for this session", with the noise floor
   removed **in quadrature** (`sqrt(env^2 - rest^2)`, because independent noise
   adds as power), and a deadband set from the measured rest noise (2 to 8 %)
   so a relaxed muscle draws a flat line. If the squeeze is not clearly above
   rest, or too little clean signal is left, the session fails with
   `weak_squeeze` and the app asks to retry. Effort above 300 % is treated as a
   motion artifact, not drawn.
5. **Reps.** Hysteresis on the effort timeline (start above 18 %, end below 9 %;
   holds such as the plank: 10 % and 5 %). A dip shorter than 0.35 s stays
   inside one rep (1.5 s for holds), a burst shorter than 0.3 s (1 s for holds)
   is dropped, and with four or more reps anything under a quarter of the median
   rep peak is treated as a twitch.
6. **Fatigue.** `fatigue_pct` is the drop in **median frequency** (75-450 Hz,
   Welch average of three overlapping 0.25 s pieces per 0.5 s window), taken from
   a robust (Theil-Sen) trend line through the working windows, not from two
   noisy ends. Windows with any rejected sample, or well below the typical
   working effort (median frequency also rises with force), are skipped. A half
   second window scatters by about 5 %, so the drop must also clear its own
   standard error (2x); a smaller change is reported as `0.0` ("no detectable
   fatigue") and too little steady signal as `null`. On synthetic data with no
   spectral shift this gives a false alarm in about 1 in 15 sessions, and a
   strong shift is always found. The early-versus-late effort bars in the report
   are the second, simpler view of the same question.
7. **Zones** (rest under 10 %, light 10-30, moderate 30-60, hard 60 and above)
   count only the time that was not rejected, so the zone seconds can add up to
   slightly less than the recording.

What the app draws: long series are thinned with LTTB (about one point per two
pixels, keeps every peak), joined with a monotone cubic curve (it never dips
below the 0 line or overshoots a peak), on a fixed axis (0 to 100 % or the next
25 % step above the peak for sessions; a ratchet in round steps for the live
line), with round-number gridlines. Live traces scroll in from the right at a
fixed spacing.

Keeping the raw signal on the server is what makes fatigue (median frequency)
analysis possible.

## Syncing EMG with video (not built)

The hard part. EMG samples at 2000 Hz, video at about 30 fps, on
different clocks.

- **Preferred:** cross-correlate the EMG envelope with the joint-angle signal
  `form_metrics.py` already produces. The muscle fires in phase with the lifting
  phase, so the correlation peak gives the time offset, with no extra hardware.
- **Fallback:** an LED on the ESP32 that flashes at recording start, visible in
  the video and timestamped in the EMG stream.

## What the session report holds

| Field | Meaning |
|---|---|
| `timeline` | Effort in % of the session's max, 20 values a second (rejected stretches are bridged by a straight line) |
| `artifacts` | Rejected stretches as `{start_s, end_s}` (clipping, cable knocks, lost packets), and `artifact_s` for their total |
| `peak`, `avg_working` | Highest effort, and mean effort while above 10% |
| `contractions` | Each contraction with start, end and peak (18% on, 9% off, at least 0.3 s, short dips merged) |
| `time_under_tension` | Seconds with the muscle working |
| `fatigue_pct` | Drop in median frequency across the set (`0.0` when too small to tell from noise, null with too little signal) |
| `zones` | Seconds in rest, light, moderate and hard effort (rejected time excluded) |

Details are in [BACKEND.md](BACKEND.md). Left/right balance and recovery across
sessions are not built.

## Electrode placement for the first demo

Squat on the **vastus lateralis** (outer quad): easy to place, very visible
signal. Two electrodes on the muscle belly about 2 cm apart, the reference on a
bony spot. The SENIAM guidelines are the standard reference for placement.

**Biggest practical risk:** cable movement during squats creates artefacts much
larger than the real signal. Tape the sensor and cable down with a slack loop,
and keep the ESP32 on the waistband.

## Build order

| # | Step | State |
|---|---|---|
| 1 | Bench test: Patchy + ESP32 on a bicep, plot over serial | Done |
| 2 | Verified sample rate (2000 Hz, measured and printed at boot) | Done |
| 3 | Envelope | Done (server side: band-pass, notch, artifact rejection, linear envelope; plus a firmware envelope for the plotter and LED) |
| 4 | Stream over Wi-Fi to the server | Done (laptop discovery, or hosted over HTTPS) |
| 5 | Calibration | Done as a per-session squeeze, not a saved MVC |
| 6 | Sync with video | Not built |
| 7 | Second channel for left/right balance | Not built |
| 8 | Real values in the app | Done: setup, live session, report and history |

## Safety and consent

- Battery power only while electrodes are on skin.
- Electrodes are single-use and per person.
- Recording classmates requires informed consent; EMG is biometric data, so
  state how it is stored and for how long.
