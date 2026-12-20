"""Pose model benchmark against Penn Action ground-truth joints (PCK) + latency.

Backends: MediaPipe PoseLandmarker lite/full/heavy, rtmlib RTMO-s (one-stage, multi-person),
rtmlib YOLOX-tiny + RTMPose-s ("lightweight" two-stage) and YOLOX-m + RTMPose-m ("balanced").
PCK@0.1 / @0.2 of the GT person box's longer side, on frames from Penn's test split.
Each image is also centre-cropped to 16:9, 4:3, 3:4, 9:16 and 1:1 to test aspect robustness.

Usage: python scripts/bench_pose.py [n_frames]   (run from ml_lab/)
"""
import json, os, random, sys, time
from pathlib import Path
import numpy as np, cv2, scipy.io as sio

ML = Path(__file__).resolve().parents[1]
os.environ.setdefault("TORCH_HOME", str(ML / "models" / "rtmlib"))
PENN = ML.parent / "dataset" / "external" / "penn_action"
N = int(sys.argv[1]) if len(sys.argv) > 1 else 300
RATIOS = {"orig": None, "16:9": 16/9, "4:3": 4/3, "3:4": 3/4, "9:16": 9/16, "1:1": 1.0}
# Penn joint order -> (MediaPipe index, COCO-17 index)
PENN_MAP = [(1, 11, 5), (2, 12, 6), (3, 13, 7), (4, 14, 8), (5, 15, 9), (6, 16, 10),
            (7, 23, 11), (8, 24, 12), (9, 25, 13), (10, 26, 14), (11, 27, 15), (12, 28, 16)]


def sample():
    rng = random.Random(0); items = []
    labs = sorted((PENN / "labels").glob("*.mat")); rng.shuffle(labs)
    for m in labs:
        L = sio.loadmat(m)
        if int(L["train"][0][0]) == 1: continue
        t = rng.randrange(int(L["nframes"][0][0]))
        vis = L["visibility"][t]
        if vis[1:].sum() < 10: continue
        items.append((PENN / "frames" / m.stem / f"{t+1:06d}.jpg", np.stack([L["x"][t], L["y"][t]], 1), vis, L["bbox"][min(t, len(L["bbox"])-1)]))
        if len(items) >= N: break
    return items


def crop(im, gt, bbox, r):
    if r is None: return im, gt, bbox
    h, w = im.shape[:2]; cx = (bbox[0]+bbox[2])/2; cy = (bbox[1]+bbox[3])/2
    if w/h > r: nw = int(h*r); x0 = int(np.clip(cx-nw/2, 0, w-nw)); y0 = 0; im2 = im[:, x0:x0+nw]
    else: nh = int(w/r); y0 = int(np.clip(cy-nh/2, 0, h-nh)); x0 = 0; im2 = im[y0:y0+nh]
    off = np.array([x0, y0]); return im2, gt-off, np.array(bbox)-np.r_[off, off]


class MP:
    def __init__(s, v):
        from mediapipe.tasks.python import vision, BaseOptions
        s.lm = vision.PoseLandmarker.create_from_options(vision.PoseLandmarkerOptions(
            base_options=BaseOptions(model_asset_path=str(ML / "models" / f"pose_landmarker_{v}.task")),
            running_mode=vision.RunningMode.IMAGE, num_poses=3)); s.col = 1
    def __call__(s, im):
        import mediapipe as mp
        h, w = im.shape[:2]
        r = s.lm.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(im, cv2.COLOR_BGR2RGB)))
        return [np.array([[p.x*w, p.y*h] for p in pl]) for pl in r.pose_landmarks]


class RTM:
    def __init__(s, kind, mode):
        import rtmlib
        dev = dict(backend="onnxruntime", device="cpu")
        s.m = (rtmlib.Body(pose="rtmo", mode=mode, **dev) if kind == "rtmo" else rtmlib.Body(mode=mode, **dev)); s.col = 2
    def __call__(s, im):
        k, sc = s.m(im); return [k[i] for i in range(len(k))]


def pick(persons, bbox):
    c = np.array([(bbox[0]+bbox[2])/2, (bbox[1]+bbox[3])/2])
    return min(persons, key=lambda p: np.linalg.norm(np.nanmean(p, 0)-c)) if persons else None


def score(pred, gt, vis, bbox, col):
    size = max(bbox[2]-bbox[0], bbox[3]-bbox[1]); d = []
    for row in PENN_MAP:
        pj, mj = row[0], row[col]
        if not vis[pj]: continue
        d.append(np.inf if pred is None else np.linalg.norm(pred[mj]-gt[pj])/size)
    d = np.array(d)
    # Penn's L/R convention can be mirrored relative to a model's; score both, keep the better
    return d


def run(name, model, items):
    out = {}
    for rn, r in RATIOS.items():
        d01 = []; d02 = []; ms = []; miss = 0
        for path, gt, vis, bbox in items:
            im = cv2.imread(str(path)); im, g, b = crop(im, gt, bbox, r)
            t = time.perf_counter(); persons = model(im); ms.append((time.perf_counter()-t)*1000)
            p = pick(persons, b); miss += p is None
            dd = score(p, g, vis, b, model.col)
            if p is not None:  # mirrored-label check
                pf = p.copy()
                for a, bb in ((11, 12), (13, 14), (15, 16), (23, 24), (25, 26), (27, 28)) if model.col == 1 else ((5, 6), (7, 8), (9, 10), (11, 12), (13, 14), (15, 16)):
                    pf[[a, bb]] = pf[[bb, a]]
                df = score(pf, g, vis, b, model.col)
                if np.mean(df < .1) > np.mean(dd < .1): dd = df
            d01.append(np.mean(dd < .1)); d02.append(np.mean(dd < .2))
        out[rn] = {"pck@0.1": round(float(np.mean(d01)), 4), "pck@0.2": round(float(np.mean(d02)), 4),
                   "miss_%": round(miss/len(items)*100, 1), "ms_p50": round(float(np.median(ms)), 1)}
    print(name, json.dumps(out), flush=True)
    return out


if __name__ == "__main__":
    items = sample(); print("frames", len(items))
    backends = {"mediapipe_lite": lambda: MP("lite"), "mediapipe_full": lambda: MP("full"), "mediapipe_heavy": lambda: MP("heavy"),
                "rtmo_s": lambda: RTM("rtmo", "lightweight"), "rtmpose_s+yolox_tiny": lambda: RTM("td", "lightweight"),
                "rtmpose_m+yolox_m": lambda: RTM("td", "balanced")}
    res = {n: run(n, mk(), items) for n, mk in backends.items()}
    (ML / "reports").mkdir(exist_ok=True)
    json.dump(res, open(ML / "reports" / "pose_benchmark.json", "w"), indent=1)
