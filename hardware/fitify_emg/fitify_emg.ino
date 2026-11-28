/*
 * Fitify EMG firmware: ESP32 DevKit V1 + Muscle BioAmp Patchy v0.2
 *
 * Two modes, chosen in config.h (copy config.example.h to config.h):
 *   USB mode (default, no config.h needed): prints a smooth Muscle line and a
 *     Threshold for the Arduino Serial Plotter at 115200 baud (Floor and
 *     Scale_Top just hold the y-axis still). Use this for the bench test.
 *   Wi-Fi mode: streams the raw samples to the Fitify server
 *     (POST /emg/ingest) and prints a status line every 5 s in the Serial
 *     Monitor. The server is either the hosted one (https, FITIFY_SERVER_URL +
 *     FITIFY_DEVICE_KEY in config.h) or a laptop on the same Wi-Fi that the
 *     sensor finds by itself. Watch the signal with scripts/emg_live_view.py.
 *
 * Wiring (full steps in hardware/BUILD_GUIDE.md):
 *   Patchy VCC -> ESP32 VIN       Patchy GND -> ESP32 GND
 *   Patchy OUT -> 10k -> GPIO34 -> 20k -> GND,  10 nF from GPIO34 to GND
 *
 * Sampling: a hardware timer fires SAMPLE_RATE_HZ times a second and wakes a
 * high-priority task that reads GPIO34 (ADC1). analogRead() is not safe inside
 * the timer interrupt itself, hence the task. Serial and Wi-Fi run at lower
 * priority, so they can never slow the sampling down; if they fall behind,
 * samples wait in a queue of about 4 s and are counted as dropped if it overflows.
 *
 * The onboard blue LED (GPIO2) blinks for 3 s after reset while it learns the
 * resting level (keep the muscle relaxed), then lights up while you flex.
 *
 * Needs the "esp32 by Espressif Systems" board package, version 3.x.
 */

#if __has_include("config.h")
#include "config.h"
#endif

#ifndef FITIFY_WIFI
#define FITIFY_WIFI 0
#endif
#ifndef DEVICE_NAME
#define DEVICE_NAME "fitify-emg-1"
#endif

#include <esp_arduino_version.h>
#if ESP_ARDUINO_VERSION_MAJOR < 3
#error "Install the esp32 board package version 3.x (Tools > Board > Boards Manager)."
#endif

#if FITIFY_WIFI
#include <WiFi.h>
#include <WiFiUdp.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include "le_roots.h"
#if !defined(WIFI_SSID) || !defined(WIFI_PASSWORD)
#error "Wi-Fi mode needs WIFI_SSID and WIFI_PASSWORD in config.h"
#endif
#endif

// ---- Pins and timing ----
#define EMG_PIN 34             // ADC1. Never use an ADC2 pin: Wi-Fi blocks ADC2.
#define LED_PIN 2              // onboard blue LED on the DOIT DevKit V1
#define SAMPLE_RATE_HZ 2000    // covers the Patchy's 72-720 Hz band
#define QUEUE_SAMPLES 8192     // about 4 s of headroom for slow hotspot moments
#ifdef FITIFY_SERVER_URL
#define PACKET_SAMPLES 1000    // fixed server, often over the internet: 2 bigger packets a second
#else
#define PACKET_SAMPLES 400     // laptop found on the same Wi-Fi: 5 packets a second
#endif
#define ENVELOPE_SAMPLES 200   // 100 ms moving RMS window
#define PLOT_EVERY 40          // USB mode: 2000 / 40 = 50 plotter lines per second
#define BASELINE_MS 3000       // keep the muscle relaxed this long after reset
#define BASELINE_SKIP_MS 500   // ignore the first 0.5 s while the filters settle
#define STATUS_EVERY_MS 5000   // Wi-Fi mode status line
#define SMOOTH_ALPHA 0.01f     // extra smoothing (~50 ms) for the plotter and LED
#define PLOT_RAW_SIGNAL 0      // 1 = also plot the filtered raw signal (spiky; for debugging)
#define PLOT_SCALE_TOP 1500    // fixed top of the plotter's y-axis; higher values are drawn at the top

