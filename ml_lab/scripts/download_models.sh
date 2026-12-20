#!/usr/bin/env bash
# Downloads the model files the ML lab uses into ml_lab/models (gitignored).
# Trained artefacts (scene_mnv3.onnx, exercise_tcn.onnx) are produced by scripts/finetune.py
# and scripts/penn_train.py. rtmlib downloads RTMPose/RTMO/YOLOX on first use into models/rtmlib.
set -euo pipefail
cd "$(dirname "$0")/../models"
base=https://storage.googleapis.com/mediapipe-models
for v in lite full heavy; do
  [ -f "pose_landmarker_$v.task" ] || curl -fL -o "pose_landmarker_$v.task" "$base/pose_landmarker/pose_landmarker_$v/float16/latest/pose_landmarker_$v.task"
done
[ -f efficientdet_lite2.tflite ] || curl -fL -o efficientdet_lite2.tflite "$base/object_detector/efficientdet_lite2/float32/latest/efficientdet_lite2.tflite"
[ -f mobilenet_v3_small.tflite ] || curl -fL -o mobilenet_v3_small.tflite "$base/image_embedder/mobilenet_v3_small/float32/latest/mobilenet_v3_small.tflite"
ls -la
