// Fitify EMG settings.
//
// To use Wi-Fi mode: copy this file, name the copy "config.h" (same folder),
// and fill in your values. config.h is gitignored so the password never gets
// committed. Without a config.h the sketch runs in USB mode.

// 1 = stream to the Fitify server over Wi-Fi, 0 = USB Serial Plotter only.
#define FITIFY_WIFI 1

// Phone hotspot or router. Must be 2.4 GHz (the ESP32 cannot see 5 GHz).
// iPhone hotspot: turn on "Maximise Compatibility".
#define WIFI_SSID "your-hotspot-name"
#define WIFI_PASSWORD "your-hotspot-password"

// The laptop running scripts/emg_receiver.py or scripts/analysis_server.py,
// on the SAME network. Find its address with `ipconfig` (Windows, "IPv4
// Address" under Wi-Fi) or `ipconfig getifaddr en0` (Mac). No slash at the end.
#define FITIFY_SERVER_URL "http://192.168.1.50:8000"

// Name shown by the server. Change it if you build a second sensor.
#define DEVICE_NAME "fitify-emg-1"
