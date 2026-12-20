"""Export a real recorded pose sequence (RTMPose-s on a Penn Action squat clip, from
cache/distance_check.npz) as a debug replay asset for the phone app's simulator mode.

Points are converted to frame units (x, y divided by the frame's longer side) like the app's
live pipeline. Run from fkcci/:  ml_lab/.venv/bin/python ml_lab/scripts/export_replay_asset.py
"""
import json
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
d = np.load(ROOT / "ml_lab" / "cache" / "distance_check.npz")
out = {}
for clip in ("squat", "pushup", "tennis_forehand"):
    w, h = (float(v) for v in d[f"{clip}|size"])
    longest = max(w, h)
    frames = []
    for lm in d[f"{clip}|0"]:
        frames.append([[round(float(p[0]) * w / longest, 5), round(float(p[1]) * h / longest, 5), 0.0,
                        round(float(p[3]), 3)] for p in lm])
    out[clip] = {"space": [w / longest, h / longest], "fps": 15, "frames": frames}
dest = ROOT / "mobile" / "assets" / "replay" / "clips.json"
dest.parent.mkdir(parents=True, exist_ok=True)
dest.write_text(json.dumps(out))
print(dest, dest.stat().st_size, {k: len(v["frames"]) for k, v in out.items()})