struct Sample {
  uint32_t index;   // running sample number since boot; gaps = lost samples
  uint16_t value;   // raw 12-bit ADC reading (0-4095)
};

static QueueHandle_t sampleQueue;
static TaskHandle_t samplerTask;
static hw_timer_t *sampleTimer;
static volatile uint32_t droppedSamples = 0;  // queue was full
static volatile uint32_t lateSamples = 0;     // sampler task woke up too late

// ---- Sampling (timer interrupt -> sampler task -> queue) ----

void ARDUINO_ISR_ATTR onSampleTimer() {
  BaseType_t woke = pdFALSE;
  vTaskNotifyGiveFromISR(samplerTask, &woke);
  portYIELD_FROM_ISR(woke);
}

void samplerLoop(void *) {
  uint32_t index = 0;
  for (;;) {
    uint32_t ticks = ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
    if (ticks > 1) {  // missed timer ticks: skip their indexes so the gap shows
      lateSamples = lateSamples + (ticks - 1);
      index += ticks - 1;
    }
    Sample s = {index++, (uint16_t)analogRead(EMG_PIN)};
    if (xQueueSend(sampleQueue, &s, 0) != pdTRUE) droppedSamples = droppedSamples + 1;
  }
}

// ---- Signal processing for the plotter and the LED ----

// 50 Hz notch (Indian mains), coefficients computed for SAMPLE_RATE_HZ.
struct Notch {
  float b0, b1, b2, a1, a2;
  float x1 = 0, x2 = 0, y1 = 0, y2 = 0;

  void setup(float fs, float f0, float q) {
    float w0 = 2.0f * PI * f0 / fs;
    float alpha = sinf(w0) / (2.0f * q);
    float a0 = 1.0f + alpha;
    b0 = 1.0f / a0;
    b1 = -2.0f * cosf(w0) / a0;
    b2 = b0;
    a1 = b1;
    a2 = (1.0f - alpha) / a0;
  }

  float step(float x) {
    float y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1; x1 = x;
    y2 = y1; y1 = y;
    return y;
  }
};

static Notch notch;
static float dcLevel = -1;        // slow average of the raw reading (Patchy idles near VCC/2)
static float envSquares[ENVELOPE_SAMPLES];
static float envSum = 0;
static int envPos = 0;

float envelopeStep(float x) {
  float sq = x * x;
  envSum += sq - envSquares[envPos];
  envSquares[envPos] = sq;
  if (++envPos >= ENVELOPE_SAMPLES) {
    // Re-add from scratch once per window so float rounding can't build up.
    envPos = 0;
    envSum = 0;
    for (int i = 0; i < ENVELOPE_SAMPLES; i++) envSum += envSquares[i];
  }
  return sqrtf(max(envSum, 0.0f) / ENVELOPE_SAMPLES);
}

// ---- Resting baseline and flex threshold ----

static uint32_t baselineEndMs = 0;
static double baselineEnvSum = 0;
static double baselineEnvSumSq = 0;
static uint32_t baselineEnvCount = 0;
static float restLevel = 0;       // smoothed envelope while relaxed
static float threshold = 0;       // 0 until the baseline is learned
static uint32_t baselineSamples = 0;
static bool ledOn = false;

// Before sampling starts: check that GPIO34 sees the Patchy's resting level.
void checkWiring() {
  uint32_t mv = 0;
  for (int i = 0; i < 64; i++) mv += analogReadMilliVolts(EMG_PIN);
  float volts = mv / 64.0f / 1000.0f;
  Serial.printf("GPIO34 resting voltage: %.2f V (expected about 1.3 to 1.8 V)\n", volts);
  if (volts < 0.15f) {
    Serial.println("  -> Almost 0 V. Patchy OUT is not reaching GPIO34, or the Patchy has no power.");
    Serial.println("     Check VCC->VIN, GND->GND, and the 10k resistor between OUT and GPIO34.");
  } else if (volts > 2.9f) {
    Serial.println("  -> Very high. Normal if no electrodes are on yet (the Patchy maxes out).");
    Serial.println("     With electrodes on, check the 20k resistor from GPIO34 to GND.");
  } else if (volts < 0.8f || volts > 2.5f) {
    Serial.println("  -> Unusual but safe. Re-check the resistor values with a multimeter.");
  } else {
    Serial.println("  -> Wiring looks OK.");
  }
}

