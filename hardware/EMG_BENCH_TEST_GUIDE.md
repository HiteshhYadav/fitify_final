# Fitify EMG Bench Test Guide (Muscle BioAmp Patchy v0.2 + ESP32)

This guide walks you through connecting the **Muscle BioAmp Patchy v0.2** to your **ESP32 DevKit V1**, uploading the firmware, and viewing your real-time muscle activity on the Arduino IDE Serial Plotter.

---

## 1. Safety Rule (Critical)

> [!WARNING]
> **Laptop on Battery Power Only**: When gel electrodes are stuck to your skin, **unplug your laptop's AC power adapter from the wall**. Run the laptop on its internal battery. This isolates you from electrical mains hazards.

---

## 2. Resistor & Capacitor Verification

Identify your parts without a multimeter:

| Component | Markings / Bands | Function |
|---|---|---|
| **10 kΩ Resistor** | Brown - Black - Orange - Gold (4-band) or Brown - Black - Black - Red - Brown (5-band) | Top resistor of voltage divider |
| **20 kΩ Resistor** | Red - Black - Orange - Gold (4-band) or Red - Black - Black - Red - Brown (5-band) *(Or two 10 kΩ in series)* | Bottom resistor to GND |
| **10 nF Capacitor** | Marked **`103`** | *(Optional)* If unavailable, **omit completely**. Do NOT use 100nF or 10µF. |

---

## 3. Exact Breadboard Wiring

### Visual Schematic:
```
+------------------------------------+
| Muscle BioAmp Patchy v0.2          |
|                                    |
|   [VCC] -------------------------> ESP32 VIN (5V from USB)
|   [GND] -------------------------> ESP32 GND
|   [OUT]                            |
+-----+------------------------------+
      |
      v
   [Breadboard Row X]
      |
    [10 kΩ Resistor]
      |
      v
   [Breadboard Row Y (Node A)]
      |
      +----------------------------> ESP32 GPIO34 (Pin labeled D34 or 34)
      |
      +--- [20 kΩ Resistor] -------> ESP32 GND (Breadboard blue rail)
      |
      +--- [(Optional 10 nF)] -----> ESP32 GND (Omit if not available)
```

### Step-by-Step Pin Connections:

1. **Power**:
   - Patchy **VCC** -> ESP32 **VIN** (or **5V** pin).
   - Patchy **GND** -> ESP32 **GND**.
   - ESP32 **GND** -> Breadboard Blue (-) Ground rail.
2. **Voltage Divider (5V to 3.3V reduction)**:
   - Patchy **OUT** -> Breadboard Row 10 (example row).
   - Place one leg of the **10 kΩ resistor** in Row 10.
   - Place the other leg of the **10 kΩ resistor** in Row 15.
   - Connect a jumper wire from **Row 15** to ESP32 **GPIO34** (labeled `D34` or `34`).
   - Place one leg of the **20 kΩ resistor** in **Row 15**, and the other leg in the **GND rail**.
   - Place the **10 nF capacitor (`103`)** across the same points: one leg in **Row 15**, other leg in the **GND rail**.

---

## 4. Electrode Placement (Bicep Test)

1. Snap 3 **Ag/AgCl gel electrodes** onto the Patchy v0.2:
   - Two electrodes snap directly into the parallel pads on the sensor body (these go along the muscle belly).
   - One reference electrode snaps onto the reference terminal (REF).
2. Clean the skin on your inner arm with an alcohol wipe or soap and water.
3. Apply a tiny dot of electrode gel on each electrode.
4. Stick the two main electrodes **along the center of your bicep muscle belly** (in line with the muscle fibers).
5. Stick the reference electrode on a **bony area** with no muscle activity (such as the bony point of your elbow or outer wrist).

---

## 5. Arduino IDE Setup & Upload

1. Open **Arduino IDE**.
2. If ESP32 is not installed in your Arduino IDE:
   - Go to `File -> Preferences`.
   - In "Additional Boards Manager URLs", add:
     `https://raw.githubusercontent.com/espressif/arduino-esp32/gh-pages/package_esp32_index.json`
   - Go to `Tools -> Board -> Boards Manager`, search for `esp32`, and click **Install** (`esp32 by Espressif Systems`).
3. Open the sketch:
   - [`firmware/esp32_bioamp_bench_test/esp32_bioamp_bench_test.ino`](file:///c:/Users/yadav/Downloads/Fitify_base/Fitify/firmware/esp32_bioamp_bench_test/esp32_bioamp_bench_test.ino)
4. Select your board and port:
   - `Tools -> Board -> esp32 -> DOIT ESP32 DEVKIT V1` (or `ESP32 Dev Module`).
   - `Tools -> Port -> COMx` (select the COM port of your ESP32).
5. Click **Upload** (arrow icon). If the console displays `Connecting........_____.....`, press and hold the **BOOT** button on the ESP32 until the upload starts.

---

## 6. Testing & Observing Muscle Signals

1. In Arduino IDE, open the **Serial Plotter**:
   - `Tools -> Serial Plotter` (or shortcut `Ctrl + Shift + L`).
2. Make sure the baud rate dropdown in the bottom right corner of the plotter is set to **`115200`**.
3. **What you should observe**:
   - **Relaxed arm**: Lines stay relatively flat near the center line with low baseline noise.
   - **Contract/Flex bicep**: You will see an immediate burst of high-frequency oscillations in `Filtered`, accompanied by a smooth, high-amplitude hump in `Envelope`.
   - Relax again: The envelope should smoothly drop back to baseline.
