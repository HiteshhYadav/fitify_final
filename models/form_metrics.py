"""
Fitify ML - Shadow Trainer form metrics (numpy + scipy, no torch).

Given a per-frame landmark sequence (T,33,4) in pixel space, this module:
  - computes the exercise-specific "rep-driving" joint angle over time, fusing
    the left and right side by landmark visibility (an occluded limb never
    drags the signal),
  - cleans and smooths the angle signal (no edge artefacts, spike rejection),
  - counts reps with peak detection (prominence relative to the exercise's real
    range of motion, minimum rep time, half reps at the clip edges handled),
  - grades depth, consistency, lockout, tempo and left/right symmetry into a
    0-100 score with smooth penalty curves (no cliffs),
  - returns clean numbers + short coaching tips that quote what was measured.

All angles are 2D image-plane angles (degrees) so they match what you see on
the skeleton overlay and are interpretable for a report.

Result fields the app/server read (keep these names): exercise, kind, unit,
cue, signal, left, right, fps, target, lohi, reps (start/end/extreme_idx/
extreme/rom), rep_count, rom_pcts, tempos, avg_rom, avg_tempo, rom_consistency,
symmetry, sym_scored, form_score, tips, markers; hold: hold_seconds, mean_line,
stability, deviation; twist: tempo. New extra fields: rep_durations,
sub_scores, tracking_quality, partial_reps.
"""
import numpy as np
from scipy.ndimage import median_filter, uniform_filter1d
from scipy.signal import find_peaks, savgol_filter

# MediaPipe Pose landmark indices
NOSE = 0
L_SH, R_SH = 11, 12
L_EL, R_EL = 13, 14
L_WR, R_WR = 15, 16
L_HIP, R_HIP = 23, 24
L_KNEE, R_KNEE = 25, 26
L_ANK, R_ANK = 27, 28

# name -> (left_idx, right_idx)
JOINTS = {
    "shoulder": (L_SH, R_SH), "elbow": (L_EL, R_EL), "wrist": (L_WR, R_WR),
    "hip": (L_HIP, R_HIP), "knee": (L_KNEE, R_KNEE), "ankle": (L_ANK, R_ANK),
}

# Skeleton connections to draw (clean full-body, no face/hand clutter)
POSE_CONNECTIONS = [
    (L_SH, R_SH), (L_SH, L_EL), (L_EL, L_WR), (R_SH, R_EL), (R_EL, R_WR),
    (L_SH, L_HIP), (R_SH, R_HIP), (L_HIP, R_HIP),
    (L_HIP, L_KNEE), (L_KNEE, L_ANK), (R_HIP, R_KNEE), (R_KNEE, R_ANK),
]

VIS_MIN = 0.4          # a joint below this visibility is treated as unseen
SYM_VIS_MIN = 0.6      # both sides must be this visible to judge symmetry
ROM_TOL = 0.92         # 92% of target range counts as full range (tracking noise)


# ----------------------------------------------------------------------------
# Per-exercise config.
#   joints      : (a, b, c) joint names; angle is measured AT b (the vertex)
#   active      : "low"  -> a rep bottoms out at a LOW angle (squat, curl, ...)
#                 "high" -> a rep peaks at a HIGH angle (lateral raise, press)
#   target      : the angle the active phase should reach for full ROM
#   rest        : the angle of the resting/locked-out phase (for ROM %)
#   unit        : label for the plotted signal
#   cue         : short coaching line about the depth target
#   kind        : "rep" (default) | "hold" (plank) | "twist" (russian twist)
#   tempo_ok    : seconds per full rep that count as controlled (full credit)
#   lock_tol    : degrees of slack before a missed reset/lockout costs points
#   reset_cue   : coaching line for the start/lockout position
#   bilateral   : both limbs normally move together, so symmetry makes sense
#   per_side    : limbs can move alone or in turns (curls, presses, raises):
#                 count each side separately and merge reps that coincide
#   sagittal    : depth lives in the side view (front view hides it)
#   max_q       : range above this fraction of target is "too far" (lateral raise)
# ----------------------------------------------------------------------------
EXERCISES = {
    "squat": dict(joints=("hip", "knee", "ankle"), active="low",
                  target=90, rest=170, unit="knee angle",
                  cue="hit thighs-parallel: knee angle at/under 90°",
                  tempo_ok=2.4, lock_tol=15, bilateral=True, sagittal=True,
                  reset_cue="Stand all the way up between reps"),
    "push-up": dict(joints=("shoulder", "elbow", "wrist"), active="low",
                    target=90, rest=165, unit="elbow angle",
                    cue="lower until elbows bend to ~90° (chest near floor)",
                    tempo_ok=1.6, lock_tol=15, bilateral=True,
                    reset_cue="Lock your arms out at the top of each rep"),
    "hammer curl": dict(joints=("shoulder", "elbow", "wrist"), active="low",
                        target=55, rest=160, unit="elbow angle",
                        cue="full squeeze at top, full stretch at bottom",
                        tempo_ok=2.2, lock_tol=25, per_side=True,
                        reset_cue="Straighten your arm at the bottom of each rep"),
    "pull up": dict(joints=("shoulder", "elbow", "wrist"), active="low",
                    target=65, rest=165, unit="elbow angle",
                    cue="pull chin over the bar (elbows under ~65°)",
                    tempo_ok=2.0, lock_tol=25, bilateral=True,
                    reset_cue="Hang with straight arms between reps"),
    "shoulder press": dict(joints=("hip", "shoulder", "elbow"), active="high",
                           target=160, rest=80, unit="shoulder angle",
                           cue="press to full lock-out overhead",
                           tempo_ok=2.0, lock_tol=25, per_side=True,
                           reset_cue="Lower the weights back to shoulder height"),
    "lateral raise": dict(joints=("hip", "shoulder", "elbow"), active="high",
                          target=85, rest=20, unit="arm-to-torso angle",
                          cue="raise to shoulder height (~90°), no higher",
                          tempo_ok=2.0, lock_tol=30, per_side=True, max_q=1.35,
                          reset_cue="Lower your arms fully between reps"),
    "leg raises": dict(joints=("shoulder", "hip", "knee"), active="low",
                       target=95, rest=170, unit="hip angle",
                       cue="legs to vertical (hip angle ~90°)",
                       tempo_ok=2.0, lock_tol=25, bilateral=True,
                       reset_cue="Lower your legs fully between reps"),
    "hip thrust": dict(joints=("shoulder", "hip", "knee"), active="high",
                       target=170, rest=120, unit="hip angle",
                       cue="drive hips to full lock-out (flat top)",
                       tempo_ok=2.0, lock_tol=25, bilateral=True,
                       reset_cue="Lower your hips fully between reps"),
    "deadlift": dict(joints=("shoulder", "hip", "knee"), active="low",
                     target=95, rest=170, unit="hip-hinge angle",
                     cue="hinge to the bar, stand to full lock-out",
                     tempo_ok=2.4, lock_tol=15, bilateral=True, sagittal=True,
                     reset_cue="Stand all the way up at the top of each rep"),
    "romanian deadlift": dict(joints=("shoulder", "hip", "knee"), active="low",
                              target=110, rest=170, unit="hip-hinge angle",
                              cue="hinge with soft knees, feel the hamstrings",
                              tempo_ok=2.6, lock_tol=15, bilateral=True,
                              sagittal=True,
                              reset_cue="Stand all the way up at the top of each rep"),
    "plank": dict(joints=("shoulder", "hip", "ankle"), kind="hold",
                  target=180, unit="body-line angle",
                  cue="keep a straight line from shoulder to hip to ankle (~180°)"),
    "russian twist": dict(kind="twist", unit="twist offset",
                          cue="rotate fully to each side"),
}