// `env` is the smoothed envelope. Learns the resting level, then drives the LED.
void handleEnvelope(float env, uint32_t nowMs) {
  if (threshold == 0) {
    if (nowMs < baselineEndMs) {
      if (nowMs >= baselineEndMs - BASELINE_MS + BASELINE_SKIP_MS) {
        baselineEnvSum += env;
        baselineEnvSumSq += (double)env * env;
        baselineEnvCount++;
      }
      digitalWrite(LED_PIN, (nowMs / 250) % 2);  // slow blink: stay relaxed
      return;
    }
    double n = max(baselineEnvCount, (uint32_t)1);
    double mean = baselineEnvSum / n;
    float spread = sqrt(max(baselineEnvSumSq / n - mean * mean, 0.0));
    restLevel = mean;
    // Flex = clearly above how much the resting signal wobbles (4 standard
    // deviations), with a floor of 5 so a perfectly flat rest still needs a real flex.
    threshold = restLevel + max(4.0f * spread, 5.0f);
#if !FITIFY_WIFI
    // Status text goes out once, before the plotter lines start.
    Serial.printf("Measured sample rate: %.0f Hz (target %d)\n",
                  baselineSamples * 1000.0f / BASELINE_MS, SAMPLE_RATE_HZ);
    Serial.printf("Resting envelope %.1f (wobble %.1f), flex threshold %.1f. Flex now.\n",
                  restLevel, spread, threshold);
#else
    Serial.printf("Resting envelope %.1f (wobble %.1f), flex threshold %.1f\n",
                  restLevel, spread, threshold);
#endif
  }
  // Hysteresis: switch on above the threshold, off only once the signal is
  // clearly back down, so noise right at the threshold can't make it flicker.
  if (!ledOn && env > threshold) ledOn = true;
  else if (ledOn && env < restLevel + 0.6f * (threshold - restLevel)) ledOn = false;
  digitalWrite(LED_PIN, ledOn ? HIGH : LOW);
}

#if !FITIFY_WIFI
// Plotter line. Muscle is the smoothed envelope minus the resting level, so a
// relaxed muscle sits near 0. Floor (0) and Scale_Top (PLOT_SCALE_TOP) are flat
// reference lines that pin the plotter's y-axis, which otherwise auto-scales to
// whatever is on screen. Values are capped at the top so the axis never jumps.
void plotLine(float smoothEnv, float filtered) {
  const float top = PLOT_SCALE_TOP;
  float muscle = min(max(smoothEnv - restLevel, 0.0f), top);
  float thr = min(threshold - restLevel, top);
  Serial.printf("Muscle:%.1f,Threshold:%.1f,Floor:0,Scale_Top:%.0f", muscle, thr, top);
#if PLOT_RAW_SIGNAL
  Serial.printf(",Signal:%.0f", max(-top, min(filtered, top)));
#else
  (void)filtered;
#endif
  Serial.println();
}
#endif

// ---- Wi-Fi streaming ----

#if FITIFY_WIFI
static WiFiClient wifiClient;          // http:// (laptop on the same Wi-Fi)
static WiFiClientSecure secureClient;  // https:// (the hosted server)
static HTTPClient http;
static uint16_t packet[PACKET_SAMPLES];
static int packetLen = 0;
static uint32_t packetFirstIndex = 0;
static char body[PACKET_SAMPLES * 6 + 256];  // up to 5 digits + comma per sample, plus header
static uint32_t packetsSent = 0, packetsFailed = 0, samplesNotSent = 0;
static int lastHttpCode = 0;         // last failed POST: HTTP status, or a negative HTTPClient error
static char lastTlsError[96] = "";   // last HTTPS handshake error, if any
static uint32_t retryAfterMs = 0;
static bool wasConnected = false;
static volatile int lastDisconnectReason = 0;  // why the last join attempt failed

