"""Synthetic EMG recordings for testing models/emg_signal.py without a sensor.

make_session() builds raw ADC counts as the Patchy + ESP32 would deliver them:
DC near 2048, a relax phase, a squeeze phase, a ready phase, then a recording
of rhythmic reps whose spectrum slowly shifts down (fatigue), with 50 Hz mains
hum and its 3rd harmonic, ADC quantisation, and optional artifacts (clipping
at the rails, a cable-knock motion burst, a one-sample glitch, a dropped packet).
"""
import numpy as np
from scipy import signal as sps

FS = 2000


def _band_noise(rng, n, lo, hi, fs=FS):
    sos = sps.butter(4, [lo / (fs / 2), hi / (fs / 2)], btype="bandpass", output="sos")
    x = sps.sosfilt(sos, rng.standard_normal(n))
    return x / x.std()


def make_session(duration_s=30, n_reps=8, rep_peak=0.6, rest_sigma=5.0, mvc_sigma=250.0,
                 hum=40.0, fatigue_shift=0.25, artifacts=False, seed=1, fs=FS):
    """Returns dict(raw, valid, fs, rest_slice, squeeze_slice, record_start, truth)."""
    rng = np.random.default_rng(seed)
    relax, squeeze, ready = 5, 5, 3
    total = relax + squeeze + ready + duration_s
    n = int(total * fs)
    t = np.arange(n) / fs

    # Excitation envelope (in units of MVC sigma): 0 at rest, 1 in the squeeze.
    env = np.zeros(n)
    sq = (t >= relax + 0.4) & (t < relax + squeeze)
    env[sq] = 1.0
    rec0 = relax + squeeze + ready
    period = duration_s / n_reps
    truth = []
    for k in range(n_reps):
        a = rec0 + k * period + 0.4
        b = a + min(1.6, period * 0.55)
        m = (t >= a) & (t < b)
        env[m] = rep_peak * np.sin(np.pi * (t[m] - a) / (b - a)) ** 0.8
        truth.append((a - rec0, b - rec0))

    # Spectrum: a high-frequency band and a lower one; fatigue moves weight down.
    hi_n = _band_noise(rng, n, 90, 450, fs)
    lo_n = _band_noise(rng, n, 60, 200, fs)
    w_lo = np.clip((t - rec0) / duration_s, 0, 1) * fatigue_shift
    emg = (1 - w_lo) * hi_n + w_lo * lo_n
    sigma = rest_sigma + env * (mvc_sigma - rest_sigma)
    x = emg * sigma
    x = x + hum * np.sin(2 * np.pi * 50 * t + 0.3) + 0.35 * hum * np.sin(2 * np.pi * 150 * t)
    valid = np.ones(n, bool)
    if artifacts:
        # Hard clipping at the ADC rails for 40 ms, 5 s into the recording.
        i = int((rec0 + 5.0) * fs)
        x[i:i + 80] = 3000
        # Cable knock: 120 ms of huge, low-frequency movement, in a rest gap.
        j = int((rec0 + 12.0) * fs)
        k = np.arange(240)
        x[j:j + 240] += 2500 * np.sin(2 * np.pi * 9 * k / fs) * np.hanning(240) \
            + rng.standard_normal(240) * 600
        # One-sample glitch.
        x[int((rec0 + 20.2) * fs)] += 1800
        # A dropped packet: 150 ms of lost samples.
        d = int((rec0 + 24.0) * fs)
        valid[d:d + 300] = False
    raw = np.clip(np.round(2048 + x), 0, 4095)
    return dict(raw=raw, valid=valid, fs=fs,
                rest_slice=slice(int(0.5 * fs), int(relax * fs)),
                squeeze_slice=slice(int((relax + 1) * fs), int((relax + squeeze) * fs)),
                record=slice(int(rec0 * fs), int((rec0 + duration_s) * fs)),
                truth=truth)