# ----------------------------------------------------------------------------
# Small helpers
# ----------------------------------------------------------------------------
def _angle(a, b, c):
    """2D angle at vertex b (degrees), formed by points a-b-c."""
    ba = a[:2] - b[:2]
    bc = c[:2] - b[:2]
    nba = np.linalg.norm(ba)
    nbc = np.linalg.norm(bc)
    if nba < 1e-6 or nbc < 1e-6:
        return np.nan
    cosv = np.clip(np.dot(ba, bc) / (nba * nbc), -1.0, 1.0)
    return float(np.degrees(np.arccos(cosv)))


def _vis(frame, idx):
    return frame[idx, 3] >= VIS_MIN


def _angles_vec(a, b, c):
    """Vectorised 2D angle at b for (T,2+) point arrays, NaN where degenerate."""
    ba = a[:, :2] - b[:, :2]
    bc = c[:, :2] - b[:, :2]
    nba = np.linalg.norm(ba, axis=1)
    nbc = np.linalg.norm(bc, axis=1)
    ok = (nba > 1e-6) & (nbc > 1e-6)
    cosv = np.sum(ba * bc, axis=1) / np.where(ok, nba * nbc, 1.0)
    ang = np.degrees(np.arccos(np.clip(cosv, -1.0, 1.0)))
    ang[~ok] = np.nan
    return ang


def _odd(n, lo=3):
    n = int(max(lo, n))
    return n if n % 2 else n + 1


def _inv_sq(x, scale):
    """Smooth penalty curve: 1 at x=0, 0.5 at x=scale, no cliffs."""
    return float(1.0 / (1.0 + (max(float(x), 0.0) / scale) ** 2))


def _wmean(v, w):
    v = np.asarray(v, float)
    w = np.asarray(w, float)
    return float(np.sum(v * w) / max(np.sum(w), 1e-9)) if len(v) else 0.0


def joint_series(arr, jnames, side):
    """Angle time-series for one body side. side in {'L','R'}. Frames where any
    of the three joints is not visible are NaN."""
    ang, _ = _side_series(arr, jnames, side)
    return ang


def _side_series(arr, jnames, side):
    """(angle, confidence) per frame for one side. confidence is the weakest
    visibility of the three joints; frames under VIS_MIN are NaN / 0."""
    k = 0 if side == "L" else 1
    ia, ib, ic = (JOINTS[j][k] for j in jnames)
    conf = np.minimum(np.minimum(arr[:, ia, 3], arr[:, ib, 3]), arr[:, ic, 3])
    ang = _angles_vec(arr[:, ia], arr[:, ib], arr[:, ic])
    ang[conf < VIS_MIN] = np.nan
    ang = _hampel(ang)
    conf = np.where(np.isnan(ang), 0.0, conf)
    return ang.astype(np.float64), conf.astype(np.float64)


