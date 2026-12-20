"""Scene model: sport x {athlete, equipment_only}; trained with aspect-ratio crop + flip augmentation.

Embeddings: MediaPipe ImageEmbedder (MobileNetV3-small, 4 MB tflite, runs on web/Android/iOS/Pi).
Head: logistic regression (exported as JSON weights + ONNX).
"""
import json, time
import numpy as np, cv2, mediapipe as mp
from mediapipe.tasks.python import vision, BaseOptions
from sklearn.linear_model import LogisticRegression
from sklearn.neural_network import MLPClassifier
from sklearn.metrics import accuracy_score, f1_score, confusion_matrix

RATIOS = {"16:9": 16/9, "4:3": 4/3, "1:1": 1.0, "3:4": 3/4, "9:16": 9/16, "21:9": 21/9}
d = np.load("cache/lm_full.npz"); npers = np.load("cache/npersons.npy")
equip = (npers == 0) & (~d["ok"])
labels = np.array([f"{c}__{'equipment_only' if e else 'athlete'}" for c, e in zip(d["cats"], equip)])
split = np.array(["test" if int(g[:8], 16)/0xFFFFFFFF < .2 else "val" if int(g[:8], 16)/0xFFFFFFFF < .4 else "train" for g in d["digest"]])
emb = vision.ImageEmbedder.create_from_options(vision.ImageEmbedderOptions(
    base_options=BaseOptions(model_asset_path="models/mobilenet_v3_small.tflite"), l2_normalize=True))


def crop(im, r):
    h, w = im.shape[:2]
    if w/h > r: nw = int(h*r); x = (w-nw)//2; return im[:, x:x+nw]
    nh = int(w/r); y = (h-nh)//2; return im[y:y+nh]


def E(im):
    return np.array(emb.embed(mp.Image(image_format=mp.ImageFormat.SRGB, data=np.ascontiguousarray(im))).embeddings[0].embedding, np.float32)


imgs = [cv2.cvtColor(cv2.imread(str(p)), cv2.COLOR_BGR2RGB) for p in d["paths"]]
Xtr, ytr = [], []
for im, y, s in zip(imgs, labels, split):
    if s != "train": continue
    for v in [im, im[:, ::-1]] + [crop(im, r) for r in (16/9, 3/4, 1.0)]:
        Xtr.append(E(v)); ytr.append(y)
Xtr, ytr = np.array(Xtr), np.array(ytr)
evals = {s: {r: np.array([E(crop(im, rv)) for im, ss in zip(imgs, split) if ss == s]) for r, rv in RATIOS.items()} for s in ("val", "test")}
evals_full = {s: np.array([E(im) for im, ss in zip(imgs, split) if ss == s]) for s in ("val", "test")}
Y = {s: labels[split == s] for s in ("val", "test")}
cls = sorted(set(labels))
print("class counts", {c: int((labels == c).sum()) for c in cls})

models = {"logreg": LogisticRegression(C=4, max_iter=5000, class_weight="balanced"),
          "mlp": MLPClassifier((256,), alpha=1e-3, max_iter=400, early_stopping=True, random_state=0)}
res = {}
for n, m in models.items():
    m.fit(Xtr, ytr)
    r = {"val_full_f1": round(f1_score(Y["val"], m.predict(evals_full["val"]), average="macro"), 4),
         "test_full": {"acc": round(accuracy_score(Y["test"], m.predict(evals_full["test"])), 4),
                       "f1": round(f1_score(Y["test"], m.predict(evals_full["test"]), average="macro"), 4)},
         "test_by_ratio_f1": {k: round(f1_score(Y["test"], m.predict(v), average="macro"), 4) for k, v in evals["test"].items()}}
    p = m.predict(evals_full["test"])
    r["per_class_f1"] = dict(zip(cls, np.round(f1_score(Y["test"], p, average=None, labels=cls), 3).tolist()))
    r["confusion"] = confusion_matrix(Y["test"], p, labels=cls).tolist()
    res[n] = r
print(json.dumps(res, indent=1))
lr = models["logreg"]
t = time.perf_counter(); [lr.predict(evals_full["test"][:1]) for _ in range(500)]
json.dump({"classes": lr.classes_.tolist(), "coef": lr.coef_.tolist(), "intercept": lr.intercept_.tolist(),
           "embedder": "mobilenet_v3_small.tflite (l2_normalize)"}, open("reports/scene_head.json", "w"))
print("head us/predict", round((time.perf_counter()-t)/500*1e6, 1))
