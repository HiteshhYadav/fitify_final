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

// Where the samples go. Pick one:
//
// (a) The hosted server (the phone app's server), over the hotspot's internet.
//     Set the URL and the device key from the server's deploy/.env
//     (FITIFY_DEVICE_KEY). The certificate is checked against le_roots.h.
// #define FITIFY_SERVER_URL "https://your-server.example"
// #define FITIFY_DEVICE_KEY "the-long-random-key-from-deploy-env"
//
// (b) A laptop on the same Wi-Fi running scripts/analysis_server.py or
//     emg_receiver.py: leave FITIFY_SERVER_URL unset. The server announces
//     itself every 2 s and the sensor finds it, even when the laptop's IP
//     changes. (Or set "http://<laptop IP>:8000" to fix one address.)

// Name shown by the server. Change it if you build a second sensor.
#define DEVICE_NAME "fitify-emg-1"
