"""
Fitify EMG signal processing (pure numpy, like form_metrics.py).

Input: raw 12-bit ADC counts (0-4095) from the ESP32's GPIO34, sampled at `fs`
Hz (hardware/fitify_emg sends 2000 Hz). The Muscle BioAmp Patchy already
band-passes 72-720 Hz in hardware, so here we only:
  1. remove the DC offset (the Patchy idles near VCC/2) and anything under 20 Hz,
  2. notch out mains hum (50 Hz in India, plus its harmonics),
  3. compute a moving-RMS envelope (100 ms window).

Values stay in ADC counts until a session calibrates them: the user relaxes
(resting floor) and then squeezes as hard as they can (maximum voluntary
contraction, MVC). After that every number is "% of your max"
(effort_percent), and analyze_session() builds the session report.
"""
import numpy as np

ADC_MAX = 4095


def clean(raw, fs, mains_hz=50.0, notch_half_width_hz=1.0, highpass_hz=20.0):
    """DC removal + high-pass + mains notch, done in the frequency domain so it
    needs no filter design and has no phase delay. Returns floats, mean 0."""
    x = np.asarray(raw, float)
    if x.size < 2:
        return np.zeros_like(x)
    x = x - x.mean()
    spec = np.fft.rfft(x)
    freqs = np.fft.rfftfreq(x.size, 1.0 / fs)
    kill = freqs < highpass_hz
    for h in np.arange(mains_hz, fs / 2, mains_hz):
        kill |= np.abs(freqs - h) <= notch_half_width_hz
    spec[kill] = 0
    return np.fft.irfft(spec, n=x.size)


def envelope(x, fs, window_ms=100):
    """Moving RMS of an already-cleaned signal, same length as the input."""
    x = np.asarray(x, float)
    if x.size == 0:
        return x
    n = int(min(max(1, round(fs * window_ms / 1000)), x.size))
    mean_sq = np.convolve(np.square(x), np.ones(n) / n, mode="same")
    return np.sqrt(np.maximum(mean_sq, 0.0))


def clipping_fraction(raw, margin=20):
    """Share of samples stuck at the bottom or top of the ADC range. More than
    a few percent means the divider or electrode contact needs checking."""
    raw = np.asarray(raw)
    if raw.size == 0:
        return 0.0
    return float(np.mean((raw <= margin) | (raw >= ADC_MAX - margin)))


def bin_peaks(x, bins):
    """Largest absolute value per bin: a compact way to draw a fast signal."""
    x = np.abs(np.asarray(x, float))
    if x.size == 0:
        return []
    return [float(c.max()) for c in np.array_split(x, min(bins, x.size))]


def bin_means(x, bins):
    x = np.asarray(x, float)
    if x.size == 0:
        return []
    return [float(c.mean()) for c in np.array_split(x, min(bins, x.size))]


# ---------------------------------------------------------------------------
# Sessions: calibration -> % of max -> contractions, fatigue, zones
# ---------------------------------------------------------------------------

SESSION_ENVELOPE_MS = 150     # a little smoother than the live 100 ms view
TIMELINE_HZ = 20              # rate of the effort timeline sent to the app
EFFORT_DEADBAND = 4.0         # % of max treated as "relaxed" (keeps rest flat)
ZONES = (("rest", 0, 10), ("light", 10, 30), ("moderate", 30, 60), ("hard", 60, 1e9))


def calibrate(rest_raw, squeeze_raw, fs):
    """Resting floor (median envelope while relaxed) and maximum (90th
    percentile while squeezing). `ok` is False when the squeeze barely rose
    above rest: then "% of max" would be meaningless, so the session stops."""
    rest_env = envelope(clean(rest_raw, fs), fs, SESSION_ENVELOPE_MS)
    sq_env = envelope(clean(squeeze_raw, fs), fs, SESSION_ENVELOPE_MS)
    rest = float(np.median(rest_env)) if rest_env.size else 0.0
    mx = float(np.percentile(sq_env, 90)) if sq_env.size else 0.0
    ok = bool(mx > max(rest * 2.0, rest + 10.0))
    return dict(rest=round(rest, 2), max=round(mx, 2), ok=ok)


def effort_percent(env, rest, mx):
    """Envelope -> % of the calibrated max. Values inside the resting deadband
    become 0 and the rest is rescaled smoothly, so a relaxed muscle draws a flat
    line instead of wobbling."""
    span = max(mx - rest, 1e-6)
    pct = (np.asarray(env, float) - rest) / span * 100.0
    pct = (pct - EFFORT_DEADBAND) * (100.0 / (100.0 - EFFORT_DEADBAND))
    return np.clip(pct, 0.0, 150.0)


