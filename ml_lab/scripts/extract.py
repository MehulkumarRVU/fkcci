"""Extract pose landmarks with MediaPipe Tasks PoseLandmarker; cache per model."""
import argparse, hashlib, json, os, sys, time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
import numpy as np

EXT = {".bmp", ".jpeg", ".jpg", ".png", ".webp"}
MODELS = Path(__file__).resolve().parents[1] / "models"
_lm = None


def _init(model):
    global _lm
    import mediapipe as mp
    from mediapipe.tasks.python import vision, BaseOptions
    opts = vision.PoseLandmarkerOptions(
        base_options=BaseOptions(model_asset_path=str(MODELS / f"pose_landmarker_{model}.task")),
        running_mode=vision.RunningMode.IMAGE, num_poses=1,
        min_pose_detection_confidence=0.5)
    _lm = vision.PoseLandmarker.create_from_options(opts)


def _one(path):
    import cv2, mediapipe as mp
    data = Path(path).read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    img = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
    if img is None:
        return path, digest, None, None, 0.0, None
    h, w = img.shape[:2]
    t = time.perf_counter()
    res = _lm.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(img, cv2.COLOR_BGR2RGB)))
    ms = (time.perf_counter() - t) * 1000
    if not res.pose_landmarks:
        return path, digest, None, None, ms, (w, h)
    img_pts = np.array([[p.x, p.y, p.z, p.visibility] for p in res.pose_landmarks[0]], np.float32)
    wld = np.array([[p.x, p.y, p.z, p.visibility] for p in res.pose_world_landmarks[0]], np.float32)
    return path, digest, img_pts, wld, ms, (w, h)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    ap.add_argument("--model", default="full")
    ap.add_argument("--categories", nargs="+", default=["badminton", "boxing", "table_tennis"])
    ap.add_argument("--out", required=True)
    ap.add_argument("--workers", type=int, default=10)
    a = ap.parse_args()
    root = Path(a.root)
    files, cats = [], []
    for c in a.categories:
        fs = sorted(str(p) for p in (root / c).rglob("*") if p.is_file() and p.suffix.lower() in EXT)
        files += fs; cats += [c] * len(fs)
    t0 = time.time()
    with ProcessPoolExecutor(a.workers, initializer=_init, initargs=(a.model,)) as ex:
        res = list(ex.map(_one, files, chunksize=16))
    n = len(res)
    img = np.full((n, 33, 4), np.nan, np.float32); wld = img.copy()
    ok = np.zeros(n, bool); ms = np.zeros(n); dig = []; sizes = np.zeros((n, 2))
    for i, (p, d, ip, wp, t, sz) in enumerate(res):
        dig.append(d); ms[i] = t
        if sz: sizes[i] = sz
        if ip is not None:
            img[i] = ip; wld[i] = wp; ok[i] = True
    np.savez_compressed(a.out, paths=np.array(files), cats=np.array(cats), digest=np.array(dig),
                        img=img, wld=wld, ok=ok, ms=ms, sizes=sizes)
    print(json.dumps({"model": a.model, "files": n, "detected": int(ok.sum()),
                      "detect_rate": round(ok.mean(), 4), "ms_p50": round(float(np.median(ms)), 2),
                      "ms_p90": round(float(np.quantile(ms, .9)), 2), "wall_s": round(time.time() - t0, 1)}))


if __name__ == "__main__":
    main()
