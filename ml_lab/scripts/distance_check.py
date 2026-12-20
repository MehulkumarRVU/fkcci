"""Real-video check: does feedback change when the athlete stands further from the camera?

Step 1 (extract): each Penn test clip is shrunk inside a larger black canvas (athlete at 100%,
62% and 40% of original size, shifted off-centre) and RTMPose-s pose is cached.
Step 2 (score): every analyzer x skill runs on each variant; reports the share of frames
whose feedback matches the original framing. Run step 2 against different backend code
to compare before/after.

    .venv/bin/python scripts/distance_check.py extract
    .venv/bin/python scripts/distance_check.py score [label]
"""
import json, os, sys
from pathlib import Path
import numpy as np

ML = Path(__file__).resolve().parents[1]
os.environ.setdefault("TORCH_HOME", str(ML / "models" / "rtmlib"))
CACHE = ML / "cache" / "distance_check.npz"
CLIPS = {"squat": "gym", "pushup": "gym", "tennis_forehand": "badminton"}
SCALES = [(1.0, (0.0, 0.0)), (0.62, (0.15, 0.1)), (0.40, (-0.2, 0.2))]
COCO_TO_MP = {0: 0, 1: 2, 2: 5, 3: 7, 4: 8, 5: 11, 6: 12, 7: 13, 8: 14, 9: 15, 10: 16,
              11: 23, 12: 24, 13: 25, 14: 26, 15: 27, 16: 28}


def extract():
    import cv2, rtmlib
    body = rtmlib.Body(mode="lightweight", backend="onnxruntime", device="cpu")
    out = {}
    for clip in CLIPS:
        cap = cv2.VideoCapture(str(ML / "test_media" / f"{clip}.mp4")); frames = []
        while True:
            ok, f = cap.read()
            if not ok: break
            frames.append(f)
        h, w = frames[0].shape[:2]
        for si, (scale, (dx, dy)) in enumerate(SCALES):
            seq = []
            for f in frames:
                canvas = np.zeros_like(f)
                small = cv2.resize(f, (int(w * scale), int(h * scale)))
                x0 = int((w - small.shape[1]) / 2 + dx * w * (1 - scale)); y0 = int((h - small.shape[0]) / 2 + dy * h * (1 - scale))
                canvas[y0:y0 + small.shape[0], x0:x0 + small.shape[1]] = small
                kps, sc = body(canvas)
                lm = np.zeros((33, 4), np.float32)
                if len(kps):
                    i = int(np.argmax(sc.mean(1)))
                    for c, m in COCO_TO_MP.items():
                        lm[m] = [kps[i][c][0] / w, kps[i][c][1] / h, 0, min(1.0, float(sc[i][c]) / 0.6)]
                seq.append(lm)
            out[f"{clip}|{si}"] = np.stack(seq)
        out[f"{clip}|size"] = np.array([w, h])
        print(clip, len(frames), "frames", flush=True)
    np.savez(CACHE, **out)


def score(label):
    sys.path.insert(0, str(ML.parent / "backend"))
    os.environ.setdefault("SECRET_KEY", "local-check")
    from app.pose_engine.analyzer_factory import AnalyzerFactory
    from app.pose_engine.shared.aspect import to_frame_units
    d = np.load(CACHE)
    res = {}
    for clip, sport in CLIPS.items():
        w, h = d[f"{clip}|size"]
        an = AnalyzerFactory.get_analyzer(sport)
        seqs = [d[f"{clip}|{i}"] for i in range(len(SCALES))]
        for skill in an.get_supported_skills():
            same = {1: 0, 2: 0}; n = 0
            for t in range(len(seqs[0])):
                fb = []
                for s in seqs:
                    lm = [{"x": float(p[0]), "y": float(p[1]), "z": 0.0, "visibility": float(p[3])} for p in s[t]]
                    r = an.analyze_frame_full(to_frame_units(lm, int(w), int(h)), skill, "intermediate", "right")
                    fb.append(tuple(r.get("feedback", [])))
                n += 1
                for k in (1, 2):
                    same[k] += fb[k] == fb[0]
            res[f"{clip}/{skill}"] = {"62%": round(same[1] / n * 100, 1), "40%": round(same[2] / n * 100, 1)}
    agg = {k: round(float(np.mean([v[k] for v in res.values()])), 1) for k in ("62%", "40%")}
    print(json.dumps({"label": label, "mean_feedback_match_%": agg, "per_skill": res}, indent=1))
    (ML / "reports").mkdir(exist_ok=True)
    json.dump({"mean": agg, "per_skill": res}, open(ML / "reports" / f"distance_check_{label}.json", "w"), indent=1)


if __name__ == "__main__":
    extract() if sys.argv[1] == "extract" else score(sys.argv[2] if len(sys.argv) > 2 else "current")
