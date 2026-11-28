"""Synthetic checks for models/form_metrics.py (no pytest, no video needed).

Run:  .venv312/bin/python scripts/test_form_metrics.py
Builds fake landmark clips from a chosen joint-angle curve, then checks rep
counts, score ordering, score stability and the visibility / glitch handling.
"""
import os
import sys

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
from models import form_metrics as fm  # noqa: E402

FPS = 14.0


def curve(n_reps, top, bottom, period=3.0, lead=1.0, tail=1.0, fps=FPS,
          start_at_bottom=False, depths=None):
    """Cosine rep curve: rest at `top`, down to `bottom`, back up."""
    t = []
    t += [top] * int(lead * fps)
    for i in range(n_reps):
        b = bottom if depths is None else depths[i]
        n = int(period * fps)
        ph = np.linspace(0, 2 * np.pi, n, endpoint=False)
        t += list(top + (b - top) * 0.5 * (1 - np.cos(ph)))
    t += [top] * int(tail * fps)
    c = np.array(t, float)
    if start_at_bottom:
        c = c[int(lead * fps + period * fps / 2):]
    return c


def skeleton(ex, left, right=None, vis_l=1.0, vis_r=1.0, front=True):
    """(T,33,4) landmarks where the exercise's joint angle follows the curves."""
    right = left if right is None else right
    T = len(left)
    arr = np.zeros((T, 33, 4), np.float32)
    # default torso so the view-ratio (shoulder width / torso length) is sane
    for side, x in ((0, -0.4), (1, 0.4)):
        arr[:, [fm.L_SH, fm.R_SH][side]] = [x, 0.0, 0, 1]
        arr[:, [fm.L_HIP, fm.R_HIP][side]] = [x, 1.0, 0, 1]
    if not front:
        for side in (0, 1):
            arr[:, [fm.L_SH, fm.R_SH][side], 0] = 0.05 * (side * 2 - 1)
            arr[:, [fm.L_HIP, fm.R_HIP][side], 0] = 0.05 * (side * 2 - 1)
    jn = fm.EXERCISES[ex]["joints"]
    for side, ang, vis, x in ((0, left, vis_l, -0.4), (1, right, vis_r, 0.4)):
        ia, ib, ic = (fm.JOINTS[j][side] for j in jn)
        arr[:, ib, :2] = np.stack([np.full(T, x), np.full(T, 2.0)], 1)
        arr[:, ia, :2] = np.stack([np.full(T, x), np.full(T, 1.0)], 1)
        r = np.radians(ang)
        arr[:, ic, 0] = x + np.sin(r)
        arr[:, ic, 1] = 2.0 - np.cos(r)
        for i in (ia, ib, ic):
            arr[:, i, 3] = vis
    return arr


def noisy(c, sigma, seed):
    rng = np.random.default_rng(seed)
    return c + rng.normal(0, sigma, len(c))


fails = []


def check(name, ok, info=""):
    print(("PASS " if ok else "FAIL ") + name + (f"  [{info}]" if info else ""))
    if not ok:
        fails.append(name)


def run(ex, left, right=None, **kw):
    return fm.analyze(skeleton(ex, left, right, **kw), ex, FPS)


# 1. clean squat set: 5 reps, high score, no phantom reps at the clip edges
c = curve(5, 170, 85)
r = run("squat", noisy(c, 1.5, 1), noisy(c, 1.5, 2))
check("clean squat counts 5 reps", r["rep_count"] == 5, r["rep_count"])
check("clean squat scores high", 85 <= r["form_score"] <= 100, r["form_score"])

# 2. partial reps are counted but graded low
cp = curve(5, 170, 130)
rp = run("squat", noisy(cp, 1.5, 3), noisy(cp, 1.5, 4))
check("partial squats still counted", rp["rep_count"] == 5, rp["rep_count"])
check("partial squats score clearly lower", rp["form_score"] <= r["form_score"] - 20,
      f"{rp['form_score']} vs {r['form_score']}")

# 3. sloppy set (uneven depth) is lower than the clean set
cs = curve(5, 170, 85, depths=[85, 125, 95, 140, 90])
rs = run("squat", noisy(cs, 1.5, 5), noisy(cs, 1.5, 6))
check("uneven depth scores below clean", rs["form_score"] < r["form_score"] - 8,
      f"{rs['form_score']} vs {r['form_score']}")

