# EMG muscle-signal module (planned)

**Status: hardware in progress.** Firmware for build steps 1-4 exists
(`hardware/fitify_emg/`, compile-checked, **not yet tested on real hardware**),
plus a laptop-side receiver (`scripts/emg_receiver.py`) and live viewer. The
app still has only a placeholder screen (`lib/features/app/screens/emg_screen.dart`)
and a draft data contract (`lib/data/models/emg.dart`), both with mock values
clearly marked as mock. To build the sensor, follow
[`hardware/BUILD_GUIDE.md`](../hardware/BUILD_GUIDE.md). This document records
the hardware decisions the team has agreed.

## Why add EMG at all

Video tells us the **shape** of a rep. It cannot tell whether the right muscle
did the work. EMG measures the electrical activity in the muscle, which closes
three specific gaps in the vision pipeline:

| Vision-only gap | What EMG adds |
|---|---|
| Symmetry cannot be scored when filmed side-on (one limb is hidden) | Two EMG channels give left/right balance regardless of camera angle |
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

Because the output is raw, rectification and smoothing happen in firmware. That
is extra work, but raw signal is what makes fatigue (median frequency) analysis
possible.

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

**Core**

- Muscle BioAmp Patchy v0.2 x1
- ESP32 DevKit V1 / WROOM-32 x1, plus its USB cable
- Disposable Ag/AgCl gel electrodes x100
- Jumper wire kit (M-M, M-F, F-F), mini breadboard

**Passives**

- Resistors: 10 kOhm and 20 kOhm for the divider; 220 Ohm for LEDs (a resistor
  assortment kit is simplest)
- Capacitors: 100 nF ceramic (decoupling), 10 uF electrolytic (bulk), 10 nF
  ceramic (ADC input) (a ceramic assortment kit is simplest)

**Testing**

- LEDs x2-5, push buttons x1-2
- Multimeter (essential for checking the divider)
- Alcohol wipes, medical tape or self-adhesive wrap, a razor for hairy skin
- Optional: skin prep gel (Nuprep)

**Later**

- A second Patchy (left/right balance)
- Battery: 3.7 V LiPo + TP4056 charger + **boost converter to 5 V** (MT3608 or
  similar), because the Patchy needs 5 V
- External ADC, only if testing shows the ESP32 ADC is not good enough
- Enclosure, strap or mount

## Firmware plan

Start from Upside Down Labs' ready-made sketches rather than writing from
scratch: <https://github.com/upsidedownlabs/Muscle-BioAmp-Arduino-Firmware>
(`EMGFilter`, `EMGEnvelope`). Adapt them for the ESP32:

- Pin `A0` to `GPIO34`.
- 10-bit ADC (0-1023) to 12-bit (0-4095).
- Their reference rate (about 500 Hz) is fine for a first signal. The full
  720 Hz band needs about 1500 Hz or more, which means timer-driven or I2S DMA
  sampling; plain `analogRead()` in a loop is too slow.
- Test that starting Wi-Fi does not disturb a running ADC1 DMA scan.

**What was built (`hardware/fitify_emg/fitify_emg.ino`):** written fresh rather
than from the Upside Down Labs sketches. A hardware timer wakes a sampling task
2000 times a second (`analogRead()` is not safe inside the interrupt itself);
serial and Wi-Fi run at lower priority so they cannot slow sampling. The
firmware computes a 100 ms envelope only for the Serial Plotter and the LED. In
Wi-Fi mode it sends the **raw** samples (with a running index, so lost packets
are visible) by HTTP POST to `/emg/ingest`, and the server does the filtering
and envelope in `models/emg_signal.py`. Keeping the raw signal on the server is
what makes fatigue (median frequency) analysis possible later.

Signal processing: rectify, then a moving RMS envelope (100-250 ms window).
Normalise to the user's **maximum voluntary contraction (MVC)**; without MVC
normalisation, "activation %" is meaningless between people and placements.
India's mains is 50 Hz, so a 50 Hz notch filter may be needed.

## Syncing EMG with video

The hard part. EMG samples at about 1000 Hz, video at about 30 fps, on
different clocks.

- **Preferred:** cross-correlate the EMG envelope with the joint-angle signal
  `form_metrics.py` already produces. The muscle fires in phase with the lifting
  phase, so the correlation peak gives the time offset, with no extra hardware.
- **Fallback:** an LED on the ESP32 that flashes at recording start, visible in
  the video and timestamped in the EMG stream.

## Metrics (already in the data contract)

| Field in `emg.dart` | Planned computation |
|---|---|
| `activationPct` | Mean RMS during the lifting phase, as % of MVC |
| `fatigueIndex` | Slope of median frequency across the reps of a set |
| `leftBalancePct` | Left RMS / (left + right RMS), per rep |
| recovery | Needs data across sessions (later phase) |

## Electrode placement for the first demo

Squat on the **vastus lateralis** (outer quad): easy to place, very visible
signal. Two electrodes on the muscle belly about 2 cm apart, the reference on a
bony spot. The SENIAM guidelines are the standard reference for placement.

**Biggest practical risk:** cable movement during squats creates artefacts much
larger than the real signal. Tape the sensor and cable down with a slack loop,
and keep the ESP32 on the waistband.

## Build order

1. Bench test: Patchy + ESP32 on a bicep, plot over serial, confirm the signal
   jumps on a flex. Do nothing else until this works.
2. Reach a verified sample rate (DMA or timer).
3. Envelope in firmware.
4. Stream over Wi-Fi to the analysis server.
5. MVC calibration flow.
6. Sync with video.
7. Second channel for left/right balance.
8. Replace the mock values in `emg_screen.dart` with real ones.

Steps 1-4 are a demo on their own. Steps 6-7 are where the novelty is.

## Safety and consent

- Battery power only while electrodes are on skin.
- Electrodes are single-use and per person.
- Recording classmates requires informed consent; EMG is biometric data, so
  state how it is stored and for how long.
