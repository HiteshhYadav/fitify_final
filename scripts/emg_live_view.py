"""
Live plot of the EMG stream coming from the ESP32 over Wi-Fi.

Start the receiver first (scripts/emg_receiver.py or scripts/analysis_server.py),
put the ESP32 in Wi-Fi mode, then run on the same laptop:

    python scripts/emg_live_view.py
    python scripts/emg_live_view.py --server http://127.0.0.1:8000 --seconds 5

Top: filtered signal (peak per bin). Bottom: the 100 ms RMS envelope, which
should jump when you flex and fall back when you relax. Needs matplotlib.
"""
import argparse
import json
import urllib.request

import matplotlib.pyplot as plt
from matplotlib.animation import FuncAnimation


def fetch(server, seconds):
    try:
        with urllib.request.urlopen(f"{server}/emg/latest?seconds={seconds}", timeout=2) as r:
            return json.load(r)
    except Exception as e:  # server not running yet, or a network hiccup
        return {"error": str(e)}


def main(a):
    fig, (ax_sig, ax_env) = plt.subplots(2, 1, sharex=True, figsize=(10, 6))
    (sig_line,) = ax_sig.plot([], [], lw=0.8, color="#3B82FF")
    (env_line,) = ax_env.plot([], [], lw=1.6, color="#1FB271")
    ax_sig.set_ylabel("signal (ADC counts)")
    ax_env.set_ylabel("envelope (ADC counts)")
    ax_env.set_xlabel("seconds")

    def update(_):
        d = fetch(a.server, a.seconds)
        if "error" in d:
            fig.suptitle(f"Cannot reach {a.server}: is the receiver running?")
            return sig_line, env_line
        if not d.get("samples"):
            fig.suptitle("Waiting for the ESP32 (Wi-Fi mode, same network) ...")
            return sig_line, env_line
        sig, env, secs = d["signal_peak"], d["envelope"], d["seconds"]
        xs = [i * secs / max(len(env), 1) for i in range(len(env))]
        sig_line.set_data(xs, sig)
        env_line.set_data(xs, env)
        for ax, ys in ((ax_sig, sig), (ax_env, env)):
            ax.set_xlim(0, max(secs, 0.1))
            ax.set_ylim(0, max(max(ys, default=1) * 1.15, 10))
        stale = d["seconds_since_last_packet"] > 2
        fig.suptitle(
            f"{d['device']}  |  {d['fs']} Hz  |  missing {d['missing']}  |  "
            f"clipping {d['clipping'] * 100:.1f}%  |  peak envelope {d['envelope_peak']:.0f}"
            + ("  |  NO NEW DATA" if stale else ""))
        return sig_line, env_line

    # Keep a reference so the animation isn't garbage-collected.
    anim = FuncAnimation(fig, update, interval=250, cache_frame_data=False)
    plt.tight_layout()
    plt.show()
    return anim


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--server", default="http://127.0.0.1:8000")
    p.add_argument("--seconds", type=float, default=5)
    main(p.parse_args())
