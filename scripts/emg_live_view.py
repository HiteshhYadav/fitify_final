"""
Live plot of the EMG stream coming from the ESP32 over Wi-Fi.

Start the receiver first (scripts/emg_receiver.py or scripts/analysis_server.py),
put the ESP32 in Wi-Fi mode, then run on the same laptop:

    python scripts/emg_live_view.py
    python scripts/emg_live_view.py --server http://127.0.0.1:8000 --seconds 5

Top: the band-passed signal (20-450 Hz, 50 Hz notched), drawn as a min/max band
per pixel bucket so no peak is lost. Bottom: the linear envelope (rectified
150 ms moving RMS, 25 Hz), which should rise when you flex and fall back when
you relax. Both are causal (nothing is computed from the future). Samples that
were clipped, spiked or lost are left out of the envelope, and the title says
how many. Axes only ever grow while the window is open (no autoscale jitter);
press r in the plot window to reset them. Needs matplotlib.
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


def nice_ceil(v, floor):
    """Round up to 1, 2 or 5 times a power of ten, so the axis steps in
    round numbers instead of following every wobble."""
    v = max(v, floor)
    mag = 10 ** (len(str(int(v))) - 1)
    for m in (1, 2, 5, 10):
        if m * mag >= v:
            return m * mag
    return 10 * mag


def main(a):
    fig, (ax_sig, ax_env) = plt.subplots(2, 1, sharex=True, figsize=(10, 6))
    ax_sig.set_ylabel("signal (ADC counts)")
    ax_env.set_ylabel("envelope (ADC counts)")
    ax_env.set_xlabel("seconds")
    for ax in (ax_sig, ax_env):
        ax.grid(True, alpha=0.25, linewidth=0.6)
    (env_line,) = ax_env.plot([], [], lw=1.8, color="#1FB271")
    state = {"band": None, "sig_top": 100, "env_top": 100}

    def reset(event):
        if event.key == "r":
            state["sig_top"] = state["env_top"] = 100

    fig.canvas.mpl_connect("key_press_event", reset)

    def update(_):
        d = fetch(a.server, a.seconds)
        if "error" in d:
            fig.suptitle(f"Cannot reach {a.server}: is the receiver running?")
            return env_line,
        if not d.get("samples"):
            fig.suptitle("Waiting for the ESP32 (Wi-Fi mode, same network) ...")
            return env_line,
        lo, hi, env, secs = d["signal_min"], d["signal_max"], d["envelope"], d["seconds"]
        xs_sig = [i * secs / max(len(lo), 1) for i in range(len(lo))]
        step = 1.0 / d["envelope_hz"]
        xs_env = [secs - (len(env) - 1 - i) * step for i in range(len(env))]
        if state["band"] is not None:
            state["band"].remove()
        state["band"] = ax_sig.fill_between(xs_sig, lo, hi, color="#3B82FF", alpha=0.75, lw=0)
        env_line.set_data(xs_env, env)
        # Axes only grow, in round steps: a stable scale to read the signal against.
        state["sig_top"] = max(state["sig_top"], nice_ceil(max(map(abs, lo + hi), default=1) * 1.1, 100))
        state["env_top"] = max(state["env_top"], nice_ceil(max(env, default=1) * 1.15, 100))
        ax_sig.set_ylim(-state["sig_top"], state["sig_top"])
        ax_env.set_ylim(0, state["env_top"])
        ax_env.set_xlim(0, max(secs, 0.1))
        stale = d["seconds_since_last_packet"] > 2
        fig.suptitle(
            f"{d['device']}  |  {d['fs']} Hz  |  missing {d['missing']}  |  "
            f"clipping {d['clipping'] * 100:.1f}%  |  rejected {d['artifact_pct']:.1f}%  |  "
            f"peak envelope {d['envelope_peak']:.0f}"
            + ("  |  NO NEW DATA" if stale else ""))
        return env_line,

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
