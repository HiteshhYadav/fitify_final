# Fitify EMG sensor: build guide

A step-by-step guide for people who have not built electronics before. Follow
the stages **in order** and do not skip a checkpoint: each one proves the
previous stage works, so when something breaks you know exactly where.

## What you are building

A small muscle sensor that measures the electrical activity of a muscle while
you exercise, and sends it to the Fitify server over Wi-Fi. The server is either
the Fitify server on your laptop or the hosted one on AWS (stage 6 covers both).

```
  skin        Muscle BioAmp         10k / 20k            ESP32            Wi-Fi           laptop
electrodes -> Patchy (amplifies) -> divider (5 V to -> (reads it 2000 -> (phone     -> emg_receiver.py
              outputs 0-5 V         3.3 V, protects     times a sec)     hotspot)       + live graph
                                    the ESP32)
```

- The **Patchy** sticks onto the muscle through gel electrodes and turns the tiny
  muscle signal into a voltage the ESP32 can read.
- The **voltage divider** (two resistors) shrinks the Patchy's 0-5 V output to
  0-3.3 V. The ESP32 is damaged by more than about 3.6 V on a pin, so this is
  not optional.
- The **ESP32** is a small computer with Wi-Fi. It reads the voltage and sends
  it to the laptop.
- **"Pairing"** here is not Bluetooth. With a laptop server, the ESP32 and the
  laptop join the **same Wi-Fi network** (a phone hotspot). The server shouts its
  address on that network every 2 seconds and the ESP32 picks it up, so you never
  type an address. With the hosted server, the ESP32 posts to the server's
  `https://` address over the hotspot's internet. Either way, the phone app never
  talks to the sensor directly: it talks to the server.

## 1. Shopping list

Buy these for one sensor. "Spare" items are cheap and save a trip if one breaks.

| # | Part | Qty | What to check when buying |
|---|---|---|---|
| 1 | **Muscle BioAmp Patchy v0.2** (Upside Down Labs) | 1 | Buy the kit if offered: it usually includes the reference cable and some electrodes. Check how its VCC / GND / OUT pins come out (see stage 3). |
| 2 | **ESP32 DevKit V1** (ESP32-WROOM-32, 30 pins, often sold as "DOIT ESP32 DevKit V1") | 1 + 1 spare | Must be the classic **ESP32**, not ESP32-C3, S2 or S3 (those have different pins). Pin headers already soldered. |
| 3 | USB cable for the ESP32 (micro-USB on most V1 boards) | 1 | Must be a **data** cable. Many cheap cables only charge; those won't work. |
| 4 | Ag/AgCl gel snap electrodes ("ECG electrodes", chemist shops sell them) | 50 | Single use: one set per person per session. |
| 5 | Half-size breadboard (400 points) | 1 | |
| 6 | Jumper wires, **female-to-male** | 10 | Female end goes on a board pin, male end into the breadboard. |
| 7 | Jumper wires, male-to-male | 5 | Spare. |
| 8 | Resistor **10 kOhm** | 2 + spares | Colour bands brown-black-orange (4-band) or brown-black-black-red (5-band). |
| 9 | Resistor **20 kOhm** | 2 + spares | Red-black-orange (4-band) or red-black-black-red (5-band). If you can't find 20k, two 10k in a row make 20k. A resistor assortment kit covers 8 and 9. |
| 10 | Ceramic capacitor **10 nF** (printed "103") | 2 | Small, usually yellow or brown. **Not** 100 nF ("104"): that would cut into the muscle signal. |
| 11 | Digital multimeter | 1 | Essential. You will use it at every stage. |
| 12 | USB power bank (any phone power bank) | 1 | Powers the ESP32 when it's worn. Safer than a laptop. |
| 13 | Alcohol swabs, medical tape or a stretch bandage | some | Skin prep, and holding cables still. |

**Later (not needed now):** a second Patchy + another 10k/20k/10nF set for
left/right balance, a small box and a strap for the ESP32.

**You don't need** external LEDs, push buttons, 100 nF / 10 uF capacitors or a
LiPo + charger + boost converter (they were on an early draft of the list). The
ESP32's built-in blue LED is used instead, and a power bank replaces the battery
circuit. This section is the only shopping list; [`docs/EMG_HARDWARE.md`](../docs/EMG_HARDWARE.md)
explains the design.

## 2. Safety rules (read before stage 5)

