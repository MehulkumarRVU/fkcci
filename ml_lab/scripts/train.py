"""Compare feature sets and classifiers on cached landmarks (content-hash 60/20/20 split)."""
import json, sys, time, math
import numpy as np
sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parents[2] / "dataset"))
from sklearn.ensemble import HistGradientBoostingClassifier, RandomForestClassifier, ExtraTreesClassifier
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import accuracy_score, f1_score
from sklearn.neural_network import MLPClassifier
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler
from sklearn.svm import SVC

ANG = [(11,13,15),(12,14,16),(23,25,27),(24,26,28),(11,23,25),(12,24,26),
       (13,11,23),(14,12,24),(15,11,12),(16,12,11),(25,23,24),(26,24,23)]
LEN = [(11,13),(13,15),(12,14),(14,16),(11,23),(12,24),(23,25),(25,27),(24,26),(26,28),(15,16),(27,28),(15,27),(16,28)]
FLIP = [0,4,5,6,1,2,3,8,7,10,9,12,11,14,13,16,15,18,17,20,19,22,21,24,23,26,25,28,27,30,29,32,31]


class _L:  # adapter so repo extract_feature can read arrays
    def __init__(s, x, y, z, v): s.x, s.y, s.z, s.visibility = x, y, z, v


def v1(img):
    from pose_features import extract_feature
    class W: pass
    w = W(); w.landmark = [_L(*p) for p in img]
    return extract_feature(w)


def ang(p, a, b, c):
    u, v = p[a]-p[b], p[c]-p[b]
    d = np.linalg.norm(u)*np.linalg.norm(v)
    return math.acos(np.clip(np.dot(u, v)/d, -1, 1))/math.pi if d > 1e-8 else 0.5


def v2(img, wld):
    """3D world-landmark features: hip-centred metric coords, 3D angles, lengths, visibility."""
    vis = img[:, 3]
    if vis[[11,12,23,24]].min() < 0.5:
        raise ValueError("torso")
    p = wld[:, :3] - (wld[23, :3]+wld[24, :3])/2
    scale = np.linalg.norm((p[11]+p[12])/2) or 1.0   # torso length
    p = p/scale
    return np.concatenate([p.reshape(-1), vis, [ang(p, *t) for t in ANG],
                           [np.linalg.norm(p[a]-p[b]) for a, b in LEN]])


def mirror(img, wld):
    i2, w2 = img[FLIP].copy(), wld[FLIP].copy()
    i2[:, 0] = 1-i2[:, 0]; w2[:, 0] = -w2[:, 0]
    return i2, w2


def split(dig):
    v = int(dig[:8], 16)/0xFFFFFFFF
    return "test" if v < .2 else "validation" if v < .4 else "train"


def build(npz, feat, aug=False, minvis=0.0):
    d = np.load(npz)
    X = {s: [] for s in ("train", "validation", "test")}; Y = {s: [] for s in X}
    fail = 0
    for img, wld, ok, c, dg in zip(d["img"], d["wld"], d["ok"], d["cats"], d["digest"]):
        if not ok: continue
        if img[:, 3].mean() < minvis: fail += 1; continue
        s = split(str(dg))
        variants = [(img, wld)] + ([mirror(img, wld)] if aug and s == "train" else [])
        for im, wl in variants:
            try:
                X[s].append(v1(im) if feat == "v1" else v2(im, wl)); Y[s].append(str(c))
            except ValueError:
                fail += 1
    return {s: (np.array(X[s], np.float32), np.array(Y[s])) for s in X}, fail


MODELS = {
    "hgb": lambda: HistGradientBoostingClassifier(max_iter=400, learning_rate=0.05, class_weight="balanced", random_state=0),
    "rf": lambda: RandomForestClassifier(500, class_weight="balanced", n_jobs=-1, random_state=0),
    "extratrees": lambda: ExtraTreesClassifier(800, class_weight="balanced", n_jobs=-1, random_state=0),
    "svm": lambda: make_pipeline(StandardScaler(), SVC(C=3, class_weight="balanced", probability=True, random_state=0)),
    "mlp": lambda: make_pipeline(StandardScaler(), MLPClassifier((256, 128), alpha=1e-3, max_iter=500, early_stopping=True, random_state=0)),
    "logreg": lambda: make_pipeline(StandardScaler(), LogisticRegression(C=0.5, max_iter=3000, class_weight="balanced")),
}


def run(npz, feat, aug, minvis=0.0):
    data, fail = build(npz, feat, aug, minvis)
    labels = sorted(set(data["train"][1]))
    out = {}
    for name, mk in MODELS.items():
        m = mk(); m.fit(*data["train"])
        r = {}
        for s in ("validation", "test"):
            x, y = data[s]; t = time.perf_counter(); p = m.predict(x)
            r[s] = {"acc": round(accuracy_score(y, p), 4), "f1": round(f1_score(y, p, average="macro"), 4),
                    "per_class": dict(zip(labels, np.round(f1_score(y, p, average=None, labels=labels), 3).tolist())),
                    "us": round((time.perf_counter()-t)/len(x)*1e6, 1)}
        out[name] = r
    best = max(out, key=lambda k: out[k]["validation"]["f1"])
    return {"npz": npz, "feat": feat, "aug": aug, "minvis": minvis, "n": {s: len(data[s][1]) for s in data},
            "fail": fail, "best_by_val": best, "best": out[best], "all": {k: v["test"]["f1"] for k, v in out.items()}}


if __name__ == "__main__":
    for cfg in json.loads(sys.argv[1]):
        print(json.dumps(run(*cfg)), flush=True)