def _resolve_disputes(la, lc, ra, rc, thr=45.0):
    """When both limbs move together, left and right cannot differ by a huge
    amount. A frame where they do is a tracking error on at least one side:
    trust the side that is clearly more visible, or drop both if neither is.
    Skipped when the two sides disagree on most frames (then the limbs really
    are independent, e.g. alternating curls, and the caller does not use it)."""
    la, ra, lc, rc = la.copy(), ra.copy(), lc.copy(), rc.copy()
    both = ~np.isnan(la) & ~np.isnan(ra)
    if both.sum() < 5:
        return la, lc, ra, rc
    d = float(np.median(la[both] - ra[both]))
    dis = both & (np.abs(la - ra - d) > thr)
    if dis.sum() > 0.3 * both.sum():
        return la, lc, ra, rc
    for i in np.where(dis)[0]:
        if lc[i] - rc[i] >= 0.2:
            ra[i], rc[i] = np.nan, 0.0
        elif rc[i] - lc[i] >= 0.2:
            la[i], lc[i] = np.nan, 0.0
        else:
            la[i] = ra[i] = np.nan
            lc[i] = rc[i] = 0.0
    return la, lc, ra, rc


def _hampel(x, k=3, thr=30.0):
    """Drop tracking glitches: a frame whose angle is more than `thr` degrees
    (and 4 robust deviations) away from the median of its +-k neighbours is
    treated as unseen. Real fast reps move smoothly, so they pass untouched."""
    x = np.asarray(x, float)
    out = x.copy()
    n = len(x)
    for i in range(n):
        if np.isnan(x[i]):
            continue
        w = x[max(0, i - k):i + k + 1]
        w = w[~np.isnan(w)]
        if len(w) < 3:
            continue
        med = np.median(w)
        mad = 1.4826 * np.median(np.abs(w - med))
        if abs(x[i] - med) > max(thr, 4.0 * mad):
            out[i] = np.nan
    return out


def _interp_nan(x):
    x = np.asarray(x, float).copy()
    n = len(x)
    idx = np.arange(n)
    good = ~np.isnan(x)
    if good.sum() < 2:
        return np.zeros(n, np.float32)
    x[~good] = np.interp(idx[~good], idx[good], x[good])
    return x


def _smooth(x, win=7):
    """Edge-safe smoothing: spike rejection (3-point median) then a quadratic
    Savitzky-Golay filter, which keeps the true peaks and valleys of a rep
    instead of flattening them like a moving average. Edges are handled by
    polynomial extrapolation, not zero padding."""
    x = np.asarray(x, float)
    if len(x) < 5:
        return x
    x = median_filter(x, size=3, mode="nearest")
    win = _odd(win, 5)
    if len(x) < win:
        win = _odd(len(x) - 1 if len(x) % 2 == 0 else len(x), 3)
        if win < 5 or win > len(x):
            return x
    y = savgol_filter(x, win, 2, mode="interp")
    # never leave the range of the cleaned data (edge extrapolation overshoot)
    return np.clip(y, np.min(x), np.max(x))


def _fuse_sides(left, lconf, right, rconf):
    """Combine the two sides into one signal, weighting each frame by landmark
    visibility. Side-on filming makes the far limb differ from the near one by a
    constant angle, so the sides are first aligned by their median difference;
    that way the signal does not jump when one side drops out of view.
    Returns (signal with NaN where neither side is seen, per-frame confidence)."""
    both = ~np.isnan(left) & ~np.isnan(right)
    d = float(np.median(left[both] - right[both])) if both.sum() >= 3 else 0.0
    r_al = right + d                                   # right, in the left frame
    # a side that is barely visible gets almost no vote (squared weight)
    wl = np.where(np.isnan(left), 0.0, np.clip((lconf - VIS_MIN) / (1 - VIS_MIN), 0, 1) ** 2 + 1e-3)
    wr = np.where(np.isnan(right), 0.0, np.clip((rconf - VIS_MIN) / (1 - VIS_MIN), 0, 1) ** 2 + 1e-3)
    den = wl + wr
    num = np.nan_to_num(left) * wl + np.nan_to_num(r_al) * wr
    sig = np.full(len(left), np.nan)
    ok = den > 0
    sig[ok] = num[ok] / den[ok] - d / 2.0              # back to the mean frame
    # frame confidence: the better side's visibility (the other only adds)
    conf = np.where(ok, np.maximum(np.where(np.isnan(left), 0.0, lconf),
                                   np.where(np.isnan(right), 0.0, rconf)), 0.0)
    return sig, conf


def _clean(sig, conf, fps):
    """Interpolate gaps, smooth. Returns (clean signal, gap mask)."""
    gap = np.isnan(sig)
    x = _interp_nan(sig)
    win = _odd(round(0.5 * fps), 5)
    return _smooth(x, win), gap


def _signal_bundle(arr, ex, fps):
    """Everything the rep logic needs for one exercise: fused signal plus the
    cleaned left/right signals with their gap masks and confidences."""
    jn = EXERCISES[ex]["joints"]
    la, lc = _side_series(arr, jn, "L")
    ra, rc = _side_series(arr, jn, "R")
    if not EXERCISES[ex].get("per_side"):
        la, lc, ra, rc = _resolve_disputes(la, lc, ra, rc)
    fused, conf = _fuse_sides(la, lc, ra, rc)
    sig, gap = _clean(fused, conf, fps)
    left, lgap = _clean(la, lc, fps)
    right, rgap = _clean(ra, rc, fps)
    return dict(sig=sig, gap=gap, conf=conf, left=left, lgap=lgap, lconf=lc,
                right=right, rgap=rgap, rconf=rc)


def primary_signal(arr, ex, fps=14.0):
    """Return (signal, left, right) for the exercise's rep-driving angle.
    left/right are None when not bilateral/applicable."""
    cfg = EXERCISES[ex]
    if cfg.get("kind") == "twist":
        sig, _ = _twist_signal(arr, fps)
        return sig, None, None
    if cfg.get("kind") == "hold":
        sig, _ = _plank_signal(arr, fps)
        return sig, None, None
    b = _signal_bundle(arr, ex, fps)
    return b["sig"], b["left"], b["right"]