1. **When electrodes are on skin, nothing in the circuit may connect to mains
   power.** Either the laptop runs on battery (charger unplugged, no HDMI
   monitor, no powered USB hub), or the ESP32 runs from a power bank.
   **Never** wear it while plugged into a desktop PC.
2. Keep both measuring electrodes and the reference on the **same limb**. Never
   place electrodes across the chest.
3. Don't use electrodes on broken or irritated skin. Stop if the skin itches or
   burns. Use new electrodes for each person.
4. Never connect the Patchy OUT straight to the ESP32. Always go through the
   divider.
5. Recording classmates needs their informed consent (EMG is biometric data).

## 3. Software setup (once per laptop)

1. Install **Arduino IDE 2** (arduino.cc).
2. In Arduino IDE: **File > Preferences > Additional boards manager URLs**, add:
   `https://espressif.github.io/arduino-esp32/package_esp32_index.json`
3. **Tools > Board > Boards Manager**, search `esp32`, install **"esp32 by
   Espressif Systems"**, version **3.x**. (The firmware was compile-checked with
   3.3.12.)
4. Plug the ESP32 in with the USB cable. Open **Tools > Port**. A new `COM`
   port (Windows) or `/dev/cu.usbserial...` / `/dev/cu.SLAB...` (Mac) should
   appear. If not: try another cable (charge-only cables show nothing), then
   install the USB driver for the chip printed near the USB socket: **CP2102**
   (Silicon Labs "CP210x VCP driver") or **CH340** (WCH "CH341SER").
5. Python for the receiver:
   - Windows: `py -3.11 -m pip install flask numpy matplotlib`
   - Mac (team venv): `.venv312/bin/pip install -r requirements.txt`

## 4. Know your parts

**ESP32 DevKit V1 pins you'll use.** Labels are printed next to each pin; always
trust the printed label over this picture. On most DOIT boards they are on the
same side as the `EN` pin:

```
           (top, away from USB)
   EN   o                  o  D23
   VP   o  <- don't use    o  D22
   VN   o  <- don't use    o  TX0
   D34  o  <- SIGNAL IN    o  RX0
   D35  o  (2nd sensor,    o  D21
   ...      later)         ...
   GND  o  <- GROUND       o  GND
   VIN  o  <- 5 V OUT      o  3V3
           [ USB socket ]
```

- **VIN**: while the ESP32 is on USB, this pin gives out about 5 V. It powers the
  Patchy. (Some boards label it `5V`.)
- **GND**: ground, the shared "0 V" for everything.
- **D34** (GPIO34): the analog input that reads the muscle signal.
- Blue LED: built in, on GPIO2. The firmware uses it to show muscle activity.

**Breadboard.** Each numbered row of 5 holes (a-e, and separately f-j) is
connected inside. The long rails along the edges marked `+` (red) and `-`
(blue) are connected along their length. Some breadboards break the rails in
the middle: keep everything in one half, or check with the multimeter's
beep (continuity) mode.

**Resistors** have no direction. **The 10 nF ceramic capacitor** has no
direction either.

**Patchy pins.** Look at where VCC, GND and OUT come out:
- **Male pins**: use female-to-male jumpers (female end onto the pin).
- **A small plug with a cable**: use that cable and follow the labels.
- **Bare holes or pads**: a 3-pin male header must be soldered on. Ask a lab
  assistant; it takes five minutes.

## 5. Wiring table

Use the colours suggested so anyone can check the board at a glance:
**red = 5 V, black = ground, yellow = raw Patchy signal, green = safe signal
to the ESP32.**

| # | From | To | Wire / part |
|---|---|---|---|
| 1 | ESP32 **VIN** | breadboard **red (+) rail** | red F-M jumper |
| 2 | ESP32 **GND** | breadboard **blue (-) rail** | black F-M jumper |
| 3 | Patchy **VCC** | red (+) rail | red F-M jumper |
| 4 | Patchy **GND** | blue (-) rail | black F-M jumper |
| 5 | Patchy **OUT** | row **10**, hole a | yellow F-M jumper |
| 6 | row **10** (hole b) | row **15** (hole b) | **10 kOhm** resistor |
| 7 | row **15** (hole c) | blue (-) rail | **20 kOhm** resistor |
| 8 | row **15** (hole d) | blue (-) rail | **10 nF** capacitor |
| 9 | row **15** (hole e) | ESP32 **D34** | green F-M jumper |

Breadboard picture (rows 10-15, left half):

