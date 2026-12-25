"""Run MediaPipe Pose (BlazePose, the same 33-landmark layout as ML Kit on the phone) over the
app's bundled demo clip and save the per-frame landmarks in frame units, so the phone app can
replay the clip through its real analyzer in sync with the video.

Run from fkcci/:
  ml_lab/.venv/bin/python -I ml_lab/scripts/export_demo_pose.py mobile/assets/demo/boxing_demo.mp4 \
      mobile/assets/demo/boxing_demo_pose.json
"""
import json
import sys
from pathlib import Path

import cv2
import mediapipe as mp

ROOT = Path(__file__).resolve().parents[2]
src, dest = Path(sys.argv[1]), Path(sys.argv[2])
model = ROOT / "ml_lab" / "models" / "pose_landmarker_full.task"
FPS = 15

opts = mp.tasks.vision.PoseLandmarkerOptions(
    base_options=mp.tasks.BaseOptions(model_asset_path=str(model)),
    running_mode=mp.tasks.vision.RunningMode.VIDEO,
)
cap = cv2.VideoCapture(str(src))
w, h = cap.get(cv2.CAP_PROP_FRAME_WIDTH), cap.get(cv2.CAP_PROP_FRAME_HEIGHT)
native = cap.get(cv2.CAP_PROP_FPS) or 25
longest = max(w, h)
frames, i, next_t = [], 0, 0.0
with mp.tasks.vision.PoseLandmarker.create_from_options(opts) as lm:
    while True:
        ok, bgr = cap.read()
        if not ok:
            break
        t = i / native
        i += 1
        if t + 1e-6 < next_t:
            continue
        next_t += 1 / FPS
        img = mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB))
        res = lm.detect_for_video(img, int(t * 1000))
        if res.pose_landmarks:
            pts = [[round(p.x * w / longest, 5), round(p.y * h / longest, 5), round(p.z, 4), round(p.visibility, 3)]
                   for p in res.pose_landmarks[0]]
        else:
            pts = [[0.0, 0.0, 0.0, 0.0]] * 33
        frames.append(pts)
out = {"space": [w / longest, h / longest], "fps": FPS, "frames": frames}
dest.write_text(json.dumps(out))
seen = sum(1 for f in frames if f[0][3] > 0)
print(dest, dest.stat().st_size, "frames", len(frames), "with a person", seen)