// Where samples go:
//   * FITIFY_SERVER_URL set in config.h: always that server, http:// or https://
//     (for example the hosted AWS server). No discovery.
//   * Not set: the laptop's server broadcasts "FITIFY1 <port>" on this UDP port
//     every 2 s and the sender's address becomes the server, so the laptop's IP
//     can change (phone hotspots do that) without re-flashing.
#define BEACON_PORT 47800
static WiFiUDP beacon;
static bool beaconListening = false;
static char ingestUrl[120] = "";  // empty = no server known yet

void setFixedServer() {
#ifdef FITIFY_SERVER_URL
  snprintf(ingestUrl, sizeof(ingestUrl), "%s/emg/ingest", FITIFY_SERVER_URL);
#endif
  secureClient.setCACert(LE_ROOT_CAS);  // only used for https:// addresses
}

// Never blocks: reads at most one waiting announcement per call.
void checkBeacon() {
#ifdef FITIFY_SERVER_URL
  return;  // fixed server: no discovery
#endif
  if (WiFi.status() != WL_CONNECTED) return;
  if (!beaconListening) {
    beaconListening = beacon.begin(BEACON_PORT);
    return;
  }
  if (beacon.parsePacket() <= 0) return;
  char msg[32];
  int n = beacon.read((uint8_t *)msg, sizeof(msg) - 1);
  msg[n > 0 ? n : 0] = 0;
  unsigned port = 0;
  if (sscanf(msg, "FITIFY1 %u", &port) != 1 || port == 0 || port > 65535) return;
  char url[80];
  snprintf(url, sizeof(url), "http://%s:%u/emg/ingest",
           beacon.remoteIP().toString().c_str(), port);
  if (strcmp(url, ingestUrl) != 0) {
    strncpy(ingestUrl, url, sizeof(ingestUrl) - 1);
    ingestUrl[sizeof(ingestUrl) - 1] = 0;
    retryAfterMs = 0;  // try the new address straight away
    Serial.printf("Found the Fitify server: sending to %s\n", ingestUrl);
  }
}

void onWifiEvent(arduino_event_id_t event, arduino_event_info_t info) {
  if (event == ARDUINO_EVENT_WIFI_STA_DISCONNECTED) {
    lastDisconnectReason = info.wifi_sta_disconnected.reason;
  }
}

// Before joining: list what the ESP32 can actually see, so "can't connect"
// becomes "hotspot not visible" or "visible but rejected".
void scanForHotspot() {
  Serial.println("Scanning Wi-Fi ...");
  int n = WiFi.scanNetworks();
  bool found = false;
  for (int i = 0; i < n; i++) {
    bool match = WiFi.SSID(i) == WIFI_SSID;
    found |= match;
    if (match || i < 8) {
      Serial.printf("  %s \"%s\"  signal %d dBm  channel %d%s\n", match ? "->" : "  ",
                    WiFi.SSID(i).c_str(), (int)WiFi.RSSI(i), (int)WiFi.channel(i),
                    WiFi.encryptionType(i) == WIFI_AUTH_OPEN ? "  (open)" : "");
    }
  }
  if (!found) {
    Serial.printf("  \"%s\" NOT visible to the ESP32. Check the name, 2.4 GHz band, and that\n"
                  "  the hotspot is on. Some phones also hide 802.11ax-only hotspots.\n", WIFI_SSID);
  }
  WiFi.scanDelete();
}