```
            a     b     c     d     e
 row 10:  [OUT]--10k-.
 row 11:             |
 row 12:            10k
 row 13:             |
 row 14:             |
 row 15:           --'--20k---10nF---[to D34]
                         |      |
 blue rail (-) ==========+======+=========== (GND from ESP32 and Patchy)
 red rail  (+) ============================== (VIN from ESP32 -> Patchy VCC)
```

Row 15 (the "middle" of the divider) is the only point that connects to the
ESP32's signal pin.

## 6. Build stages

### Stage 1: ESP32 alone (proves the computer side works)

1. Nothing connected to the ESP32 except USB.
2. Arduino IDE: **File > Open** `hardware/fitify_emg/fitify_emg.ino`.
3. **Tools > Board > esp32 > DOIT ESP32 DEVKIT V1**. **Tools > Port**: your port.
4. Click **Upload** (the arrow). If it stops at `Connecting....____`, hold the
   **BOOT** button on the ESP32 until the percentage starts.
5. **Tools > Serial Monitor**, set **115200 baud**, press the ESP32's **EN**
   (reset) button.

**Checkpoint:** you see `Fitify EMG starting` and a `GPIO34 resting voltage`
line (it will warn about the wiring: expected, nothing is connected yet), and
the blue LED blinks for 3 seconds.

### Stage 2: build the divider (nothing powered)

1. Unplug the ESP32.
2. Measure each resistor with the multimeter (Ohm setting) before placing it:
   10k should read 9.8-10.2 k, 20k should read 19.6-20.4 k. This catches mixed-up
   resistors, which is the most common mistake.
3. Place rows 6, 7 and 8 of the wiring table (the 10k, the 20k, the capacitor).

**Checkpoint:** multimeter on Ohms between row 10 and the blue rail reads about
**30 k** (10k + 20k in series).

### Stage 3: power the Patchy, but don't connect D34 yet

1. Connect wiring rows 1-5 (VIN, GND, Patchy VCC, GND, OUT). **Leave row 9
   (D34) disconnected.**
2. Plug the ESP32 back into USB.
3. Multimeter on DC volts, black probe on the blue rail:
   - red probe on the red rail: about **4.3-5.0 V** (Patchy power),
   - red probe on row 10 (Patchy OUT): call this **A**,
   - red probe on row 15 (divider middle): call this **B**.

**Checkpoint:** B is about **two thirds of A**, and B is **never above 3.4 V**.
(Without electrodes, A may sit anywhere up to the 5 V level, which is fine.)
- B is about one third of A: the 10k and 20k are swapped. Swap them.
- B above 3.4 V: a resistor is wrong or missing. **Stop and fix it before
  stage 4.**

### Stage 4: connect the signal pin

1. Unplug USB. Connect wiring row 9 (row 15 to D34). Plug USB back in.
2. Serial Monitor, press **EN**.

**Checkpoint:** the voltage line shows a value between 0.15 V and 3.3 V. With no
electrodes the Patchy may max out and print "Very high": that's normal at
this point. "Almost 0 V" means D34 isn't connected to row 15, or the Patchy
has no power.

### Stage 5: first muscle signal (the bench test)

**Safety first: unplug the laptop charger and any monitor.**

1. Clean the inside of the upper arm with an alcohol swab and let it dry.
2. Snap two electrodes onto the back of the Patchy and stick it **along the
   middle of the biceps**, in line with the muscle (not across it).
3. Snap the third electrode onto the reference cable and stick it on a **bony
   spot with no muscle**: the point of the elbow or the bony bump of the wrist.
4. Tape the cables down with a little slack, so they don't tug when you move.
5. Serial Monitor: press **EN**. Expect `Wiring looks OK` (about 1.3-1.8 V).
   Keep the arm **completely relaxed while the blue LED blinks** (3 s): it is
   learning your resting level.
6. Close the Serial Monitor and open **Tools > Serial Plotter** (115200 baud).

**Checkpoint (this is "step 1" in docs/EMG_HARDWARE.md):** relaxed, the
smooth **Muscle** line stays near 0, under the **Threshold** line. Flex the
biceps hard: Muscle rises well above Threshold as a smooth hump and the **blue
LED lights up**. Relax: it drops back. Do this 5 times. (**Floor** and
**Scale_Top** are flat reference lines that keep the y-axis from jumping;
ignore them. To also see the spiky raw signal, set `PLOT_RAW_SIGNAL` to 1 at
the top of the sketch.)