def downsample_mean(x, factor):
    x = np.asarray(x, float)
    n = (x.size // factor) * factor
    if n == 0:
        return np.zeros(0)
    return x[:n].reshape(-1, factor).mean(axis=1)


def effort_series(raw, valid, fs, rest, mx):
    """Raw window -> effort % at TIMELINE_HZ. Missing samples count as zero
    signal (never invented)."""
    raw = np.asarray(raw, float)
    valid = np.asarray(valid, bool)
    if raw.size == 0 or not valid.any():
        return np.zeros(0)
    filled = np.where(valid, raw, raw[valid].mean())
    sig = clean(filled, fs)
    sig[~valid] = 0.0
    eff = effort_percent(envelope(sig, fs, SESSION_ENVELOPE_MS), rest, mx)
    return downsample_mean(eff, max(1, int(fs // TIMELINE_HZ)))


def contractions(effort, rate=TIMELINE_HZ, on=20.0, off=10.0, min_s=0.25):
    """Bursts of effort with hysteresis (start above `on`, end below `off`)."""
    effort = np.asarray(effort, float)
    events, active, start = [], False, 0
    for i, v in enumerate(effort):
        if not active and v >= on:
            active, start = True, i
        elif active and v < off:
            if (i - start) / rate >= min_s:
                events.append((start, i))
            active = False
    if active and (effort.size - start) / rate >= min_s:
        events.append((start, effort.size))
    return [dict(start_s=round(s / rate, 2), end_s=round(e / rate, 2),
                 peak=round(float(effort[s:e].max()), 1),
                 mean=round(float(effort[s:e].mean()), 1)) for s, e in events]


def median_frequency_series(raw, valid, fs, effort, win_s=0.5, step_s=0.25,
                            min_effort=15.0, band=(80.0, 500.0)):
    """Median frequency of the raw signal in short windows while the muscle is
    working. It drifts lower as a muscle tires, the standard EMG fatigue
    marker. The band starts at 80 Hz so 50 Hz mains hum can't skew it (the
    Patchy already filters below 72 Hz). Returns (times_s, mdf_hz)."""
    raw = np.asarray(raw, float)
    valid = np.asarray(valid, bool)
    effort = np.asarray(effort, float)
    win, step = int(win_s * fs), int(step_s * fs)
    if raw.size < win or win < 16:
        return [], []
    freqs = np.fft.rfftfreq(win, 1.0 / fs)
    keep = (freqs >= band[0]) & (freqs <= min(band[1], fs / 2))
    hann = np.hanning(win)
    times, mdfs = [], []
    for s in range(0, raw.size - win + 1, step):
        if not valid[s:s + win].all():
            continue
        mid_s = (s + win / 2) / fs
        k = min(int(mid_s * TIMELINE_HZ), effort.size - 1)
        if k < 0 or effort[k] < min_effort:
            continue
        seg = raw[s:s + win] - raw[s:s + win].mean()
        p = np.abs(np.fft.rfft(seg * hann)) ** 2
        p = p[keep]
        total = p.sum()
        if total <= 0:
            continue
        idx = int(np.searchsorted(np.cumsum(p), total / 2))
        times.append(round(mid_s, 2))
        mdfs.append(round(float(freqs[keep][min(idx, p.size - 1)]), 1))
    return times, mdfs


def fatigue_percent(mdfs, min_windows=6):
    """Drop in median frequency from the first third of the working windows to
    the last third, in %. None when there's too little working signal."""
    m = np.asarray(mdfs, float)
    if m.size < min_windows:
        return None
    third = max(1, m.size // 3)
    first, last = np.median(m[:third]), np.median(m[-third:])
    if first <= 0:
        return None
    return round(float((first - last) / first * 100.0), 1)


def zone_seconds(effort, rate=TIMELINE_HZ):
    effort = np.asarray(effort, float)
    return {name: round(float(((effort >= lo) & (effort < hi)).sum() / rate), 1)
            for name, lo, hi in ZONES}


def analyze_session(raw, valid, fs, rest, mx, kind="rep"):
    """Full session report from the recording window (after calibration).
    `kind` is "rep" (curls, squats ...) or "hold" (plank)."""
    eff = effort_series(raw, valid, fs, rest, mx)
    con = contractions(eff)
    times, mdfs = median_frequency_series(raw, valid, fs, eff)
    working = eff[eff >= 10.0]
    return dict(
        kind=kind,
        timeline_hz=TIMELINE_HZ,
        timeline=[round(float(v), 1) for v in eff],
        peak=round(float(eff.max()), 1) if eff.size else 0.0,
        avg_working=round(float(working.mean()), 1) if working.size else 0.0,
        contractions=con,
        rep_peaks=[c["peak"] for c in con],
        time_under_tension=round(float(sum(c["end_s"] - c["start_s"] for c in con)), 1),
        fatigue_pct=fatigue_percent(mdfs),
        mdf_times=times,
        mdf_hz=mdfs,
        zones=zone_seconds(eff),
        missing=int((~np.asarray(valid, bool)).sum()),
    )