bool postPacket() {
  if (ingestUrl[0] == 0) return false;
  int n = snprintf(body, sizeof(body),
                   "{\"device\":\"%s\",\"fs\":%d,\"first_index\":%lu,"
                   "\"dropped\":%lu,\"late\":%lu,\"samples\":[",
                   DEVICE_NAME, SAMPLE_RATE_HZ, (unsigned long)packetFirstIndex,
                   (unsigned long)droppedSamples, (unsigned long)lateSamples);
  for (int i = 0; i < packetLen && n < (int)sizeof(body) - 8; i++) {
    n += snprintf(body + n, sizeof(body) - n, i ? ",%u" : "%u", packet[i]);
  }
  n += snprintf(body + n, sizeof(body) - n, "]}");

  // Keep one connection open between packets (the server speaks HTTP/1.1
  // keep-alive): reconnecting 5-10 times a second over a phone hotspot was
  // slow enough to overflow the sample queue. Over HTTPS this also keeps the
  // slow TLS handshake to once per connection.
  bool secure = strncmp(ingestUrl, "https://", 8) == 0;
  http.setReuse(true);
  http.setConnectTimeout(secure ? 6000 : 800);
  http.setTimeout(secure ? 4000 : 800);
  bool opened = secure ? http.begin(secureClient, ingestUrl) : http.begin(wifiClient, ingestUrl);
  if (!opened) return false;
  http.addHeader("Content-Type", "application/json");
#ifdef FITIFY_DEVICE_KEY
  http.addHeader("X-Device-Key", FITIFY_DEVICE_KEY);  // the hosted server requires it
#endif
  int code = http.POST((uint8_t *)body, n);
  http.end();
  if (code != 200) {
    lastHttpCode = code;
    if (secure && secureClient.lastError(lastTlsError, sizeof(lastTlsError)) == 0) lastTlsError[0] = 0;
  }
  return code == 200;
}

void flushPacket(uint32_t nowMs) {
  if (packetLen == 0) return;
  bool online = WiFi.status() == WL_CONNECTED && ingestUrl[0] != 0 && nowMs >= retryAfterMs;
  if (online && postPacket()) {
    packetsSent++;
  } else {
    if (online) {
      packetsFailed++;
      retryAfterMs = nowMs + 1000;  // server down: don't block sampling, retry in 1 s
    }
    samplesNotSent += packetLen;
  }
  packetLen = 0;
}

void queueForWifi(const Sample &s, uint32_t nowMs) {
  // A gap in the indexes means samples were lost: close the packet so the
  // server sees exactly where the gap is.
  if (packetLen > 0 && s.index != packetFirstIndex + packetLen) flushPacket(nowMs);
  if (packetLen == 0) packetFirstIndex = s.index;
  packet[packetLen++] = s.value;
  if (packetLen == PACKET_SAMPLES) flushPacket(nowMs);
}

void wifiStatus(uint32_t nowMs, uint32_t samplesSinceLast, uint32_t msSinceLast) {
  bool connected = WiFi.status() == WL_CONNECTED;
  if (connected && !wasConnected) {
#ifdef FITIFY_SERVER_URL
    Serial.printf("Wi-Fi connected. ESP32 address %s, sending to %s\n",
                  WiFi.localIP().toString().c_str(), ingestUrl);
#else
    Serial.printf("Wi-Fi connected. ESP32 address %s. Listening for the laptop on UDP %d.\n",
                  WiFi.localIP().toString().c_str(), BEACON_PORT);
#endif
  }
  wasConnected = connected;
  if (!connected) {
    Serial.printf("Wi-Fi: connecting to \"%s\" ... (2.4 GHz networks only)", WIFI_SSID);
    if (lastDisconnectReason) {
      Serial.printf("  last failure: %d %s", lastDisconnectReason,
                    WiFi.disconnectReasonName((wifi_err_reason_t)lastDisconnectReason));
      if (lastDisconnectReason == WIFI_REASON_ASSOC_TOOMANY) {
        Serial.print("\n  -> The hotspot is full. Raise its device limit or disconnect a device.");
      } else if (lastDisconnectReason == WIFI_REASON_AUTH_FAIL ||
                 lastDisconnectReason == WIFI_REASON_HANDSHAKE_TIMEOUT ||
                 lastDisconnectReason == WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT) {
        Serial.print("\n  -> Probably a wrong password in config.h.");
      }
    }
    Serial.println();
    return;
  }
  if (ingestUrl[0] == 0) {
    Serial.println("Waiting for the laptop: start the Fitify server on a laptop joined to "
                   "this hotspot.");
  }
  if (packetsFailed > 0 && lastHttpCode != 0) {
    Serial.printf("last failure: %d %s%s%s\n", lastHttpCode,
                  lastHttpCode < 0 ? HTTPClient::errorToString(lastHttpCode).c_str() : "",
                  lastTlsError[0] ? " | TLS: " : "", lastTlsError);
  }
  Serial.printf("rate %.0f Hz | sent %lu packets | failed %lu | not sent %lu samples | "
                "dropped %lu | late %lu\n",
                samplesSinceLast * 1000.0f / max(msSinceLast, (uint32_t)1),
                (unsigned long)packetsSent, (unsigned long)packetsFailed,
                (unsigned long)samplesNotSent, (unsigned long)droppedSamples,
                (unsigned long)lateSamples);
}
#endif

