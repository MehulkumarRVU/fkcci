"""Fine-tune MobileNetV3-Large on sport x {athlete, equipment_only} with aspect-ratio augmentation; export ONNX."""
import json, time, random
import numpy as np, cv2, torch, torch.nn as nn
import torchvision
from torchvision.models import mobilenet_v3_large, MobileNet_V3_Large_Weights
from sklearn.metrics import f1_score, accuracy_score

torch.manual_seed(0); random.seed(0); np.random.seed(0)
dev = "mps" if torch.backends.mps.is_available() else "cpu"
d = np.load("cache/lm_full.npz"); npers = np.load("cache/npersons.npy")
equip = (npers == 0) & (~d["ok"])
lab = np.array([f"{c}__{'equipment_only' if e else 'athlete'}" for c, e in zip(d["cats"], equip)])
classes = sorted(set(lab)); y_all = np.array([classes.index(l) for l in lab])
split = np.array(["test" if int(g[:8], 16)/0xFFFFFFFF < .2 else "val" if int(g[:8], 16)/0xFFFFFFFF < .4 else "train" for g in d["digest"]])
imgs = [cv2.cvtColor(cv2.imread(str(p)), cv2.COLOR_BGR2RGB) for p in d["paths"]]
MEAN = np.array([0.485, 0.456, 0.406], np.float32); STD = np.array([0.229, 0.224, 0.225], np.float32)
RATIOS = {"16:9": 16/9, "4:3": 4/3, "1:1": 1.0, "3:4": 3/4, "9:16": 9/16, "21:9": 21/9}
S = 224


def crop(im, r):
    h, w = im.shape[:2]
    if w/h > r: nw = int(h*r); x = (w-nw)//2; return im[:, x:x+nw]
    nh = int(w/r); y = (h-nh)//2; return im[y:y+nh]


def letterbox(im):  # keep aspect, pad to square: same transform for every webcam ratio
    h, w = im.shape[:2]; s = S/max(h, w)
    im = cv2.resize(im, (max(1, int(w*s)), max(1, int(h*s))))
    out = np.zeros((S, S, 3), np.uint8); y0 = (S-im.shape[0])//2; x0 = (S-im.shape[1])//2
    out[y0:y0+im.shape[0], x0:x0+im.shape[1]] = im
    return out


def tensor(im):
    return torch.from_numpy(((letterbox(im).astype(np.float32)/255 - MEAN)/STD).transpose(2, 0, 1))


def aug(im):
    im = crop(im, random.choice(list(RATIOS.values())))
    h, w = im.shape[:2]; sc = random.uniform(0.75, 1.0)
    ch, cw = int(h*sc), int(w*sc); y = random.randint(0, h-ch); x = random.randint(0, w-cw)
    im = im[y:y+ch, x:x+cw]
    if random.random() < .5: im = im[:, ::-1]
    im = np.clip(im.astype(np.float32)*random.uniform(.7, 1.3)+random.uniform(-20, 20), 0, 255).astype(np.uint8)
    return np.ascontiguousarray(im)


tr = np.where(split == "train")[0]
counts = np.bincount(y_all[tr], minlength=len(classes))
w_sample = 1.0/np.maximum(counts[y_all[tr]], 1)
model = mobilenet_v3_large(weights=MobileNet_V3_Large_Weights.IMAGENET1K_V2)
model.classifier[3] = nn.Linear(model.classifier[3].in_features, len(classes))
model.to(dev)
opt = torch.optim.AdamW(model.parameters(), lr=3e-4, weight_decay=1e-4)
EPOCHS = 12; sched = torch.optim.lr_scheduler.OneCycleLR(opt, 1e-3, total_steps=EPOCHS*(len(tr)//32+1))
lossf = nn.CrossEntropyLoss(label_smoothing=0.1)


def predict(idx, ratio=None):
    model.eval(); out = []
    with torch.no_grad():
        for i in range(0, len(idx), 64):
            b = torch.stack([tensor(crop(imgs[j], ratio) if ratio else imgs[j]) for j in idx[i:i+64]]).to(dev)
            out.append(model(b).argmax(1).cpu().numpy())
    return np.concatenate(out)


best, best_state = -1, None
va = np.where(split == "val")[0]; te = np.where(split == "test")[0]
for ep in range(EPOCHS):
    model.train(); order = np.random.choice(tr, len(tr), p=w_sample/w_sample.sum())
    for i in range(0, len(order), 32):
        b = order[i:i+32]
        x = torch.stack([tensor(aug(imgs[j])) for j in b]).to(dev); yb = torch.tensor(y_all[b]).to(dev)
        opt.zero_grad(); loss = lossf(model(x), yb); loss.backward(); opt.step(); sched.step()
    f = f1_score(y_all[va], predict(va), average="macro")
    print(f"epoch {ep} val macroF1 {f:.4f}", flush=True)
    if f > best: best, best_state = f, {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
model.load_state_dict(best_state)
p = predict(te)
res = {"classes": classes, "val_best_f1": round(best, 4),
       "test": {"acc": round(accuracy_score(y_all[te], p), 4), "f1": round(f1_score(y_all[te], p, average="macro"), 4),
                "per_class": dict(zip(classes, np.round(f1_score(y_all[te], p, average=None, labels=range(len(classes))), 3).tolist()))},
       "test_by_ratio_f1": {k: round(f1_score(y_all[te], predict(te, r), average="macro"), 4) for k, r in RATIOS.items()}}
model.cpu().eval()
x = torch.randn(1, 3, S, S)
torch.onnx.export(model, x, "models/scene_mnv3.onnx", input_names=["image"], output_names=["logits"], opset_version=17, dynamo=False)
t = time.perf_counter()
with torch.no_grad():
    for _ in range(50): model(x)
res["cpu_ms_per_image_torch"] = round((time.perf_counter()-t)/50*1000, 2)
json.dump(res, open("reports/scene_finetune.json", "w"), indent=1)
torch.save(best_state, "models/scene_mnv3.pt")
print(json.dumps(res, indent=1))
