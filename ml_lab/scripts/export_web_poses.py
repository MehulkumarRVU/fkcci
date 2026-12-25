"""3D poses for the particle athlete on the website and in the app: metres, origin at the hips, the 19 landmarks in
KEEP. Measured with MediaPipe Pose (heavy) from the app's licensed Pexels photos and boxing clip,
except the poses in DRAWN, set by hand because the photo doesn't show the whole body.

Run from fkcci/:
  ml_lab/.venv/bin/python -I ml_lab/scripts/export_web_poses.py frontend/assets/poses.json \
      mobile/assets/demo/athlete_poses.json

The second file, for the phone app's onboarding, has the still poses and one guard pose.
"""
import json
import sys
from pathlib import Path

import cv2
import mediapipe as mp
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "mobile" / "assets"
FPS = 15
vision = mp.tasks.vision


def landmarker(mode):
    return vision.PoseLandmarker.create_from_options(vision.PoseLandmarkerOptions(
        base_options=mp.tasks.BaseOptions(
            model_asset_path=str(ROOT / "ml_lab" / "models" / "pose_landmarker_heavy.task")),
        running_mode=mode))


def image(bgr):
    return mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB))


def world(result):
    # x right, y up, z towards the viewer
    return np.array([[p.x, -p.y, -p.z] for p in result.pose_world_landmarks[0]])


# nose, ears, shoulders, elbows, wrists, index fingers, hips, knees, ankles, toes (left, right)
KEEP = [0, 7, 8, 11, 12, 13, 14, 15, 16, 19, 20, 23, 24, 25, 26, 27, 28, 31, 32]
MEASURED = ["boxing", "badminton", "calisthenics", "home_workouts", "mobility_training", "placement"]
DRAWN = {
    "gym": [  # bottom of a squat, arms forward
        [0, .56, .36], [.07, .58, .24], [-.07, .58, .24], [.18, .42, .16], [-.18, .42, .16], [.2, .36, .44],
        [-.2, .36, .44], [.1, .4, .68], [-.1, .4, .68], [.06, .41, .76], [-.06, .41, .76], [.1, 0, -.02],
        [-.1, 0, -.02], [.25, .02, .38], [-.25, .02, .38], [.2, -.38, .22], [-.2, -.38, .22], [.27, -.44, .4], [-.27, -.44, .4]],
    "table_tennis": [  # forehand: low stance, right arm swinging through
        [.06, .62, .24], [.12, .63, .12], [-.02, .64, .15], [.2, .45, .02], [-.15, .46, .14], [.38, .3, .16],
        [-.4, .36, .28], [.34, .42, .38], [-.36, .52, .5], [.32, .46, .46], [-.34, .58, .58], [.1, 0, -.02],
        [-.1, 0, .02], [.28, -.3, .16], [-.3, -.3, .2], [.42, -.68, -.02], [-.44, -.68, .04], [.5, -.75, .12], [-.52, -.75, .18]],
    "stretching": [  # standing side bend, left arm over the head
        [-.24, .66, .1], [-.16, .7, .02], [-.27, .62, .02], [.05, .52, 0], [-.27, .4, 0], [-.02, .8, .02],
        [-.36, .16, .05], [-.24, .96, .04], [-.22, -.02, .08], [-.32, 1.0, .04], [-.2, -.1, .1], [.1, .02, 0],
        [-.1, -.02, 0], [.22, -.4, .03], [-.18, -.42, .03], [.3, -.8, -.02], [-.24, -.82, -.02], [.36, -.86, .12], [-.3, -.88, .12]],
    "rehabilitation": [  # standing knee raise, arms out for balance
        [0, .68, .13], [.07, .69, .02], [-.07, .69, .02], [.17, .5, 0], [-.17, .5, 0], [.42, .42, .04],
        [-.42, .42, .04], [.64, .48, .1], [-.64, .48, .1], [.72, .5, .12], [-.72, .5, .12], [.1, .02, 0],
        [-.1, 0, 0], [.13, .06, .4], [-.11, -.42, .02], [.13, -.32, .36], [-.11, -.82, -.02], [.13, -.38, .52], [-.13, -.88, .13]],
}


def rounded(a):
    return np.round(a, 3).tolist()


out = {"fps": FPS, "stills": {}}
with landmarker(vision.RunningMode.IMAGE) as lm:
    for photo in [ASSETS / "photos" / f"{name}.jpg" for name in MEASURED]:
        res = lm.detect(image(cv2.imread(str(photo))))
        if not res.pose_landmarks:
            print(photo.stem, "nobody found")
            continue
        vis = [p.visibility for p in res.pose_landmarks[0]]
        body = min(vis[i] for i in (11, 12, 23, 24, 25, 26, 27, 28))
        print(photo.stem, "lowest visibility of the main joints", round(body, 2))
        out["stills"][photo.stem] = rounded(world(res)[KEEP])

cap = cv2.VideoCapture(str(ASSETS / "demo" / "boxing_demo.mp4"))
native = cap.get(cv2.CAP_PROP_FPS) or 25
frames, i, next_t = [], 0, 0.0
with landmarker(vision.RunningMode.VIDEO) as lm:
    while True:
        ok, bgr = cap.read()
        if not ok:
            break
        t = i / native
        i += 1
        if t + 1e-6 < next_t:
            continue
        next_t += 1 / FPS
        res = lm.detect_for_video(image(bgr), int(t * 1000))
        frames.append(world(res) if res.pose_landmarks else frames[-1])
clip = np.stack(frames)
# Depth from one camera is noisy: smooth over time (triangular window, 5 frames).
kernel = np.array([1, 2, 3, 2, 1]) / 9
padded = np.pad(clip, ((2, 2), (0, 0), (0, 0)), mode="edge")
clip = sum(k * padded[n:n + len(clip)] for n, k in enumerate(kernel))
out["stills"].update(DRAWN)
out["boxing_clip"] = rounded(clip[:, KEEP])
dest = Path(sys.argv[1])
dest.parent.mkdir(parents=True, exist_ok=True)
dest.write_text(json.dumps(out, separators=(",", ":")))
if len(sys.argv) > 2:
    Path(sys.argv[2]).write_text(json.dumps({**out["stills"], "guard": out["boxing_clip"][0]}, separators=(",", ":")))
print(dest, dest.stat().st_size, "clip frames", len(clip))
