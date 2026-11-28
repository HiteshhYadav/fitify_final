"""
Fitify EMG signal processing (numpy + scipy.signal).

Input: raw 12-bit ADC counts (0-4095) from the ESP32's GPIO34, sampled at `fs`
Hz (hardware/fitify_emg sends 2000 Hz). The Muscle BioAmp Patchy already
band-passes 72-720 Hz in hardware. The chain here is the standard surface-EMG
one:

  1. Artifact rejection: samples that are missing, stuck at the ADC rails
     (clipping) or isolated motion spikes are masked out and never drawn.
  2. Band-pass 20-450 Hz (4th-order Butterworth) plus a 50 Hz mains notch and
     its harmonics (India mains). Zero-phase (filtfilt) for finished
     recordings, causal for the live view so the newest point is never
     computed from the future.
  3. Full-wave rectification folded into a moving-RMS linear envelope
     (150 ms). Masked samples are left out of the average, not counted as zero.
  4. Calibration: relax (noise floor, median + robust spread) and squeeze (the
     sustained peak, MVC). Effort is "% of your max" with the noise floor
     removed in quadrature (independent noise adds as power, not amplitude).

The envelope is delivered at a fixed low rate (TIMELINE_HZ for sessions,
LIVE_ENV_HZ for the home-screen line) so the app draws a few hundred points,
not the raw 2000 Hz.

Everything honest about missing data: gaps are reported as `artifacts` spans
and only bridged by a straight line for drawing, never invented.
"""
import numpy as np
from functools import lru_cache
from scipy import ndimage, signal as sps

ADC_MAX = 4095

BAND_HZ = (20.0, 450.0)       # surface-EMG band
NOTCH_Q = 35.0                # notch width: about 1.4 Hz at 50 Hz
NOTCH_HARMONICS = 4           # 50, 100, 150, 200 Hz
CLIP_MARGIN = 4               # counts from 0 / 4095 that count as "at the rail"
ARTIFACT_PAD_S = 0.03         # masked area is widened by this much each side
SPIKE_WINDOW_S = 0.25
SPIKE_RATIO = 10.0            # |x| over 10x the local mean |x| (about 8 sigma, applied to the sample difference): not muscle
OVERSHOOT_PCT = 300.0         # effort beyond 3x the squeeze is a motion artifact
MIN_COVERAGE = 0.5            # an envelope point needs half its window to be clean

SESSION_ENVELOPE_MS = 180     # zero-phase Hann window (effective length ~120 ms)
LIVE_ENVELOPE_MS = 150        # causal trailing window
TIMELINE_HZ = 20              # rate of the effort timeline sent to the app
LIVE_ENV_HZ = 25              # rate of the home-screen live envelope
EFFORT_MAX = 150.0
DEADBAND_RANGE = (2.0, 8.0)   # % of max treated as "relaxed" (from the rest noise)
ZONES = (("rest", 0, 10), ("light", 10, 30), ("moderate", 30, 60), ("hard", 60, 1e9))


# ---------------------------------------------------------------------------
# Filtering
# ---------------------------------------------------------------------------

@lru_cache(maxsize=16)
def _sos(fs, mains_hz, lo, hi):
    nyq = fs / 2.0
    hi = min(hi, 0.9 * nyq)
    sections = [sps.butter(4, [lo / nyq, hi / nyq], btype="bandpass", output="sos")]
    if mains_hz:
        for k in range(1, NOTCH_HARMONICS + 1):
            f = mains_hz * k
            if lo < f < hi:
                b, a = sps.iirnotch(f, NOTCH_Q, fs)
                sections.append(sps.tf2sos(b, a))
    return np.vstack(sections)


def bandpass(x, fs, causal=False, mains_hz=50.0, band=BAND_HZ):
    """Band-pass + mains notches. `causal=False` is zero-phase (no delay, for
    finished recordings); `causal=True` uses only past samples (live view)."""
    x = np.asarray(x, float)
    if x.size < 2:
        return np.zeros_like(x)
    sos = _sos(int(fs), float(mains_hz), float(band[0]), float(band[1]))
    if causal or x.size <= 3 * (2 * sos.shape[0] + 1):
        zi = sps.sosfilt_zi(sos) * x[0]    # start from the first value, no step
        return sps.sosfilt(sos, x, zi=zi)[0]
    return sps.sosfiltfilt(sos, x)