// ---- Arduino entry points ----

void setup() {
  Serial.begin(115200);
  delay(500);
  Serial.println();
  Serial.println("Fitify EMG starting");

  pinMode(LED_PIN, OUTPUT);
  analogReadResolution(12);
  analogSetAttenuation(ADC_11db);  // input range 0 to about 3.1 V
  checkWiring();

  notch.setup(SAMPLE_RATE_HZ, 50.0f, 10.0f);

#if FITIFY_WIFI
  WiFi.mode(WIFI_STA);
  WiFi.onEvent(onWifiEvent);
  scanForHotspot();
  WiFi.setSleep(false);  // lower latency while streaming
  setFixedServer();
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  Serial.printf("Wi-Fi mode: device \"%s\". Open the Serial Monitor (not the Plotter).\n",
                DEVICE_NAME);
#else
  Serial.println("USB mode: open Tools > Serial Plotter at 115200 baud.");
#endif
  Serial.println("Keep the muscle relaxed while the blue LED blinks (3 s).");

  sampleQueue = xQueueCreate(QUEUE_SAMPLES, sizeof(Sample));
  xTaskCreatePinnedToCore(samplerLoop, "emg-sampler", 4096, nullptr,
                          configMAX_PRIORITIES - 2, &samplerTask, 1);
  sampleTimer = timerBegin(1000000);  // 1 MHz timer clock
  timerAttachInterrupt(sampleTimer, &onSampleTimer);
  timerAlarm(sampleTimer, 1000000 / SAMPLE_RATE_HZ, true, 0);
  baselineEndMs = millis() + BASELINE_MS;
}

void loop() {
#if !FITIFY_WIFI
  static uint32_t plotCount = 0;
#endif
  static uint32_t statusAtMs = 0, samplesSinceStatus = 0;
  static float smoothEnv = 0;
  Sample s;
  bool got = false;

  while (xQueueReceive(sampleQueue, &s, 0) == pdTRUE) {
    got = true;
    uint32_t nowMs = millis();
    if (dcLevel < 0) dcLevel = s.value;
    dcLevel += 0.001f * (s.value - dcLevel);  // ~0.5 s time constant at 2000 Hz
    float filtered = notch.step(s.value - dcLevel);
    float env = envelopeStep(filtered);
    smoothEnv += SMOOTH_ALPHA * (env - smoothEnv);
    if (threshold == 0) baselineSamples++;
    handleEnvelope(smoothEnv, nowMs);
    samplesSinceStatus++;

#if FITIFY_WIFI
    queueForWifi(s, nowMs);
#else
    if (threshold > 0 && ++plotCount >= PLOT_EVERY) {
      plotCount = 0;
      plotLine(smoothEnv, filtered);
    }
#endif
  }

#if FITIFY_WIFI
  checkBeacon();
#endif
  uint32_t nowMs = millis();
  if (nowMs - statusAtMs >= STATUS_EVERY_MS) {
#if FITIFY_WIFI
    wifiStatus(nowMs, samplesSinceStatus, nowMs - statusAtMs);
#endif
    statusAtMs = nowMs;
    samplesSinceStatus = 0;
  }
  if (!got) delay(1);
}