# 4. determinism and jitter stability
a = run("squat", noisy(c, 1.5, 1), noisy(c, 1.5, 2))["form_score"]
b = run("squat", noisy(c, 1.5, 1), noisy(c, 1.5, 2))["form_score"]
check("same clip, same score", a == b)
scores = [run("squat", noisy(c, 2.0, 100 + i), noisy(c, 2.0, 200 + i))["form_score"]
          for i in range(20)]
check("2 deg jitter moves score by <= 4 points", max(scores) - min(scores) <= 4,
      f"{min(scores)}..{max(scores)}")

# 5. half rep at the clip start is not invented as a full set
ch = curve(4, 170, 85, start_at_bottom=True)
rh = run("squat", noisy(ch, 1.0, 7), noisy(ch, 1.0, 8))
check("clip starting mid-rep counts only complete reps",
      rh["rep_count"] in (3, 4), rh["rep_count"])

# 6. one side hidden: same reps, similar score, symmetry not scored
rv = run("squat", noisy(c, 1.5, 1), noisy(c, 25, 9), vis_r=0.2)
check("occluded side does not break reps", rv["rep_count"] == 5, rv["rep_count"])
check("occluded side does not wreck score", abs(rv["form_score"] - r["form_score"]) <= 6,
      f"{rv['form_score']} vs {r['form_score']}")
check("symmetry not scored when a side is hidden", rv["symmetry"] is None)

# 7. no movement -> no reps (server turns this into no_reps)
rn = run("squat", noisy(np.full(100, 170.0), 1.0, 10))
check("standing still has no reps", rn["rep_count"] == 0, rn["rep_count"])

# 8. glitch frames from the tracker do not add or remove reps
cg = noisy(c, 1.0, 11)
cg[30:32] = 5.0
cg[55] = 175.0
rg = run("squat", cg, noisy(c, 1.0, 12))
check("tracker glitches ignored", rg["rep_count"] == 5, rg["rep_count"])

# 9. rushed reps get a lower tempo score than controlled ones
cf = curve(6, 170, 85, period=1.0)
rf = run("squat", noisy(cf, 1.0, 13), noisy(cf, 1.0, 14))
check("rushed reps get a lower tempo score",
      rf["sub_scores"]["tempo"] < r["sub_scores"]["tempo"] - 20,
      f"{rf['sub_scores']['tempo']} vs {r['sub_scores']['tempo']}")

# 10. lopsided reps are caught only when both sides are visible
cl = curve(5, 170, 85)
rl = run("squat", noisy(cl, 1.0, 15), noisy(curve(5, 170, 125), 1.0, 16))
check("left/right difference is scored and penalised",
      rl["sym_scored"] and rl["symmetry"] > 25 and rl["form_score"] < r["form_score"] - 5,
      f"sym={rl['symmetry']} score={rl['form_score']}")

# 11. alternating hammer curls: both arms counted
ca = curve(5, 160, 50, period=4.0)
shift = int(2.0 * FPS)
cb = np.concatenate([np.full(shift, 160.0), ca])[:len(ca)]
rc = run("hammer curl", noisy(ca, 1.0, 17), noisy(cb, 1.0, 18))
check("alternating curls count both arms", rc["rep_count"] >= 8, rc["rep_count"])

# 12. plank: straight scores high, sag and pike are named correctly
T = int(20 * FPS)
for line, word in ((178.0, None), (155.0, "sagging"), (205.0, "piking")):
    ang = np.full(T, line)
    # build a skeleton whose hip really is below (sag) / above (pike) the line
    arr = np.zeros((T, 33, 4), np.float32)
    for side, x in ((0, 0.0), (1, 0.0)):
        sh, hp, an = (fm.JOINTS[j][side] for j in ("shoulder", "hip", "ankle"))
        arr[:, sh, :2] = [0.0, 0.0]
        arr[:, an, :2] = [3.0, 0.0]
        dev = np.radians(abs(180 - line))
        hy = 1.5 * np.tan(dev / 2)
        arr[:, hp, :2] = [1.5, hy if line < 180 else -hy]
        for i in (sh, hp, an):
            arr[:, i, 3] = 1.0
    rpk = fm.analyze(arr, "plank", FPS)
    ok = (word is None and rpk["form_score"] >= 85) or \
         (word is not None and any(word in t for t in rpk["tips"]) and rpk["form_score"] < 85)
    check(f"plank line {line:.0f} -> {word or 'good'}", ok,
          f"score={rpk['form_score']} line={rpk['mean_line']:.0f} tips={rpk['tips'][:1]}")

print()
print("ALL PASSED" if not fails else f"{len(fails)} FAILED: {fails}")
sys.exit(1 if fails else 0)