# ---------------------------------------------------------------------------
# Artifacts
# ---------------------------------------------------------------------------

def _odd(n):
    n = max(1, int(n))
    return n if n % 2 else n + 1


def _dilate(mask, n):
    if n <= 0 or not mask.any():
        return mask
    return ndimage.maximum_filter1d(mask.astype(np.uint8), size=2 * n + 1) > 0


def rail_mask(raw, margin=CLIP_MARGIN):
    """Samples stuck at the bottom or top of the ADC range."""
    raw = np.asarray(raw)
    return (raw <= margin) | (raw >= ADC_MAX - margin)


def spike_mask(x, fs):
    """Isolated samples far above their neighbourhood. Looks at the sample-to-
    sample difference of the raw (DC-removed) signal, which keeps a one-sample
    glitch at full height (band-limiting would smear it below the threshold).
    A contraction raises the whole window, so it is not flagged; a cable knock
    or a glitch is."""
    x = np.asarray(x, float)
    if x.size < 2:
        return np.zeros(x.size, bool)
    a = np.abs(np.diff(x, prepend=x[0]))
    scale = ndimage.uniform_filter1d(a, _odd(SPIKE_WINDOW_S * fs), mode="nearest")
    return a > SPIKE_RATIO * np.maximum(scale, 1.0)


def clipping_fraction(raw, margin=20):
    """Share of samples stuck at the bottom or top of the ADC range. More than
    a few percent means the divider or electrode contact needs checking."""
    raw = np.asarray(raw)
    if raw.size == 0:
        return 0.0
    return float(np.mean(rail_mask(raw, margin)))


def condition(raw, valid, fs, causal=False):
    """Raw ADC window -> (signal, good). `signal` is band-passed, notched and
    has rejected samples set to 0; `good` is False where a sample was missing,
    clipped or a spike (widened by ARTIFACT_PAD_S). Rejected samples are zeroed
    before filtering, so an artifact never rings into its neighbours."""
    raw = np.asarray(raw, float)
    if valid is None:
        valid = np.ones(raw.size, bool)
    valid = np.asarray(valid, bool)
    if raw.size == 0:
        return np.zeros(0), np.zeros(0, bool)
    pad = int(ARTIFACT_PAD_S * fs)
    bad = _dilate(~valid | rail_mask(raw), pad)
    if bad.all():
        return np.zeros(raw.size), np.zeros(raw.size, bool)
    dc = float(np.median(raw[~bad]))
    x = np.where(bad, 0.0, raw - dc)
    spikes = spike_mask(x, fs) & ~bad
    if spikes.any():
        bad = bad | _dilate(spikes, pad)
        x = np.where(bad, 0.0, raw - dc)
    y = bandpass(x, fs, causal)
    y[bad] = 0.0
    return y, ~bad


# ---------------------------------------------------------------------------
# Envelope
# ---------------------------------------------------------------------------

def linear_envelope(sig, good, fs, window_ms=SESSION_ENVELOPE_MS, causal=False):
    """Rectified, smoothed amplitude (moving RMS, ADC counts) of a conditioned
    signal. Rejected samples are left out of the average (normalised
    convolution), so there is no dip at their edges or at the ends of the
    window. Where less than MIN_COVERAGE of the window is clean the value is
    NaN (a gap). `causal=True` averages the past `window_ms` only; otherwise a
    Hann window centred on the sample (no delay)."""
    sig = np.asarray(sig, float)
    good = np.asarray(good, bool)
    if sig.size == 0:
        return sig
    n = _odd(fs * window_ms / 1000.0)
    n = min(n, _odd(sig.size)) if sig.size >= 3 else 1
    if causal:
        kern = np.ones(n)
    else:
        kern = np.hanning(n + 2)[1:-1]
    kern = kern / kern.sum()
    g = good.astype(float)

    def conv(v):
        if causal:
            return sps.fftconvolve(v, kern)[:v.size]
        return sps.fftconvolve(v, kern, mode="same")

    cover = np.clip(conv(g), 0.0, 1.0)
    power = np.maximum(conv(np.where(good, sig * sig, 0.0)), 0.0)
    with np.errstate(divide="ignore", invalid="ignore"):
        env = np.sqrt(power / cover)
    env[cover < MIN_COVERAGE] = np.nan
    return env


