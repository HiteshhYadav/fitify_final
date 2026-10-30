/*
 * Fitify — ESP32 + Muscle BioAmp Patchy v0.2 Bench Test (Noise-Filtered Monitor)
 *
 * Noise suppression improvements:
 * 1. 4x ADC Hardware Oversampling (averages out ESP32 SAR ADC thermal noise)
 * 2. 50 Hz IIR Notch Filter (removes Indian powerline hum)
 * 3. RMS Envelope + Exponential Low-Pass Smoother
 * 4. Soft Noise Gate (suppresses resting baseline ripple to flat 0)
 *
 * Open Tools -> Serial Plotter (Ctrl + Shift + L) at 115200 baud
 */

#define INPUT_PIN 34       // GPIO34 (ADC1, input only)
#define SAMPLE_RATE_HZ 500
#define SAMPLE_INTERVAL_US (1000000 / SAMPLE_RATE_HZ) // 2000 us

// Baseline noise gate threshold (units in RMS).
// Any signal below this while at rest is treated as ambient noise.
// Adjust between 3.0 and 10.0 if needed.
#define NOISE_GATE 5.0

// Circular buffer for RMS Envelope calculation (~200 ms window = 100 samples)
#define ENVELOPE_WINDOW 100
float envelope_buffer[ENVELOPE_WINDOW] = {0};
int buf_index = 0;
float running_sum_sq = 0.0;

// 2nd-order IIR Notch filter for 50 Hz at 500 Hz sampling rate (Q = 10)
const float b0 = 0.96953857;
const float b1 = -1.56863953;
const float b2 = 0.96953857;
const float a1 = -1.56863953;
const float a2 = 0.93907714;

float notch_x1 = 0, notch_x2 = 0;
float notch_y1 = 0, notch_y2 = 0;

// Baseline DC tracking
float dc_offset = 2048.0;
const float dc_alpha = 0.005;

// Output smoothing filter
float smooth_envelope = 0.0;
const float smooth_alpha = 0.10; // smooth and responsive

unsigned long last_sample_time = 0;
int plot_decimator = 0;

void setup() {
  Serial.begin(115200);
  while (!Serial && millis() < 3000) {}

  // 12-bit ADC (0-4095)
  analogReadResolution(12);
#if defined(ADC_ATTEN_DB_12)
  analogSetAttenuation(ADC_ATTEN_DB_12); // ESP32 core 3.x
#elif defined(ADC_11db)
  analogSetAttenuation(ADC_11db);        // ESP32 core 2.x
#endif

  Serial.println("Fitify EMG Noise-Filtered Monitor Ready");
  Serial.println("Labels: Muscle_Activation,Resting_Floor");
}

void loop() {
  unsigned long now = micros();
  if (now - last_sample_time < SAMPLE_INTERVAL_US) {
    return;
  }
  last_sample_time = now;

  // 1. 4x ADC Oversampling: takes 4 fast successive reads and averages them
  // This drastically reduces ESP32 ADC quantization jitter
  int raw_val = (analogRead(INPUT_PIN) + analogRead(INPUT_PIN) + 
                 analogRead(INPUT_PIN) + analogRead(INPUT_PIN)) >> 2;

  // 2. Track DC baseline
  dc_offset = (1.0 - dc_alpha) * dc_offset + dc_alpha * raw_val;
  float ac_signal = (float)raw_val - dc_offset;

  // 3. 50 Hz Notch filter
  float notch_out = b0 * ac_signal + b1 * notch_x1 + b2 * notch_x2 - a1 * notch_y1 - a2 * notch_y2;
  notch_x2 = notch_x1;
  notch_x1 = ac_signal;
  notch_y2 = notch_y1;
  notch_y1 = notch_out;

  // 4. Moving RMS Window
  float old_val = envelope_buffer[buf_index];
  float new_sq = notch_out * notch_out;
  running_sum_sq = running_sum_sq - (old_val * old_val) + new_sq;
  if (running_sum_sq < 0) running_sum_sq = 0;
  envelope_buffer[buf_index] = notch_out;
  buf_index = (buf_index + 1) % ENVELOPE_WINDOW;

  float raw_rms = sqrt(running_sum_sq / ENVELOPE_WINDOW);

  // 5. Exponential smoothing
  smooth_envelope = (1.0 - smooth_alpha) * smooth_envelope + (smooth_alpha * raw_rms);

  // 6. Plot decimation (~40 Hz)
  plot_decimator++;
  if (plot_decimator >= 12) {
    plot_decimator = 0;

    // Apply soft noise gate: subtract resting baseline noise so resting is 0
    float activation = 0.0;
    if (smooth_envelope > NOISE_GATE) {
      activation = (smooth_envelope - NOISE_GATE) * 3.5;
    }

    // Serial Plotter format:
    Serial.print("Muscle_Activation:");
    Serial.print(activation);
    Serial.print(",Resting_Floor:");
    Serial.println(0.0);
  }
}
