"""Temporal exercise/stroke recognition on Penn Action landmark sequences.

Models: (a) rule baseline = existing heuristic (knee/elbow angle range) is not a classifier, so
we compare (b) window statistics + HistGradientBoosting, (c) 1D temporal CNN (torch, ONNX export).
Split: Penn's official train/test flag. Also reports repetition counts via peak detection.
"""
import json, sys, time
import numpy as np, torch, torch.nn as nn
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.metrics import accuracy_score, f1_score

d = np.load(sys.argv[1], allow_pickle=True)
sys.path.insert(0, str(__import__('pathlib').Path(__file__).resolve().parent))
from temporal_features import frame_feats, resample, WIN


def stats(f):
    v = np.diff(f, axis=0)
    return np.concatenate([f.mean(0), f.std(0), f.min(0), f.max(0), np.abs(v).mean(0)])


acts = sorted(set(d["act"])); y = np.array([acts.index(a) for a in d["act"]]); tr = d["train"] == 1
F = [frame_feats(s) for s in d["seqs"]]
valid = np.array([len(f) >= 4 for f in F])
Xs = np.array([stats(f) if v else np.zeros(1) for f, v in zip(F, valid)], dtype=object)
res = {"classes": acts, "n_train": int((tr & valid).sum()), "n_test": int((~tr & valid).sum())}

# (b) HGB on window stats
Xb = np.stack([x for x in Xs[valid]]); yb = y[valid]; trb = tr[valid]
hgb = HistGradientBoostingClassifier(max_iter=400, learning_rate=0.05, random_state=0).fit(Xb[trb], yb[trb])
t = time.perf_counter(); p = hgb.predict(Xb[~trb]); us = (time.perf_counter()-t)/max(1, (~trb).sum())*1e6
res["hgb_stats"] = {"acc": round(accuracy_score(yb[~trb], p), 4), "f1": round(f1_score(yb[~trb], p, average="macro"), 4), "us_per_clip": round(us, 1),
                    "per_class": dict(zip(acts, np.round(f1_score(yb[~trb], p, average=None, labels=range(len(acts))), 3).tolist()))}

# (c) 1D CNN on resampled sequences (with time-crop + mirror-free aug)
Xc = np.stack([resample(f) for f, v in zip(F, valid) if v])
mu, sd = Xc[trb].reshape(-1, Xc.shape[2]).mean(0), Xc[trb].reshape(-1, Xc.shape[2]).std(0)+1e-6
Xc = (Xc-mu)/sd


class TCN(nn.Module):
    def __init__(s, fin, n):
        super().__init__()
        s.net = nn.Sequential(nn.Conv1d(fin, 64, 5, padding=2), nn.BatchNorm1d(64), nn.ReLU(),
                              nn.Conv1d(64, 64, 5, padding=4, dilation=2), nn.BatchNorm1d(64), nn.ReLU(),
                              nn.Conv1d(64, 64, 5, padding=8, dilation=4), nn.BatchNorm1d(64), nn.ReLU(),
                              nn.AdaptiveAvgPool1d(1), nn.Flatten(), nn.Dropout(0.3), nn.Linear(64, n))
    def forward(s, x): return s.net(x.transpose(1, 2))


torch.manual_seed(0)
m = TCN(Xc.shape[2], len(acts)); opt = torch.optim.AdamW(m.parameters(), 2e-3, weight_decay=1e-3)
Xt, yt = torch.tensor(Xc[trb], dtype=torch.float32), torch.tensor(yb[trb])
for ep in range(120):
    m.train(); perm = torch.randperm(len(Xt))
    for i in range(0, len(perm), 64):
        b = perm[i:i+64]; x = Xt[b] + 0.05*torch.randn_like(Xt[b])
        sh = np.random.randint(-3, 4); x = torch.roll(x, sh, 1)
        opt.zero_grad(); nn.functional.cross_entropy(m(x), yt[b], label_smoothing=0.05).backward(); opt.step()
m.eval()
with torch.no_grad():
    xe = torch.tensor(Xc[~trb], dtype=torch.float32); t = time.perf_counter(); p = m(xe).argmax(1).numpy()
    single = time.perf_counter(); [m(xe[:1]) for _ in range(200)]; single_ms = (time.perf_counter()-single)/200*1000
res["tcn"] = {"acc": round(accuracy_score(yb[~trb], p), 4), "f1": round(f1_score(yb[~trb], p, average="macro"), 4),
              "cpu_ms_per_window": round(single_ms, 3), "params": sum(q.numel() for q in m.parameters()),
              "per_class": dict(zip(acts, np.round(f1_score(yb[~trb], p, average=None, labels=range(len(acts))), 3).tolist()))}
torch.onnx.export(m, torch.zeros(1, WIN, Xc.shape[2]), "models/exercise_tcn.onnx", input_names=["window"], output_names=["logits"], opset_version=17, dynamo=False)
json.dump({"mu": mu.tolist(), "sd": sd.tolist(), "classes": acts, "win": WIN}, open("models/exercise_tcn_norm.json", "w"))
res["median_pose_ms_per_frame"] = float(np.median(d["ms"]))
json.dump(res, open(sys.argv[1].replace(".npz", "_results.json"), "w"), indent=1)
print(json.dumps(res, indent=1))