# ----------------------------------------------------------------------------
# Rep counting
# ----------------------------------------------------------------------------
def count_reps(sig, active="low", min_frac=0.30, full_rom=None, fps=14.0,
               conf=None, gap=None):
    """Peak-based rep counter.
    Returns (reps, (lo, hi)); each rep is a dict with start, end, extreme_idx,
    extreme, rom, dur (full rep, s), active_s (time in the working half, s),
    top (angle at the start/end of the rep), conf, edge.

    A rep is a clear excursion toward the active end of the range. Its size must
    clear both an absolute floor (about 10 degrees, or 22% of the exercise's
    real range when `full_rom` is known) and 40% of the typical rep in the clip,
    so jitter and wobble never count while partial reps still do. Reps must be
    at least ~0.6 s apart. A rep cut off by the start or end of the clip is only
    kept if at least half of its approach (or return) was actually seen."""
    s = np.asarray(sig, float)
    n = len(s)
    lo, hi = float(np.nanpercentile(s, 5)), float(np.nanpercentile(s, 95))
    amp = hi - lo
    if n < 5 or amp < 8:             # almost no movement -> no reps
        return [], (lo, hi)

    x = -s if active == "low" else s
    prom_min = max(10.0, 0.22 * full_rom) if full_rom else max(10.0, min_frac * amp)
    dist = max(2, int(round(0.6 * fps)))
    pk, pr = find_peaks(x, prominence=prom_min, distance=dist)
    if len(pk) == 0:
        return [], (lo, hi)
    prom = pr["prominences"]
    ref = float(np.median(np.sort(prom)[::-1][:max(1, (len(prom) + 1) // 2)]))
    keep = prom >= 0.4 * ref
    pk = pk[keep]

    reps = []
    for k, p in enumerate(pk):
        a = pk[k - 1] if k > 0 else 0
        b = pk[k + 1] if k + 1 < len(pk) else n - 1
        lb = a + int(np.argmin(x[a:p + 1]))
        rb = p + int(np.argmin(x[p:b + 1]))
        drop_l, drop_r = x[p] - x[lb], x[p] - x[rb]
        edge = False
        if k == 0 and lb <= 1:
            edge = True
            if drop_l < 0.5 * drop_r:
                continue
        if k == len(pk) - 1 and rb >= n - 2:
            edge = True
            if drop_r < 0.5 * drop_l:
                continue
        if gap is not None and rb > lb and float(np.mean(gap[lb:rb + 1])) > 0.5:
            continue                  # mostly interpolated, not really seen
        # time spent in the working half (crossing 50% of the way in / out)
        lvl_l = x[lb] + 0.5 * drop_l
        lvl_r = x[rb] + 0.5 * drop_r
        i = lb + int(np.argmax(x[lb:p + 1] >= lvl_l))
        j = rb - int(np.argmax(x[p:rb + 1][::-1] >= lvl_r))
        c = float(np.mean(conf[lb:rb + 1])) if conf is not None else 1.0
        top = float(0.5 * (s[lb] + s[rb]))
        reps.append(dict(start=int(lb), end=int(rb), extreme_idx=int(p),
                         extreme=float(s[p]), rom=float(abs(top - s[p])),
                         dur=float((rb - lb) / fps),
                         active_s=float(max(j - i, 1) / fps),
                         top=top, conf=c, edge=edge))
    return reps, (lo, hi)


def _merge_sides(reps_l, reps_r, fps):
    """Merge per-side reps: a left and a right rep that peak together are one
    rep done with both limbs; the rest are single-limb reps."""
    out = []
    used = set()
    for a in reps_l:
        m = None
        for k, b in enumerate(reps_r):
            if k in used:
                continue
            # same moment = peaks within ~20% of a rep apart (alternating curls
            # peak half a rep apart and stay separate)
            tol = max(2, int(0.2 * min(a["end"] - a["start"], b["end"] - b["start"])))
            if abs(a["extreme_idx"] - b["extreme_idx"]) <= tol:
                m = k
                break
        if m is None:
            out.append(dict(a, side="L", lr_diff=None))
        else:
            used.add(m)
            b = reps_r[m]
            out.append(dict(
                start=min(a["start"], b["start"]), end=max(a["end"], b["end"]),
                extreme_idx=int(round(0.5 * (a["extreme_idx"] + b["extreme_idx"]))),
                extreme=0.5 * (a["extreme"] + b["extreme"]),
                rom=0.5 * (a["rom"] + b["rom"]),
                dur=0.5 * (a["dur"] + b["dur"]),
                active_s=0.5 * (a["active_s"] + b["active_s"]),
                top=0.5 * (a["top"] + b["top"]),
                conf=0.5 * (a["conf"] + b["conf"]),
                edge=a["edge"] or b["edge"], side="LR",
                lr_diff=abs(a["extreme"] - b["extreme"])))
    for k, b in enumerate(reps_r):
        if k not in used:
            out.append(dict(b, side="R", lr_diff=None))
    out.sort(key=lambda r: r["extreme_idx"])
    return out


def count_twists(sig, fps=14.0, scale=1.0):
    """Count side-to-side twists (each peak and valley = one twist). The signal
    is in torso lengths; a twist must swing the hands by at least ~0.35 torso
    lengths from the opposite side."""
    s = np.asarray(sig, float)
    if len(s) < 5:
        return [], 0
    amp = np.nanpercentile(s, 95) - np.nanpercentile(s, 5)
    if amp < 0.3:
        return [], 0
    prom = max(0.25 * amp, 0.3)
    dist = max(2, int(round(0.3 * fps)))
    pk, _ = find_peaks(s, prominence=prom, distance=dist)
    vl, _ = find_peaks(-s, prominence=prom, distance=dist)
    marks = sorted(list(pk) + list(vl))
    return marks, len(marks)


# ----------------------------------------------------------------------------
# Plank (hold) and Russian twist signals
# ----------------------------------------------------------------------------
def _plank_signal(arr, fps):
    """Signed body-line angle shoulder-hip-ankle. 180 is a straight line, below
    180 the hips sag, above 180 they pike up (the plain angle cannot tell the
    two apart, so the side of the shoulder-ankle line the hips sit on decides).
    Returns (signal, confidence per frame)."""
    jn = ("shoulder", "hip", "ankle")
    la, lc = _side_series(arr, jn, "L")
    ra, rc = _side_series(arr, jn, "R")
    sgn = []
    for side, ang in ((0, la), (1, ra)):
        sh, hp, an = (arr[:, JOINTS[j][side], :2] for j in jn)
        d = an - sh
        denom = np.where(np.abs(d[:, 0]) < 1e-6, 1e-6, d[:, 0])
        t = (hp[:, 0] - sh[:, 0]) / denom
        y_line = sh[:, 1] + t * d[:, 1]
        # image y grows downward: hip below the line (bigger y) = sag
        sgn.append(np.where(hp[:, 1] >= y_line, 1.0, -1.0))
    ls = 180.0 - sgn[0] * (180.0 - la)
    rs = 180.0 - sgn[1] * (180.0 - ra)
    ls, lc, rs, rc = _resolve_disputes(ls, lc, rs, rc)
    fused, conf = _fuse_sides(ls, lc, rs, rc)
    sig, _ = _clean(fused, conf, fps)
    return sig, conf


def _twist_signal(arr, fps):
    """Horizontal sway of the hands relative to the hips, in torso lengths
    (one constant scale per clip, so rotating the shoulders cannot blow the
    signal up). One peak per side. Returns (signal, scale)."""
    T = len(arr)
    sig = np.full(T, np.nan)
    lv, rv = arr[:, L_WR, 3] >= VIS_MIN, arr[:, R_WR, 3] >= VIS_MIN
    cnt = lv.astype(float) + rv.astype(float)
    tot = np.where(lv, arr[:, L_WR, 0], 0.0) + np.where(rv, arr[:, R_WR, 0], 0.0)
    wrm = np.where(cnt > 0, tot / np.maximum(cnt, 1.0), np.nan)
    hipc = (arr[:, L_HIP, 0] + arr[:, R_HIP, 0]) / 2
    shc = (arr[:, L_SH, 0] + arr[:, R_SH, 0]) / 2
    shy = (arr[:, L_SH, 1] + arr[:, R_SH, 1]) / 2
    hpy = (arr[:, L_HIP, 1] + arr[:, R_HIP, 1]) / 2
    torso = np.hypot(shc - hipc, shy - hpy)
    seen = (arr[:, L_HIP, 3] >= VIS_MIN) | (arr[:, R_HIP, 3] >= VIS_MIN)
    good = torso[seen & (torso > 1e-6)]
    scale = float(np.median(good)) if len(good) else 1.0
    ok = ~np.isnan(wrm) & seen
    sig[ok] = (wrm[ok] - hipc[ok]) / max(scale, 1e-6)
    s = _smooth(_interp_nan(sig), _odd(round(0.4 * fps), 5))
    return s, scale


def _view_ratio(arr):
    """Median shoulder width / torso length: ~0.8-1.1 filmed from the front or
    back, under ~0.45 filmed from the side."""
    sw = np.hypot(arr[:, L_SH, 0] - arr[:, R_SH, 0], arr[:, L_SH, 1] - arr[:, R_SH, 1])
    shc = (arr[:, L_SH, :2] + arr[:, R_SH, :2]) / 2
    hpc = (arr[:, L_HIP, :2] + arr[:, R_HIP, :2]) / 2
    tl = np.linalg.norm(shc - hpc, axis=1)
    seen = (arr[:, [L_SH, R_SH, L_HIP, R_HIP], 3].min(axis=1) >= SYM_VIS_MIN) & (tl > 1e-6)
    if seen.sum() < 3:
        return None
    return float(np.median(sw[seen] / tl[seen]))


# ----------------------------------------------------------------------------
# Scoring
# ----------------------------------------------------------------------------
def _depth_score(q, max_q=None):
    """Per-rep range score from the fraction of the target range reached.
    Smooth: ~92% of the range is full credit, 80% of the range scores about
    0.8, 60% about 0.45, 50% about 0.3, and it reaches 0 only near 35%."""
    qe = min(1.0, q / ROM_TOL)
    s = 1.0 - (max(0.0, 1.0 - qe) / 0.62) ** 1.15
    if max_q and q > max_q:                       # went past the intended range
        s *= 1.0 - min(0.4, (q - max_q) / 0.6 * 0.4)
    return float(np.clip(s, 0.0, 1.0))


def _lockout_short(rep, cfg):
    """Degrees by which the rep's start/finish position missed the full reset,
    beyond the exercise's tolerance."""
    top = rep["top"]
    if cfg["active"] == "low":
        short = cfg["rest"] - top
    else:
        short = top - cfg["rest"]
    return max(0.0, short - cfg.get("lock_tol", 15))


WEIGHTS = dict(depth=55.0, consistency=15.0, lockout=10.0, tempo=10.0,
               symmetry=10.0)


def _analyze_reps(arr, ex, fps, res):
    cfg = EXERCISES[ex]
    b = _signal_bundle(arr, ex, fps)
    sig, left, right = b["sig"], b["left"], b["right"]
    res.update(signal=sig, left=left, right=right)
    target, rest, active = cfg["target"], cfg["rest"], cfg["active"]
    full_rom = abs(rest - target)

    if cfg.get("per_side"):
        reps_l, lohi = [], (0.0, 0.0)
        reps_r = []
        if np.mean(~b["lgap"]) >= 0.4:
            reps_l, _ = count_reps(left, active, full_rom=full_rom, fps=fps,
                                   conf=b["lconf"], gap=b["lgap"])
        if np.mean(~b["rgap"]) >= 0.4:
            reps_r, _ = count_reps(right, active, full_rom=full_rom, fps=fps,
                                   conf=b["rconf"], gap=b["rgap"])
        reps = _merge_sides(reps_l, reps_r, fps)
        lohi = (float(np.nanpercentile(sig, 5)), float(np.nanpercentile(sig, 95)))
    else:
        reps, lohi = count_reps(sig, active, full_rom=full_rom, fps=fps,
                                conf=b["conf"], gap=b["gap"])
        for r in reps:
            r.update(side="LR", lr_diff=None)
    res["lohi"] = lohi

    rom_q, rom_pcts = [], []
    for r in reps:
        q = abs(rest - r["extreme"]) / full_rom if full_rom else 0.0
        rom_q.append(q)
        rom_pcts.append(min(1.2, q))
    res["rom_q"] = rom_q
    n = len(reps)

    # a rep cut off by the clip edge says little about speed; use full reps
    full = [r for r in reps if not r["edge"]] or reps
    durs = [r["dur"] for r in full]
    tempos = [r["active_s"] for r in reps]
    res.update(reps=reps, rep_count=n, rom_pcts=rom_pcts, tempos=tempos,
               rep_durations=[r["dur"] for r in reps],
               markers=[r["extreme_idx"] for r in reps])
    avg_rom = float(np.mean(rom_pcts)) if rom_pcts else 0.0
    res["avg_rom"] = avg_rom
    res["avg_tempo"] = float(np.mean(tempos)) if tempos else 0.0
    res["rom_consistency"] = float(np.std(rom_pcts)) if n > 1 else 0.0
    res["partial_reps"] = int(sum(1 for q in rom_q if q < 0.7))
    res["tracking_quality"] = float(np.mean([r["conf"] for r in reps])) if reps else 0.0

    # -------- symmetry: only when both sides are really seen --------
    sym, sym_scored = None, False
    if reps and (cfg.get("bilateral") or cfg.get("per_side")):
        if cfg.get("per_side"):
            diffs = [r["lr_diff"] for r in reps if r["lr_diff"] is not None]
            if len(diffs) >= max(2, int(0.5 * n)):
                sym, sym_scored = float(np.mean(diffs)), True
        else:
            ext = [r["extreme_idx"] for r in reps]
            lj = [JOINTS[j][0] for j in cfg["joints"]]
            rj = [JOINTS[j][1] for j in cfg["joints"]]
            lvis = float(np.mean([arr[t, j, 3] for t in ext for j in lj]))
            rvis = float(np.mean([arr[t, j, 3] for t in ext for j in rj]))
            vr = _view_ratio(arr)
            # both limbs confidently tracked AND the camera really sees both
            # sides (a side-on view stacks the limbs and tracking invents a
            # difference), AND the two signals actually move together.
            move_ok = False
            if np.std(left) > 1e-6 and np.std(right) > 1e-6:
                move_ok = float(np.corrcoef(left, right)[0, 1]) > 0.5
            if min(lvis, rvis) >= SYM_VIS_MIN and vr is not None and vr >= 0.45 and move_ok:
                w = 1                       # median over +-1 frame, less jitter
                diffs = []
                for t in ext:
                    sl = slice(max(0, t - w), t + w + 1)
                    diffs.append(abs(float(np.median(left[sl])) - float(np.median(right[sl]))))
                sym, sym_scored = float(np.mean(diffs)), True
    res["symmetry"], res["sym_scored"] = sym, sym_scored

    # -------- sub-scores (each 0..1) --------
    rw = np.array([max(0.3, min(1.0, r["conf"])) for r in reps]) if reps else np.array([])
    max_q = cfg.get("max_q")
    sub = {}
    if reps:
        sub["depth"] = _wmean([_depth_score(q, max_q) for q in rom_q], rw)
        sub["lockout"] = _wmean(
            [_inv_sq(_lockout_short(r, cfg), 25.0) for r in reps], rw)
        d_arr = np.array(durs)
        ok = cfg["tempo_ok"]
        sub["tempo"] = float(np.mean(
            [1.0 - (max(0.0, 1.0 - d / ok) / 0.7) ** 1.5 for d in d_arr]).clip(0, 1))
    spread = cv = None
    if n >= 3:
        q_arr = np.array(rom_pcts)
        mad = 1.4826 * float(np.median(np.abs(q_arr - np.median(q_arr))))
        spread = 0.5 * (float(np.std(q_arr)) + mad)
        d_arr = np.array(durs)
        cv = float(np.std(d_arr) / max(np.mean(d_arr), 1e-6)) if len(d_arr) >= 3 else 0.0
        sub["consistency"] = 0.65 * _inv_sq(spread, 0.2) + 0.35 * _inv_sq(cv, 0.3)
    if sym_scored:
        sub["symmetry"] = _inv_sq(max(0.0, sym - 4.0), 16.0)

    wsum = sum(WEIGHTS[k] for k in sub)
    form = sum(WEIGHTS[k] * v for k, v in sub.items()) / wsum if wsum else 0.0
    res["form_score"] = int(round(100 * form))
    res["sub_scores"] = {k: int(round(100 * v)) for k, v in sub.items()}

    # -------- tips quote what was measured --------
    tips = []
    losses = []
    for k, v in sub.items():
        losses.append((WEIGHTS[k] / wsum * (1 - v), k, v))
    losses.sort(reverse=True)
    med_ext = float(np.median([r["extreme"] for r in reps])) if reps else 0.0
    for loss, k, v in losses:
        if v >= 0.85 or len(tips) >= 3:
            continue
        if k == "depth":
            over = max_q and float(np.mean([q > max_q for q in rom_q])) >= 0.3
            if over:
                tips.append(f"You raised past the target (about {med_ext:.0f}°). "
                            f"{cfg['cue'].capitalize()}.")
            else:
                tips.append(f"Add range: your reps reached about {avg_rom*100:.0f}% of "
                            f"full range (around {med_ext:.0f}°, aim for {target}°). "
                            f"{cfg['cue'].capitalize()}.")
        elif k == "consistency":
            if spread is not None and _inv_sq(spread, 0.2) <= _inv_sq(cv or 0, 0.3):
                tips.append(f"Your reps vary in depth by about {spread*100:.0f}% "
                            "from rep to rep: keep every rep to the same range.")
            else:
                tips.append("Your rep speed changes a lot from rep to rep: "
                            "keep a steady rhythm.")
        elif k == "lockout":
            tips.append(f"{cfg['reset_cue']}: you stopped short of the full reset "
                        "on many reps.")
        elif k == "tempo":
            ok = cfg["tempo_ok"]
            fast = int(sum(1 for d in durs if d < 0.85 * ok))
            tips.append(f"{fast} of {len(durs)} reps took under {ok:.1f}s "
                        f"(average {np.mean(durs):.1f}s): slow the lowering phase "
                        "to stay in control.")
        elif k == "symmetry":
            tips.append(f"Left and right are about {sym:.0f}° apart at the end of "
                        "each rep: balance the effort so both sides work equally.")
    if reps and res["partial_reps"] and not any(t.startswith(("Add range", "You raised")) for t in tips):
        tips.append(f"{res['partial_reps']} of {n} reps were partial (under 70% of the range).")
    if not tips and reps:
        tips.append("Clean, full-range reps: keep this exact form.")
    if reps and 0 < n < 3:
        tips.append(f"Only {n} rep{'s' if n > 1 else ''} counted, so consistency was "
                    "not scored: film at least 3 reps for a fuller check.")
    if reps and not sym_scored and (cfg.get("bilateral") or cfg.get("per_side")):
        tips.append("Left/right balance wasn't scored (filmed from the side or one "
                    "side hidden): record face-on if you want a symmetry check.")
    if reps and cfg.get("sagittal"):
        vr = _view_ratio(arr)
        if vr is not None and vr >= 0.8:
            tips.append("Filmed from the front, depth is hard to measure: film from "
                        "the side for an accurate range check.")
    if reps and float(np.median([r["dur"] for r in reps])) * fps < 6:
        tips.append("Reps are very quick for this video's frame rate, so some may "
                    "have been missed: film at a normal pace for an accurate count.")
    if reps and res["tracking_quality"] < 0.55:
        tips.append("Parts of your body were hard to see, so treat this score as "
                    "approximate: use better light and keep your whole body in frame.")
    res["tips"] = tips


def _analyze_hold(arr, ex, fps, res):
    sig, conf = _plank_signal(arr, fps)
    res.update(signal=sig, left=None, right=None)
    T = len(sig)
    seen = conf > 0                                  # really detected, not filled in
    # a plank is a STEADY stretch: rolling 1 s spread small, line in a sane range
    w = _odd(round(1.0 * fps), 5)
    m1 = uniform_filter1d(sig, w, mode="nearest")
    m2 = uniform_filter1d(sig ** 2, w, mode="nearest")
    rstd = np.sqrt(np.maximum(m2 - m1 ** 2, 0.0))
    held = seen & (sig >= 140) & (sig <= 215) & (rstd <= 6.0)
    # bridge tracking blips shorter than ~0.5 s so one bad frame does not end a hold
    gap_ok = max(1, int(round(0.5 * fps)))
    h = held.copy()
    i = 0
    while i < T:
        if not h[i]:
            j = i
            while j < T and not h[j]:
                j += 1
            if i > 0 and j < T and (j - i) <= gap_ok:
                h[i:j] = True
            i = j
        else:
            i += 1
    s0 = e0 = 0
    cur = None
    for i in range(T + 1):
        v = h[i] if i < T else False
        if v and cur is None:
            cur = i
        if not v and cur is not None:
            if i - cur > e0 - s0:
                s0, e0 = cur, i
            cur = None
    steady = (e0 - s0) >= max(3, int(0.8 * fps))
    if steady:
        seg = sig[s0:e0]
        hold_s = (e0 - s0) / fps
    else:                                    # no steady hold found
        seg = sig[seen & (sig >= 120) & (sig <= 215)]
        hold_s = 0.0
    if len(seg):
        mean_line = float(np.median(seg))
        mad = 1.4826 * float(np.median(np.abs(seg - np.median(seg))))
        stability = 0.5 * (float(np.std(seg)) + mad)
    else:
        mean_line, stability = 0.0, 99.0
    dev = abs(180.0 - mean_line)
    tracking = float(np.mean(conf[s0:e0])) if steady and e0 > s0 else 0.0

    s_line = _inv_sq(max(0.0, dev - 4.0), 14.0)       # 4 deg of slack
    s_stab = _inv_sq(max(0.0, stability - 1.5), 4.0)  # 1.5 deg of natural sway
    s_dur = float(1.0 - np.exp(-hold_s / 8.0)) if steady else 0.0
    form = 0.5 * s_line + 0.35 * s_stab + 0.15 * s_dur
    if not steady:
        form *= 0.4                          # no real hold: never a good score
    res.update(reps=[], rep_count=0, hold_seconds=hold_s, mean_line=mean_line,
               stability=stability, deviation=dev, form_score=int(round(100 * form)),
               markers=[], tracking_quality=tracking,
               sub_scores=dict(line=int(round(100 * s_line)),
                               stability=int(round(100 * s_stab)),
                               duration=int(round(100 * s_dur))))
    tips = []
    if not steady:
        tips.append("No steady plank was found: film from the side with your "
                    "whole body in frame and hold still for a few seconds.")
    else:
        if mean_line < 173:
            tips.append(f"Hips are sagging (body line about {mean_line:.0f}°): "
                        "squeeze your glutes and brace your core to lift them "
                        "back into a straight line.")
        elif mean_line > 187:
            tips.append(f"Hips are piking up (body line about {mean_line:.0f}°): "
                        "drop them slightly so shoulders, hips and ankles form "
                        "one line.")
        if stability > 4:
            tips.append(f"Body is wobbling (about ±{stability:.1f}°): slow your "
                        "breathing and keep tension even.")
        if hold_s < 10:
            tips.append(f"Hold was {hold_s:.0f}s: build toward 30s or more.")
        if not tips:
            tips.append("Straight line and steady hold: textbook plank.")
        if tracking and tracking < 0.55:
            tips.append("Parts of your body were hard to see, so treat this score "
                        "as approximate.")
    res["tips"] = tips


def _analyze_twist(arr, ex, fps, res):
    sig, scale = _twist_signal(arr, fps)
    res.update(signal=sig, left=None, right=None)
    marks, n = count_twists(sig, fps)
    dur = len(arr) / fps
    tempo = dur / max(n, 1)
    res.update(reps=[], rep_count=n, markers=marks, tempo=tempo)
    if n < 2:
        res.update(form_score=0, sub_scores={},
                   tips=["Couldn't see a clear twist: film from the front, seated, "
                         "with your hands in view."])
        return
    ext = np.array([sig[m] for m in marks])
    pos, neg = ext[ext > 0], ext[ext < 0]
    # range: how far the hands travel on each side, in torso lengths
    half = float(np.mean(np.abs(ext)))
    s_rng = 1.0 - (max(0.0, 1.0 - min(1.0, half / 0.55)) / 0.7) ** 1.5
    s_rng = float(np.clip(s_rng, 0, 1))
    # balance between the two sides
    if len(pos) and len(neg):
        bal = abs(float(np.mean(pos)) + float(np.mean(neg))) / max(half, 1e-6)
        s_bal = _inv_sq(bal, 0.5)
    else:
        bal, s_bal = 1.0, 0.3
    # rhythm: steady time between twists
    iv = np.diff(np.array(marks)) / fps
    cv = float(np.std(iv) / max(np.mean(iv), 1e-6)) if len(iv) >= 2 else 0.0
    s_rhy = _inv_sq(cv, 0.4)
    s_cnt = float(1.0 - np.exp(-n / 5.0))
    form = 0.4 * s_rng + 0.25 * s_bal + 0.2 * s_rhy + 0.15 * s_cnt
    res.update(form_score=int(round(100 * form)),
               sub_scores=dict(range=int(round(100 * s_rng)),
                               balance=int(round(100 * s_bal)),
                               rhythm=int(round(100 * s_rhy)),
                               volume=int(round(100 * s_cnt))))
    tips = []
    if s_rng < 0.8:
        tips.append("Rotate until your hands pass well over each hip for the "
                    "fullest range.")
    if s_bal < 0.7:
        tips.append("One side turns further than the other: match the rotation "
                    "left and right.")
    if s_rhy < 0.7:
        tips.append("Your pace is uneven: keep a steady rhythm from side to side.")
    if n < 6:
        tips.append(f"Only {n} twists counted: do at least 10 for a full set.")
    if not tips:
        tips.append("Full, even rotation with a steady rhythm: keep it up.")
    res["tips"] = tips


def analyze(arr, ex, fps):
    """Full form analysis for one clip. Returns a dict the dashboard + report
    both consume."""
    cfg = EXERCISES[ex]
    kind = cfg.get("kind", "rep")
    fps = float(fps) if fps and fps > 0 else 14.0
    res = dict(exercise=ex, kind=kind, unit=cfg["unit"], cue=cfg["cue"],
               fps=fps, target=cfg.get("target"))
    if kind == "hold":
        _analyze_hold(arr, ex, fps, res)
    elif kind == "twist":
        _analyze_twist(arr, ex, fps, res)
    else:
        _analyze_reps(arr, ex, fps, res)
    return res