The Serial Monitor also printed `Measured sample rate: ... Hz`. It should say
about **2000**. That is "step 2" (a verified sample rate).

### Stage 6: send it over Wi-Fi to the server

Pick the server first:

- **Laptop server (default, best for building and testing).** Leave
  `FITIFY_SERVER_URL` **unset**. The server announces itself and the ESP32 finds it.
- **Hosted server (the phone app's server, no laptop needed).** Set
  `FITIFY_SERVER_URL` **and** `FITIFY_DEVICE_KEY` (step 5 below).

1. **Hotspot.** Turn on a phone hotspot. It must be **2.4 GHz** (on iPhone turn
   on **Maximise Compatibility**; on Android set the band to 2.4 GHz). For a
   laptop server, connect the **laptop** to the same hotspot. For the hosted
   server the hotspot needs mobile data.
2. **Laptop address (only to check the result in a browser).** Windows: run
   `ipconfig` and copy the **IPv4 Address** under "Wireless LAN adapter Wi-Fi"
   (looks like `172.20.10.2` or `192.168.43.12`). Mac: `ipconfig getifaddr en0`.
   The ESP32 does **not** need it.
3. **Firewall (laptop server).** The server broadcasts `FITIFY1 <port>` on
   **UDP 47800** and the ESP32 listens for it, so the firewall must not block UDP
   47800 (and must allow TCP 8000 for the data). Windows: Settings > Network &
   internet > Wi-Fi > (the hotspot) > set **Network profile type: Private**, and
   click **Allow** when Windows asks whether to allow Python.
4. **Start the server** from the repo folder:
   - Windows: `py -3.11 scripts\emg_receiver.py`
   - Mac: `.venv312/bin/python scripts/emg_receiver.py`

   (If `scripts/analysis_server.py` is already running, skip this: it includes
   the receiver and the same beacon. Don't run both, they share port 8000.)
5. **Configure the ESP32.** In File Explorer / Finder, open
   `hardware/fitify_emg/`, copy `config.example.h` and rename the copy to
   **`config.h`**. Edit it: hotspot name and password (both case-sensitive).
   - **Laptop server:** change nothing else. Do not set `FITIFY_SERVER_URL`.
     (To pin one address instead, set `FITIFY_SERVER_URL "http://<laptop address>:8000"`.)
   - **Hosted server only:** uncomment and set
     `FITIFY_SERVER_URL "https://<server address>"` (no `/` at the end) and
     `FITIFY_DEVICE_KEY` to the same value as `FITIFY_DEVICE_KEY` in the
     server's `deploy/.env` (see [`docs/DEPLOYMENT.md`](../docs/DEPLOYMENT.md)).

   `config.h` is gitignored, so the password and the key are never committed.
6. Close and reopen the sketch in Arduino IDE (so it sees `config.h`), then
   **Upload**. Open the **Serial Monitor** (not the Plotter).

**Checkpoint:** within a few seconds you see `Wi-Fi connected. ESP32 address ...`.
On a laptop server, then `Found the Fitify server: sending to http://...`. Every
5 s there is a status line like
`rate 2000 Hz | sent 25 packets | failed 0 | ...`. The `sent` number counts
packets since boot: it grows by about 25 every 5 s to a laptop (2000 samples a
second in packets of 400 is 5 packets a second) and by about 10 every 5 s to the
hosted server (packets of 1000 is 2 a second). `failed` should stay 0. In a
browser on the laptop, `http://127.0.0.1:8000/emg/status` shows
`"connected": true` (with login turned off, as on a laptop).

7. **Live graph (laptop server):** `py -3.11 scripts\emg_live_view.py` (Mac:
   `.venv312/bin/python scripts/emg_live_view.py`). Flex: the green envelope
   (band-passed, rectified, smoothed) rises in one clean hump per flex, and
   the blue band is the filtered signal. The axes only grow, so the graph does
   not rescale while you watch. The title shows how much was rejected
   (clipped, spiked or lost samples). This is "step 4" in the plan. With the hosted server, use the
   Muscle Monitoring screen in the app instead.

### Stage 7: go wireless

1. Unplug the ESP32 from the laptop and plug it into the **power bank**. It
   starts by itself and reconnects to the hotspot (it keeps the settings).
2. The live graph should resume within a few seconds.

Now nothing worn on the body is connected to anything mains-powered. Use this
setup for every demo with people.

### Stage 8: squat demo

1. Electrodes: Patchy on the **outer thigh** (vastus lateralis), about a hand's
   width above the knee, along the thigh. Reference on the bony outer knee.
2. ESP32 + power bank in a pocket or pouch on the waistband. Tape the cables
   with a slack loop: cable movement during squats is the biggest source of
   fake spikes.
3. Reset the ESP32 while standing still (LED blinking = stay relaxed), then
   squat and watch the live graph.

## 7. Troubleshooting

| Symptom | Likely cause and fix |
|---|---|
| No port appears in Tools > Port | Charge-only USB cable (swap it), or missing CP210x / CH340 driver. |
| Upload stuck at `Connecting....` | Hold **BOOT** during upload. Lower **Tools > Upload Speed** to 115200. |
| Serial Monitor shows garbage | Baud rate isn't 115200. |
| "Almost 0 V" | D34 not on row 15, Patchy unpowered (check VIN and GND), or the 10k isn't between row 10 and row 15. |
| Envelope doesn't rise when flexing | Poor skin contact (clean skin, fresh electrodes), Patchy across the muscle instead of along it, reference not on bone, or flexing during the 3 s blink (press EN and stay relaxed). |
| Envelope is high and wobbly even when relaxed | Laptop on its charger or near a power adapter (mains hum), cables swinging, or loose electrodes. Run from the power bank. |
| Envelope flat at a high value, "clipping" in the live graph (the app shades clipped stretches and leaves them out of the numbers) | Electrode came off or the signal is maxing out. Re-stick the electrodes, check the divider (stage 3). |
| `Wi-Fi: connecting ...` forever | Look at the scan list printed at boot and the `last failure` reason. Hotspot not in the scan: it's 5 GHz, off, or the name in `config.h` differs. `ASSOC_TOOMANY`: the hotspot is full, so raise its device limit or disconnect a device. `AUTH_FAIL` / handshake timeout: wrong password in `config.h`. |
| Wi-Fi connected but the Serial Monitor says `Waiting for the laptop` | Laptop server: the laptop is not on the same hotspot, the server is not running, or the firewall blocks UDP 47800. If you set `FITIFY_SERVER_URL` for a laptop, remove it. |
| Wi-Fi connected but `failed` keeps rising, or `/emg/status` says no data | Wrong address in `FITIFY_SERVER_URL`, laptop not on the same hotspot, receiver not running, Windows firewall (network not set to Private), or a `/` at the end of the URL. The status line also prints the last failure reason. |
| Hosted server answers `403` (`unknown device`) | `FITIFY_DEVICE_KEY` in `config.h` differs from the one in the server's `deploy/.env`. |
| Hosted server: TLS error in the failure line | The URL must be `https://` with the exact name Caddy has a certificate for (`FITIFY_DOMAIN`). The firmware trusts the Let's Encrypt roots in `le_roots.h`. |
| `dropped` or `late` keep rising | Weak Wi-Fi: move the hotspot closer. |

## 8. Where the files are

| File | What it is |
|---|---|
| `hardware/fitify_emg/fitify_emg.ino` | The firmware (USB and Wi-Fi modes) |
| `hardware/fitify_emg/config.example.h` | Template for Wi-Fi settings, the server URL and the device key |
| `hardware/fitify_emg/le_roots.h` | Let's Encrypt root certificates, used to check the hosted server's HTTPS certificate |
| `scripts/emg_receiver.py` | Receives the ESP32 stream (`/emg/ingest`, `/emg/status`, `/emg/latest`, timed sessions) and announces itself on UDP 47800 |
| `models/emg_signal.py` | Band-pass, mains notch, artifact rejection, envelope, calibration, reps and fatigue (numpy and scipy) |
| `scripts/test_emg_signal.py` | Checks the above on synthetic signals (`.venv312/bin/python scripts/test_emg_signal.py`) |
| `scripts/emg_live_view.py` | Live graph |
| `hardware/esp32_bioamp_bench_test/` | The first bench-test sketch, kept as-is |

## 9. After this works

The app's **Analyze > Muscle Monitoring** screen runs timed sessions for 8
exercises (hammer curl, pull-up, push-up, shoulder press, lateral raise, squat,
RDL, plank): relax 5 s, squeeze as hard as you can for 5 s (this calibrates the
session), then record. See [`docs/EMG_HARDWARE.md`](../docs/EMG_HARDWARE.md) for
the design and what is not built yet (syncing with the workout video, and a
second sensor on D35 for left/right balance).