def block_mean(x, factor, align_end=False):
    """Mean of each block of `factor` samples, ignoring NaN. A block with no
    finite value is NaN. `align_end=True` drops the leftover from the front, so
    the newest block is always complete."""
    x = np.asarray(x, float)
    factor = max(1, int(factor))
    n = (x.size // factor) * factor
    if n == 0:
        return np.zeros(0)
    seg = x[x.size - n:] if align_end else x[:n]
    blocks = seg.reshape(-1, factor)
    finite = np.isfinite(blocks)
    cnt = finite.sum(axis=1)
    tot = np.where(finite, blocks, 0.0).sum(axis=1)
    out = np.full(blocks.shape[0], np.nan)
    ok = cnt >= max(1, factor // 2)
    out[ok] = tot[ok] / cnt[ok]
    return out


def fill_gaps(x):
    """Straight-line bridge across NaN gaps (held flat at the ends). For
    drawing only: the gap is reported separately, never counted as signal."""
    x = np.asarray(x, float)
    ok = np.isfinite(x)
    if ok.all():
        return x
    if not ok.any():
        return np.zeros_like(x)
    idx = np.arange(x.size)
    return np.interp(idx, idx[ok], x[ok])


def spans(mask, rate):
    """Runs of True in a boolean mask as [{start_s, end_s}], in seconds."""
    mask = np.asarray(mask, bool)
    if not mask.any():
        return []
    edges = np.diff(np.concatenate(([0], mask.astype(np.int8), [0])))
    starts, ends = np.flatnonzero(edges == 1), np.flatnonzero(edges == -1)
    return [dict(start_s=round(float(s / rate), 2), end_s=round(float(e / rate), 2))
            for s, e in zip(starts, ends)]


def bin_minmax(x, bins):
    """Smallest and largest value per bin: draws a fast signal without losing
    its peaks (min/max decimation). Returns (mins, maxs)."""
    x = np.asarray(x, float)
    if x.size == 0:
        return [], []
    chunks = np.array_split(x, min(bins, x.size))
    return ([round(float(c.min()), 1) for c in chunks],
            [round(float(c.max()), 1) for c in chunks])


def bin_peaks(x, bins):
    """Largest absolute value per bin."""
    x = np.abs(np.asarray(x, float))
    if x.size == 0:
        return []
    return [float(c.max()) for c in np.array_split(x, min(bins, x.size))]


def bin_means(x, bins):
    x = np.asarray(x, float)
    if x.size == 0:
        return []
    return [float(c.mean()) for c in np.array_split(x, min(bins, x.size))]


def live_view(raw, valid, fs, warm_s=1.0, env_hz=LIVE_ENV_HZ, bins=400):
    """What the live line needs, from the newest samples. `warm_s` of the
    window is filter warm-up and is not returned. Causal all the way, so the
    last point is real, not extrapolated. Envelope is in ADC counts at `env_hz`."""
    raw = np.asarray(raw, float)
    valid = np.asarray(valid, bool)
    sig, good = condition(raw, valid, fs, causal=True)
    warm = min(int(warm_s * fs), max(0, raw.size - int(fs // 2)))
    env = linear_envelope(sig, good, fs, LIVE_ENVELOPE_MS, causal=True)
    env_ds = block_mean(env[warm:], max(1, int(fs // env_hz)), align_end=True)
    gap = ~np.isfinite(env_ds)
    sig_v, good_v = sig[warm:], good[warm:]
    lo, hi = bin_minmax(sig_v, bins)
    clean_vals = sig_v[good_v]
    env_f = fill_gaps(env_ds)
    return dict(
        shown=int(sig_v.size),
        envelope=[round(float(v), 1) for v in env_f],
        envelope_hz=int(round(fs / max(1, int(fs // env_hz)))),
        envelope_gap=[bool(g) for g in gap],
        signal_min=lo, signal_max=hi,
        envelope_peak=round(float(env_f.max()), 1) if env_f.size else 0.0,
        rms=round(float(np.sqrt(np.mean(clean_vals ** 2))), 2) if clean_vals.size else 0.0,
        artifact_pct=round(float((~good_v).mean()) * 100.0, 1) if good_v.size else 0.0,
    )


# ---------------------------------------------------------------------------
# Sessions: calibration -> % of max -> contractions, fatigue, zones
# ---------------------------------------------------------------------------

def calibrate(rest_raw, squeeze_raw, fs, rest_valid=None, squeeze_valid=None):
    """Noise floor (median envelope while relaxed, plus its robust spread) and
    the maximum (the best sustained half second of the squeeze, taken with a
    median so one knock cannot inflate it). `ok` is False when the squeeze
    barely rose above rest, or too little clean signal was left: then "% of
    max" would be meaningless, so the session stops."""
    trim = int(0.15 * fs)       # filter and window edges are least reliable
    rest_sig, rest_good = condition(rest_raw, rest_valid, fs)
    rest_env = linear_envelope(rest_sig, rest_good, fs)[trim:len(rest_sig) - trim]
    r = rest_env[np.isfinite(rest_env)]
    rest = float(np.median(r)) if r.size else 0.0
    noise = float(1.4826 * np.median(np.abs(r - rest))) if r.size else 0.0

    sq_sig, sq_good = condition(squeeze_raw, squeeze_valid, fs)
    sq_env = linear_envelope(sq_sig, sq_good, fs)[trim:len(sq_sig) - trim]
    step = max(1, int(fs // TIMELINE_HZ))
    sq_ds = block_mean(sq_env, step)
    usable_s = float(np.isfinite(sq_ds).sum() / TIMELINE_HZ)
    if usable_s >= 1.0:
        sustained = ndimage.median_filter(fill_gaps(sq_ds), size=_odd(0.5 * TIMELINE_HZ),
                                          mode="nearest")
        mx = float(sustained.max())
    else:
        mx = 0.0
    ok = bool(usable_s >= 1.0 and mx > max(rest * 2.0, rest + 10.0))

    span = float(np.sqrt(max(mx * mx - rest * rest, 1e-6)))
    edge = rest + 3.0 * noise
    db_pct = float(np.sqrt(max(edge * edge - rest * rest, 0.0)) / span * 100.0)
    deadband = float(np.clip(db_pct, *DEADBAND_RANGE))
    return dict(rest=round(rest, 2), max=round(mx, 2), noise=round(noise, 2),
                deadband=round(deadband, 1), ok=ok)


def effort_percent(env, rest, mx, deadband=DEADBAND_RANGE[0]):
    """Envelope (counts) -> % of the calibrated max. The noise floor is removed
    in quadrature (sqrt(env^2 - rest^2)), then values inside the resting
    deadband become 0 and the rest is rescaled smoothly, so a relaxed muscle
    draws a flat line instead of wobbling. NaN stays NaN."""
    env = np.asarray(env, float)
    span = float(np.sqrt(max(mx * mx - rest * rest, 1e-6)))
    with np.errstate(invalid="ignore"):
        pct = np.sqrt(np.maximum(env * env - rest * rest, 0.0)) / span * 100.0
        pct = (pct - deadband) * (100.0 / (100.0 - deadband))
        return np.clip(pct, 0.0, EFFORT_MAX * 2)    # headroom: overshoot is judged later


def analyze_window(raw, valid, fs, rest, mx, deadband=DEADBAND_RANGE[0], causal=False):
    """Raw window -> conditioned signal and the effort timeline at TIMELINE_HZ.
    Returns dict(sig, good, effort, gap). `gap` marks timeline points that were
    rejected (clipping, spikes, dropped packets, or an absurd overshoot); their
    effort is a straight-line bridge for drawing only."""
    sig, good = condition(raw, valid, fs, causal)
    env = linear_envelope(sig, good, fs, LIVE_ENVELOPE_MS if causal else SESSION_ENVELOPE_MS,
                          causal)
    eff = block_mean(effort_percent(env, rest, mx, deadband), max(1, int(fs // TIMELINE_HZ)))
    over = eff > OVERSHOOT_PCT
    if over.any():
        eff[_dilate(over, 1)] = np.nan
    gap = ~np.isfinite(eff)
    eff = np.minimum(fill_gaps(eff), EFFORT_MAX)
    return dict(sig=sig, good=good, effort=eff, gap=gap)


def effort_series(raw, valid, fs, rest, mx, deadband=DEADBAND_RANGE[0], causal=False):
    """(effort %, gap mask) at TIMELINE_HZ for a raw window."""
    raw = np.asarray(raw, float)
    if raw.size == 0:
        return np.zeros(0), np.zeros(0, bool)
    r = analyze_window(raw, valid, fs, rest, mx, deadband, causal)
    return r["effort"], r["gap"]


# Detection settings: (on %, off %, shortest burst s, merge gaps shorter than s)
REP_RULES = (18.0, 9.0, 0.3, 0.35)
HOLD_RULES = (10.0, 5.0, 1.0, 1.5)


def contractions(effort, rate=TIMELINE_HZ, kind="rep"):
    """Bursts of effort. Hysteresis (start above `on`, end below `off`) stops a
    wobble around one threshold from counting twice; dips shorter than
    `merge` seconds stay inside one burst (a rep is not two reps); bursts
    shorter than `min` seconds are dropped; with enough reps, anything under a
    quarter of the median rep peak is treated as a twitch, not a rep."""
    on, off, min_s, merge_s = HOLD_RULES if kind == "hold" else REP_RULES
    effort = np.asarray(effort, float)
    events, active, start = [], False, 0
    for i, v in enumerate(effort):
        if not active and v >= on:
            active, start = True, i
        elif active and v < off:
            events.append([start, i])
            active = False
    if active:
        events.append([start, effort.size])
    merged = []
    for s, e in events:
        if merged and (s - merged[-1][1]) / rate < merge_s:
            merged[-1][1] = e
        else:
            merged.append([s, e])
    merged = [(s, e) for s, e in merged if (e - s) / rate >= min_s]
    if len(merged) >= 4 and kind != "hold":
        peaks = np.array([effort[s:e].max() for s, e in merged])
        keep = peaks >= 0.25 * np.median(peaks)
        merged = [m for m, k in zip(merged, keep) if k]
    return [dict(start_s=round(s / rate, 2), end_s=round(e / rate, 2),
                 peak=round(float(effort[s:e].max()), 1),
                 mean=round(float(effort[s:e].mean()), 1)) for s, e in merged]


def median_frequency_series(sig, good, fs, effort, win_s=0.5, step_s=0.25,
                            min_effort=20.0, band=(75.0, 450.0)):
    """Median frequency of the conditioned signal in 0.5 s windows while the
    muscle is working steadily. It drifts lower as a muscle tires, the standard
    EMG fatigue marker. Each window is a Welch average of three overlapping
    0.25 s pieces (4 Hz resolution), which is what makes a half-second window
    usable at all. The band starts at 75 Hz (the Patchy's own high-pass is
    72 Hz) and stops at 450 Hz (our low-pass); mains notches sit outside the
    way. Windows containing any rejected sample, or where effort is low, are
    skipped. Returns (times_s, mdf_hz, effort_at_window)."""
    sig = np.asarray(sig, float)
    good = np.asarray(good, bool)
    effort = np.asarray(effort, float)
    win, step = int(win_s * fs), int(step_s * fs)
    if sig.size < win or win < 64 or effort.size == 0:
        return [], [], []
    seg_len = win // 2
    times, mdfs, effs = [], [], []
    for s in range(0, sig.size - win + 1, step):
        if not good[s:s + win].all():
            continue
        a, b = int(s * TIMELINE_HZ / fs), int(np.ceil((s + win) * TIMELINE_HZ / fs))
        e = float(effort[a:max(b, a + 1)].mean())
        if e < min_effort:
            continue
        f, p = sps.welch(sig[s:s + win], fs, window="hann", nperseg=seg_len,
                         noverlap=seg_len // 2, detrend="constant")
        keep = (f >= band[0]) & (f <= min(band[1], fs / 2))
        pk, fk = p[keep], f[keep]
        total = pk.sum()
        if total <= 0:
            continue
        mdf = float(np.interp(total / 2, np.cumsum(pk), fk))
        times.append(round((s + win / 2) / fs, 2))
        mdfs.append(round(mdf, 1))
        effs.append(e)
    return times, mdfs, effs


def fatigue_percent(times, mdfs, effs=None, min_windows=8, min_span_s=5.0, z=2.0):
    """Drop in median frequency over the set, in %: the robust (Theil-Sen)
    trend line through the working windows, read at the first and last window.
    Windows well below the typical working effort are ignored first, because
    median frequency also rises with force and would blur the trend.

    A half-second window gives a noisy median frequency (about 5 % scatter), so
    the drop must also clear its own standard error (`z` = 2, about 97 %
    one-sided); smaller drops are reported as 0.0 (no detectable change) instead of
    a number that is mostly noise. None when there is too little steady working
    signal to say anything at all (never a guess). Never negative."""
    t = np.asarray(times, float)
    m = np.asarray(mdfs, float)
    if effs is not None and len(effs) == t.size and t.size:
        e = np.asarray(effs, float)
        keep = e >= 0.6 * np.percentile(e, 75)
        t, m = t[keep], m[keep]
    if t.size < min_windows or t[-1] - t[0] < min_span_s:
        return None
    i, j = np.triu_indices(t.size, k=1)
    dt = t[j] - t[i]
    ok = dt > 0
    slope = float(np.median((m[j] - m[i])[ok] / dt[ok]))
    intercept = float(np.median(m - slope * t))
    start = intercept + slope * t[0]
    if start <= 0:
        return None
    span = t[-1] - t[0]
    resid = m - (intercept + slope * t)
    sigma = 1.4826 * float(np.median(np.abs(resid - np.median(resid))))
    # Standard error of (end - start) of a straight-line fit through n points
    # spread over `span`: sigma * sqrt(12 / n).
    # Windows overlap by half, so only about n / 2 of them are independent.
    se = sigma * np.sqrt(12.0 / (t.size / 2.0)) / start * 100.0
    drop = -slope * span / start * 100.0
    if drop < z * se:
        return 0.0
    return round(float(min(drop, 100.0)), 1)


def zone_seconds(effort, rate=TIMELINE_HZ, gap=None):
    effort = np.asarray(effort, float)
    use = np.ones(effort.size, bool) if gap is None else ~np.asarray(gap, bool)
    return {name: round(float((use & (effort >= lo) & (effort < hi)).sum() / rate), 1)
            for name, lo, hi in ZONES}


def analyze_session(raw, valid, fs, rest, mx, kind="rep", deadband=DEADBAND_RANGE[0],
                    lead_s=0.0):
    """Full session report from the recording window (after calibration),
    processed zero-phase. `kind` is "rep" (curls, squats ...) or "hold" (plank).
    The first `lead_s` seconds of `raw` are run-in context for the filters (the
    "get ready" phase before recording) and are cut from the report."""
    w = analyze_window(raw, valid, fs, rest, mx, deadband, causal=False)
    lead = int(lead_s * fs)
    lead_blocks = int(round(lead_s * TIMELINE_HZ))
    w["sig"], w["good"] = w["sig"][lead:], w["good"][lead:]
    eff, gap = w["effort"][lead_blocks:], w["gap"][lead_blocks:]
    valid = np.asarray(valid, bool)[lead:]
    con = contractions(eff, kind=kind)
    times, mdfs, effs = median_frequency_series(w["sig"], w["good"], fs, eff)
    working = eff[(eff >= 10.0) & ~gap]
    return dict(
        kind=kind,
        timeline_hz=TIMELINE_HZ,
        timeline=[round(float(v), 1) for v in eff],
        artifacts=spans(gap, TIMELINE_HZ),
        artifact_s=round(float(gap.sum() / TIMELINE_HZ), 1),
        peak=round(float(eff[~gap].max()), 1) if (~gap).any() else 0.0,
        avg_working=round(float(working.mean()), 1) if working.size else 0.0,
        contractions=con,
        rep_peaks=[c["peak"] for c in con],
        time_under_tension=round(float(sum(c["end_s"] - c["start_s"] for c in con)), 1),
        fatigue_pct=fatigue_percent(times, mdfs, effs),
        mdf_times=times,
        mdf_hz=mdfs,
        zones=zone_seconds(eff, gap=gap),
        missing=int((~np.asarray(valid, bool)).sum()),
    )
