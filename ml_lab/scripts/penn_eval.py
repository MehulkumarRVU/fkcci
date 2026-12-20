"""Penn Action: extract PoseLandmarker sequences, train temporal exercise classifiers.

Uses Penn's own train/test flag (subject-disjoint per the dataset authors).
Reports accuracy, macro-F1, and latency for: per-frame MLP (vote), windowed
statistics + HGB, and a small 1D-CNN (numpy-free, torch if installed).
"""
import json, sys, time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
import numpy as np
import scipy.io as sio

ROOT = Path(sys.argv[1])          # Penn_Action dir with frames/ labels/
MODEL = sys.argv[2] if len(sys.argv) > 2 else "lite"
OUT = Path(__file__).resolve().parents[1] / "cache" / f"penn_{MODEL}.npz"
KEEP = {"squat", "pushup", "pullup", "situp", "jumping_jacks", "jump_rope", "bench_press",
        "clean_and_jerk", "tennis_forehand", "tennis_serve", "baseball_swing", "baseball_pitch", "golf_swing", "bowl"}
STRIDE = 2  # every 2nd frame (~15 fps)
_lm = None


def _init():
    global _lm
    from mediapipe.tasks.python import vision, BaseOptions
    _lm = vision.PoseLandmarker.create_from_options(vision.PoseLandmarkerOptions(
        base_options=BaseOptions(model_asset_path=str(Path(__file__).resolve().parents[1] / "models" / f"pose_landmarker_{MODEL}.task")),
        running_mode=vision.RunningMode.VIDEO, num_poses=1))


def _clip(cid):
    import cv2, mediapipe as mp
    global _lm
    _init()  # fresh VIDEO-mode tracker per clip (timestamps restart)
    frames = sorted((ROOT / "frames" / cid).glob("*.jpg"))[::STRIDE]
    seq, ms = [], []
    for i, f in enumerate(frames):
        im = cv2.cvtColor(cv2.imread(str(f)), cv2.COLOR_BGR2RGB)
        h, w = im.shape[:2]
        t = time.perf_counter()
        r = _lm.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB, data=im), int(i * 66))
        ms.append((time.perf_counter() - t) * 1000)
        if r.pose_world_landmarks:
            seq.append([[p.x, p.y, p.z, q.visibility] for p, q in zip(r.pose_world_landmarks[0], r.pose_landmarks[0])])
        else:
            seq.append([[np.nan] * 4] * 33)
    _lm.close()
    return cid, np.array(seq, np.float32), float(np.median(ms)) if ms else 0.0


def extract():
    clips, meta = [], {}
    for m in sorted((ROOT / "labels").glob("*.mat")):
        L = sio.loadmat(m)
        act = str(L["action"][0])
        if act in KEEP:
            clips.append(m.stem); meta[m.stem] = (act, int(L["train"][0][0]))
    with ProcessPoolExecutor(10) as ex:
        res = list(ex.map(_clip, clips, chunksize=4))
    seqs = np.empty(len(res), object)
    for i, (_, s, _) in enumerate(res): seqs[i] = s
    np.savez(OUT, ids=np.array([r[0] for r in res]), seqs=seqs, ms=np.array([r[2] for r in res]),
             act=np.array([meta[r[0]][0] for r in res]), train=np.array([meta[r[0]][1] for r in res]))
    print("extracted", len(res), "median detect ms", float(np.median([r[2] for r in res])))


if __name__ == "__main__":
    extract()
