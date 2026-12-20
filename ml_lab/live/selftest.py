"""Headless check of the live pipeline: every clip x pose model x webcam ratio.

Run from fkcci/ml_lab:  .venv/bin/python live/selftest.py [pose models...]
Reports FPS, per-stage latency, pose coverage, exercise prediction, and the spread of each joint
angle across ratios on identical frames (should be ~0 once angles are aspect-correct; crops that
cut off limbs are excluded by the visibility gate).
"""
import json, sys, time
from pathlib import Path
import cv2, numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from engine import RATIOS, Engine  # noqa: E402

ML = Path(__file__).resolve().parents[1]
CLIPS = {"squat": ("gym", None), "pushup": ("gym", None), "tennis_forehand": ("badminton", None)}
poses = sys.argv[1:] or ["MediaPipe Lite"]
report = {}
for pose in poses:
    for clip, (sport, skill) in CLIPS.items():
        cap = cv2.VideoCapture(str(ML / "test_media" / f"{clip}.mp4")); frames = []
        while True:
            ok, f = cap.read()
            if not ok: break
            frames.append(f)
        per_ratio = {}; angle_tracks = {}
        for rn in RATIOS:
            eng = Engine(sport=sport, skill=skill, pose=pose, ratio=rn)
            t0 = time.perf_counter(); stages = {}; covered = 0; angs = []; ex = []; px_track = []; r = None
            for f in frames:
                r = eng.process(f)
                covered += r.pose_px is not None
                px_track.append(r.pose_px)
                for k, v in r.timings_ms.items(): stages.setdefault(k, []).append(v)
                angs.append((r.angles, r.frame.shape[:2])); ex = r.exercise or ex
            dt = time.perf_counter() - t0
            per_ratio[rn] = {"fps": round(len(frames) / dt, 1), "pose_coverage_%": round(covered / len(frames) * 100, 1),
                             "ms": {k: round(float(np.median(v)), 2) for k, v in stages.items()},
                             "exercise_top": ex[0] if ex else None,
                             "feedback": ((r.analysis if r else None) or {}).get("feedback", [])[:2]}
            angle_tracks[rn] = angs
            if rn == "Native":
                native_px = px_track
        # Angle consistency vs the uncropped frame, only for joints whose three points lie well inside
        # the crop (a crop that cuts a limb off is a framing problem, not an angle-maths problem).
        from engine import ANGLES
        H0, W0 = frames[0].shape[:2]; spreads = []
        for rn in RATIOS:
            if rn == "Native": continue
            for i in range(len(frames)):
                a0, _ = angle_tracks["Native"][i]; a1, (h1, w1) = angle_tracks[rn][i]
                x0, y0 = (W0 - w1) / 2, (H0 - h1) / 2
                pts = native_px[i]
                for joint, idx in ANGLES.items():
                    if joint in a0 and joint in a1 and pts is not None and all(
                            x0 + .05 * w1 < pts[j][0] < x0 + .95 * w1 and y0 + .05 * h1 < pts[j][1] < y0 + .95 * h1 for j in idx):
                        spreads.append(abs(a0[joint] - a1[joint]))
        report[f"{pose} / {clip}"] = {"frames": len(frames), "by_ratio": per_ratio,
                                      "angle_diff_vs_native_deg": {"n": len(spreads), "median": round(float(np.median(spreads)), 2),
                                                                    "p90": round(float(np.quantile(spreads, .9)), 2)} if spreads else None}
        print(pose, clip, json.dumps(report[f"{pose} / {clip}"]), flush=True)
(ML / "reports").mkdir(exist_ok=True)
json.dump(report, open(ML / "reports" / "live_selftest.json", "w"), indent=1)
