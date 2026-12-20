"""Aspect-ratio invariance harness for the backend pose engine.

1. Angle sweep: true angle 0..180 (step 5) x limb orientation 0..345 (step 15), projected
   into frames of each ratio, normalized like MediaPipe (x/W, y/H). Reports error of
   PoseUtils.calculate_angle vs truth, and of a pixel-corrected variant.
2. Analyzer invariance: one physical pose per skill, rendered in each ratio; every
   analyzer x skill is run and the score/feedback compared to the square (1:1) frame.
"""
import json, math, sys, random
import numpy as np
sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parents[2] / "backend"))
from app.pose_engine.shared.utils import PoseUtils
from app.pose_engine.shared.aspect import to_frame_units
from app.pose_engine.analyzer_factory import AnalyzerFactory
from app.sports_registry import ACTIVE_CATEGORIES

RATIOS = {"16:9": (1280, 720), "4:3": (640, 480), "3:4": (480, 640), "9:16": (720, 1280), "1:1": (720, 720), "21:9": (2560, 1080)}


def corrected(a, b, c, W, H):
    P = lambda p: (p["x"]*W, p["y"]*H)
    return PoseUtils.calculate_angle(dict(zip("xy", P(a))), dict(zip("xy", P(b))), dict(zip("xy", P(c))))


def sweep():
    out = {}
    for name, (W, H) in RATIOS.items():
        errs, errc = [], []
        for true in range(0, 181, 5):
            for rot in range(0, 360, 15):
                L = 0.25*min(W, H)
                bx, by = W/2, H/2
                a = (bx+L*math.cos(math.radians(rot)), by+L*math.sin(math.radians(rot)))
                c = (bx+L*math.cos(math.radians(rot+true)), by+L*math.sin(math.radians(rot+true)))
                n = lambda p: {"x": p[0]/W, "y": p[1]/H}
                A, B, C = n(a), n((bx, by)), n(c)
                errs.append(abs(PoseUtils.calculate_angle(A, B, C)-true))
                errc.append(abs(corrected(A, B, C, W, H)-true))
        e = np.array(errs); ec = np.array(errc)
        out[name] = {"current_mean": round(e.mean(), 2), "current_max": round(e.max(), 2), "current_pct_gt10": round((e > 10).mean()*100, 1),
                     "fixed_max": round(ec.max(), 4)}
    return out


def base_pose():
    """A standing pose in metric-ish units (x right, y down), centred; 33 landmarks."""
    P = {i: (0.0, 0.0) for i in range(33)}
    P.update({0: (0, -0.75), 11: (-0.2, -0.5), 12: (0.2, -0.5), 13: (-0.35, -0.25), 14: (0.35, -0.25),
              15: (-0.3, -0.55), 16: (0.3, -0.55), 23: (-0.12, 0.05), 24: (0.12, 0.05),
              25: (-0.15, 0.45), 26: (0.15, 0.45), 27: (-0.15, 0.85), 28: (0.15, 0.85),
              29: (-0.17, 0.9), 30: (0.17, 0.9), 31: (-0.1, 0.92), 32: (0.1, 0.92)})
    for i in range(1, 11): P[i] = (P[0][0]+0.02*(i-5), P[0][1]+0.02)
    for i in (17, 19, 21): P[i] = P[15]
    for i in (18, 20, 22): P[i] = P[16]
    return P


SAME_SIZE = False  # --same-size: person is 0.2 x the frame's long side in every ratio


def render(P, W, H, jitter=None):
    # default: person height ~0.8 x the short side (fits every ratio, but its share of the
    # frame differs by ratio, which moves frame-relative distance thresholds)
    s = 0.2*max(W, H) if SAME_SIZE else 0.45*min(W, H)
    out = []
    for i in range(33):
        x, y = P[i]
        if jitter: x += jitter[i][0]; y += jitter[i][1]
        out.append({"x": (W/2+x*s)/W, "y": (H/2+y*s)/H, "z": 0.0, "visibility": 0.99})
    return out


def invariance(trials=25, fixed=False):
    rng = random.Random(0)
    rows, summary = [], {}
    for sport in ACTIVE_CATEGORIES:
        an = AnalyzerFactory.get_analyzer(sport)
        for skill in an.get_supported_skills():
            diffs = {r: [] for r in RATIOS}; flips = {r: 0 for r in RATIOS}
            for t in range(trials):
                jit = [(rng.uniform(-.12, .12), rng.uniform(-.12, .12)) for _ in range(33)]
                ref = None; res = {}
                for r, (W, H) in RATIOS.items():
                    try:
                        lm = render(base_pose(), W, H, jit)
                        o = an.analyze_frame_full(to_frame_units(lm, W, H) if fixed else lm, skill, "intermediate", "right")
                        res[r] = (o.get("technique_accuracy", o.get("score")), tuple(sorted(o.get("feedback", []))))
                    except Exception as e:
                        res[r] = ("ERR:"+type(e).__name__, ())
                ref = res["1:1"]
                for r in RATIOS:
                    if isinstance(res[r][0], (int, float)) and isinstance(ref[0], (int, float)):
                        diffs[r].append(abs(res[r][0]-ref[0]))
                    if res[r][1] != ref[1]: flips[r] += 1
            summary[f"{sport}/{skill}"] = {r: {"mean_score_diff": round(float(np.mean(diffs[r])), 1) if diffs[r] else None,
                                                "feedback_changed_%": round(flips[r]/trials*100)} for r in RATIOS if r != "1:1"}
    return summary


if __name__ == "__main__":
    sw = sweep()
    import sys as _s
    SAME_SIZE = "--same-size" in _s.argv
    inv = invariance(fixed="--fixed" in _s.argv)
    worst = sorted(((max(v[r]["feedback_changed_%"] for r in v), k) for k, v in inv.items()), reverse=True)
    affected = sum(1 for w, _ in worst if w > 0)
    agg = {r: {"skills_with_any_feedback_change": sum(1 for v in inv.values() if v[r]["feedback_changed_%"] > 0),
               "mean_feedback_changed_%": round(float(np.mean([v[r]["feedback_changed_%"] for v in inv.values()])), 1),
               "mean_score_diff": round(float(np.mean([v[r]["mean_score_diff"] or 0 for v in inv.values()])), 1)}
           for r in RATIOS if r != "1:1"}
    json.dump({"sweep": sw, "invariance": inv}, open("reports/ratio_report_fixed.json" if "--fixed" in sys.argv else "reports/ratio_report.json", "w"), indent=1)
    print(json.dumps({"angle_sweep": sw, "skills_tested": len(inv), "skills_affected": affected, "by_ratio_vs_1to1": agg,
                      "worst10": worst[:10]}, indent=1))
