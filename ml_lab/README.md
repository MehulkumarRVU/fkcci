# ML lab

Experiments, trained models and a live test bench for PocketCoach vision. Results and
recommendations: [FINDINGS.md](FINDINGS.md).

## Setup (macOS or Windows, Python 3.12)

```bash
cd ml_lab
uv venv -p 3.12 .venv
VIRTUAL_ENV=$PWD/.venv uv pip install -r requirements.txt   # Windows + NVIDIA: also install onnxruntime-gpu
scripts/download_models.sh          # MediaPipe pose, EfficientDet-Lite2, MobileNetV3 embedder
scripts/download_penn_action.sh     # optional, 3.2 GB, for the temporal model and pose benchmark
```

`models/`, `cache/`, `test_media/`, `.venv/` and `../dataset/external/` are gitignored.

## Live lab

```bash
.venv/bin/python live/lab.py                       # webcam 0
.venv/bin/python live/lab.py --source 1 --sport boxing --pose RTMPose-s
.venv/bin/python live/lab.py --source clip.mp4
```

On macOS, allow camera access for your terminal app (System Settings > Privacy & Security > Camera).
Pick sport, skill, pose model, webcam ratio, level and hand in the side panel; changes apply live.
RTMPose/RTMO models download into `models/rtmlib` on first use.

Headless check of every clip x pose model x ratio: `.venv/bin/python live/selftest.py "MediaPipe Lite" RTMPose-s`

## Scripts (run from `ml_lab/`)

| Script | What it does |
|---|---|
| `scripts/extract.py` | Pose landmarks for the photo dataset with MediaPipe Tasks (`--model lite/full/heavy`) |
| `scripts/train.py` | Sport-from-pose classifiers, old vs new features |
| `scripts/scene.py` | Embedding + logistic-regression scene model |
| `scripts/finetune.py` | Fine-tuned MobileNetV3 scene model, exported to `models/scene_mnv3.onnx` |
| `scripts/penn_eval.py` | Pose sequences for Penn Action clips |
| `scripts/penn_train.py` | Temporal exercise models, exported to `models/exercise_tcn.onnx` |
| `scripts/bench_pose.py` | Pose accuracy (PCK) and latency vs Penn ground truth, all ratios |
| `scripts/ratio_harness.py` | Webcam-ratio invariance test of every backend analyzer and skill |
