"""PocketCoach live vision engine (UI-free, so it can run headless for tests).

Pipeline per frame:
  1. Optional centre-crop to a chosen webcam ratio (to test 16:9, 4:3, 3:4, 9:16, 1:1, 21:9).
  2. Object detection (EfficientDet-Lite2, COCO) + ByteTrack IDs, filtered by the selected sport.
  3. Pose: MediaPipe PoseLandmarker (lite/full/heavy) or rtmlib RTMO / RTMPose (ONNX Runtime).
  4. Athlete = tracked person the pose belongs to; landmarks converted to aspect-correct
     coordinates (x and y in the same pixel units) before the backend analyzers run.
  5. Scene model (fine-tuned MobileNetV3, ONNX): athlete vs equipment-only, limited to the
     selected sport's classes.
  6. Exercise model (temporal CNN, ONNX) over the last 32 world-landmark frames, if trained.
"""
from __future__ import annotations

import json
import math
import os
import sys
import time
from collections import deque
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import cv2
import numpy as np

ML = Path(__file__).resolve().parents[1]
os.environ.setdefault("TORCH_HOME", str(ML / "models" / "rtmlib"))
sys.path.insert(0, str(ML / "scripts"))
sys.path.insert(0, str(ML.parent / "backend"))
os.environ.setdefault("SECRET_KEY", "live-demo-local-only-not-a-deployment-secret")

from temporal_features import WIN, frame_feats, resample  # noqa: E402

RATIOS: dict[str, float | None] = {"Native": None, "16:9": 16 / 9, "4:3": 4 / 3, "3:4": 3 / 4,
                                    "9:16": 9 / 16, "1:1": 1.0, "21:9": 21 / 9}
POSE_ENGINES = ["MediaPipe Lite", "MediaPipe Full", "MediaPipe Heavy", "RTMO-s", "RTMPose-s", "RTMPose-m"]
# COCO objects worth showing per sport (person always shown).
SPORT_OBJECTS = {
    "table_tennis": {"dining table", "sports ball", "tennis racket"},
    "badminton": {"tennis racket", "sports ball"},
    "boxing": set(),
    "gym": {"bench", "sports ball"},
    "calisthenics": {"bench"},
    "home_workouts": {"chair", "couch", "bench"},
    "stretching": {"chair", "bench"},
    "mobility_training": {"chair", "bench"},
    "rehabilitation": {"chair", "bench", "bed"},
}
COCO_TO_MP = {0: 0, 1: 2, 2: 5, 3: 7, 4: 8, 5: 11, 6: 12, 7: 13, 8: 14, 9: 15, 10: 16,
              11: 23, 12: 24, 13: 25, 14: 26, 15: 27, 16: 28}
MP_EDGES = [(11, 12), (11, 13), (13, 15), (12, 14), (14, 16), (11, 23), (12, 24), (23, 24),
            (23, 25), (25, 27), (24, 26), (26, 28), (27, 31), (28, 32), (27, 29), (28, 30)]
ANGLES = {"L elbow": (11, 13, 15), "R elbow": (12, 14, 16), "L knee": (23, 25, 27),
          "R knee": (24, 26, 28), "L hip": (11, 23, 25), "R hip": (12, 24, 26),
          "L shoulder": (13, 11, 23), "R shoulder": (14, 12, 24)}


def crop_to_ratio(frame: np.ndarray, ratio: float | None) -> np.ndarray:
    if ratio is None:
        return frame
    h, w = frame.shape[:2]
    if w / h > ratio:
        nw = int(h * ratio); x = (w - nw) // 2
        return frame[:, x:x + nw]
    nh = int(w / ratio); y = (h - nh) // 2
    return frame[y:y + nh]


def angle_px(a, b, c) -> float:
    """Angle at b in degrees, from pixel coordinates (aspect-correct)."""
    u = np.subtract(a, b); v = np.subtract(c, b)
    d = np.linalg.norm(u) * np.linalg.norm(v)
    return float(math.degrees(math.acos(np.clip(np.dot(u, v) / d, -1, 1)))) if d > 1e-6 else float("nan")


def to_analyzer_landmarks(px: np.ndarray, vis: np.ndarray, w: int, h: int) -> list[dict[str, float]]:
    """Pixel landmarks -> analyzer dicts with x and y in the SAME unit (divided by max(w, h)).

    The backend analyzers compute 2D angles from x/y directly; MediaPipe's native x/W, y/H
    normalisation stretches angles on any non-square frame. Dividing both axes by one
    scale keeps every angle exact while keeping values in [0, 1].
    """
    s = float(max(w, h))
    return [{"x": float(px[i, 0] / s), "y": float(px[i, 1] / s), "z": 0.0, "visibility": float(vis[i])}
            for i in range(33)]


@dataclass
class FrameResult:
    frame: np.ndarray
    detections: list[dict[str, Any]] = field(default_factory=list)
    athlete_id: int | None = None
    pose_px: np.ndarray | None = None
    pose_vis: np.ndarray | None = None
    angles: dict[str, float] = field(default_factory=dict)
    analysis: dict[str, Any] | None = None
    scene: dict[str, float] = field(default_factory=dict)
    exercise: list[tuple[str, float]] = field(default_factory=list)
    timings_ms: dict[str, float] = field(default_factory=dict)
    note: str = ""


class PoseBackend:
    def __init__(self, name: str):
        self.name = name
        self.kind = "mediapipe" if name.startswith("MediaPipe") else "rtmlib"
        self.t0 = time.monotonic()
        if self.kind == "mediapipe":
            from mediapipe.tasks.python import BaseOptions, vision
            variant = name.split()[1].lower()
            self.lm = vision.PoseLandmarker.create_from_options(vision.PoseLandmarkerOptions(
                base_options=BaseOptions(model_asset_path=str(ML / "models" / f"pose_landmarker_{variant}.task")),
                running_mode=vision.RunningMode.VIDEO, num_poses=2,
                min_pose_detection_confidence=0.5, min_tracking_confidence=0.5))
        else:
            import rtmlib
            providers = "cuda" if _has_cuda() else "cpu"
            if name == "RTMO-s":
                self.model = rtmlib.Body(pose="rtmo", mode="lightweight", backend="onnxruntime", device=providers)
            else:
                self.model = rtmlib.Body(mode="lightweight" if name == "RTMPose-s" else "balanced",
                                         backend="onnxruntime", device=providers)

    def __call__(self, frame_bgr: np.ndarray):
        """Return list of (pixel 33x2, visibility 33, world 33x4 or None) per person."""
        h, w = frame_bgr.shape[:2]
        if self.kind == "mediapipe":
            import mediapipe as mp
            ts = int((time.monotonic() - self.t0) * 1000)
            r = self.lm.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB,
                                                  data=cv2.cvtColor(frame_bgr, cv2.COLOR_BGR2RGB)), ts)
            out = []
            for i, pl in enumerate(r.pose_landmarks):
                px = np.array([[p.x * w, p.y * h] for p in pl], np.float32)
                vis = np.array([p.visibility for p in pl], np.float32)
                wl = np.array([[p.x, p.y, p.z, q.visibility] for p, q in zip(r.pose_world_landmarks[i], pl)], np.float32)
                out.append((px, vis, wl))
            return out
        kps, scores = self.model(frame_bgr)
        out = []
        for k, s in zip(kps, scores):
            px = np.zeros((33, 2), np.float32); vis = np.zeros(33, np.float32)
            for c, m in COCO_TO_MP.items():
                px[m] = k[c]; vis[m] = min(1.0, float(s[c]) / 0.6)  # RTM SimCC scores ~0.3-1.0
            out.append((px, vis, None))
        return out


def _has_cuda() -> bool:
    try:
        import onnxruntime as ort
        return "CUDAExecutionProvider" in ort.get_available_providers()
    except Exception:
        return False


def _ort_session(path: Path):
    import onnxruntime as ort
    avail = ort.get_available_providers()
    prov = [p for p in ("CUDAExecutionProvider", "CoreMLExecutionProvider") if p in avail] + ["CPUExecutionProvider"]
    return ort.InferenceSession(str(path), providers=prov)


class Engine:
    def __init__(self, sport: str = "table_tennis", skill: str | None = None, pose: str = "MediaPipe Lite",
                 ratio: str = "Native", level: str = "intermediate", hand: str = "right"):
        import supervision as sv
        from mediapipe.tasks.python import BaseOptions, vision
        from app.pose_engine.analyzer_factory import AnalyzerFactory
        self.sv = sv
        self.factory = AnalyzerFactory
        self.detector = vision.ObjectDetector.create_from_options(vision.ObjectDetectorOptions(
            base_options=BaseOptions(model_asset_path=str(ML / "models" / "efficientdet_lite2.tflite")),
            score_threshold=0.35, max_results=15))
        from trackers import ByteTrackTracker
        self.tracker = ByteTrackTracker(frame_rate=10, track_activation_threshold=0.35,
                                        high_conf_det_threshold=0.5, minimum_consecutive_frames=2)
        self.scene = None; self.scene_classes: list[str] = []
        sp = ML / "models" / "scene_mnv3.onnx"; meta = ML / "reports" / "scene_finetune.json"
        if sp.exists() and meta.exists():
            self.scene = _ort_session(sp); self.scene_classes = json.load(open(meta))["classes"]
        self.tcn = None; self.tcn_meta = None
        tp = ML / "models" / "exercise_tcn.onnx"; tm = ML / "models" / "exercise_tcn_norm.json"
        if tp.exists() and tm.exists():
            self.tcn = _ort_session(tp); self.tcn_meta = json.load(open(tm))
        self.world_buf: deque = deque(maxlen=96)
        self.level, self.hand = level, hand
        self.pose = PoseBackend(pose)
        self.ratio = ratio
        self.set_sport(sport, skill)
        self._last_scene = 0.0; self._scene_cache: dict[str, float] = {}
        self._last_analysis = 0.0; self._analysis_cache = None
        self.athlete_id: int | None = None
        # Object detection is the slowest stage (~25-35 ms on CPU); run it every Nth frame and
        # reuse the tracked boxes in between. Pose runs on every frame.
        self.detect_every = 3
        self._frame_i = 0; self._tracked = None

    # ---- configuration -------------------------------------------------
    def set_sport(self, sport: str, skill: str | None = None):
        self.sport = sport
        self.analyzer = self.factory.get_analyzer(sport)
        self.skills = self.analyzer.get_supported_skills()
        self.skill = skill if skill in self.skills else (self.skills[0] if self.skills else "")
        self.tracker.reset(); self.athlete_id = None; self.world_buf.clear(); self._analysis_cache = None
        self._tracked = None

    def set_pose(self, name: str):
        if name != self.pose.name:
            self.pose = PoseBackend(name); self.world_buf.clear()

    # ---- per-frame -----------------------------------------------------
    def process(self, frame_bgr: np.ndarray) -> FrameResult:
        import mediapipe as mp
        sv = self.sv
        t = {}
        frame = np.ascontiguousarray(crop_to_ratio(frame_bgr, RATIOS[self.ratio]))
        h, w = frame.shape[:2]
        res = FrameResult(frame=frame)

        if self._tracked is None or self._frame_i % self.detect_every == 0 \
                or self._tracked_shape != (h, w):
            t0 = time.perf_counter()
            det = self.detector.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)))
            wanted = {"person"} | SPORT_OBJECTS.get(self.sport, set())
            boxes, confs, names = [], [], []
            for d in det.detections:
                c = d.categories[0]
                if c.category_name in wanted:
                    b = d.bounding_box
                    boxes.append([b.origin_x, b.origin_y, b.origin_x + b.width, b.origin_y + b.height])
                    confs.append(c.score); names.append(c.category_name)
            class_list = sorted(wanted)
            dets = sv.Detections(xyxy=np.array(boxes, np.float32).reshape(-1, 4), confidence=np.array(confs, np.float32),
                                 class_id=np.array([class_list.index(n) for n in names], int))
            dets.data["class_name"] = np.array(names)
            tracked = self.tracker.update(dets)
            if tracked.tracker_id is not None and len(tracked):
                tracked = tracked[tracked.tracker_id >= 0]  # drop not-yet-confirmed tracks
            t["detect+track"] = (time.perf_counter() - t0) * 1000
            self._tracked = tracked; self._tracked_shape = (h, w)
        tracked = self._tracked
        self._frame_i += 1

        t0 = time.perf_counter()
        people = self.pose(frame)
        t["pose"] = (time.perf_counter() - t0) * 1000

        # Athlete: keep the same track ID while it exists, else the largest tracked person.
        persons = [(int(tid), xyxy) for xyxy, tid, cn in zip(tracked.xyxy, tracked.tracker_id, tracked.data.get("class_name", []))
                   if cn == "person"]
        ids = {p[0] for p in persons}
        if self.athlete_id not in ids and persons:
            self.athlete_id = max(persons, key=lambda p: (p[1][2] - p[1][0]) * (p[1][3] - p[1][1]))[0]
        res.athlete_id = self.athlete_id if persons else None
        for xyxy, tid, cn, cf in zip(tracked.xyxy, tracked.tracker_id, tracked.data.get("class_name", []), tracked.confidence):
            res.detections.append({"id": int(tid), "class": str(cn), "conf": float(cf), "xyxy": xyxy.tolist(),
                                   "athlete": int(tid) == res.athlete_id})

        chosen = None
        if people:
            if res.athlete_id is not None:
                box = next(p[1] for p in persons if p[0] == res.athlete_id)
                cx, cy = (box[0] + box[2]) / 2, (box[1] + box[3]) / 2
                chosen = min(people, key=lambda p: np.hypot(*(p[0][p[1] > 0.3].mean(0) - [cx, cy])) if (p[1] > 0.3).any() else 1e9)
            else:
                chosen = max(people, key=lambda p: float(p[1].mean()))
        if chosen is not None:
            px, vis, world = chosen
            res.pose_px, res.pose_vis = px, vis
            for name, (a, b, c) in ANGLES.items():
                if min(vis[a], vis[b], vis[c]) > 0.5:
                    res.angles[name] = angle_px(px[a], px[b], px[c])
            if world is not None:
                self.world_buf.append(world)
            now = time.monotonic()
            if now - self._last_analysis > 0.1:  # analyzers at ~10 Hz like the web client
                t0 = time.perf_counter()
                try:
                    self._analysis_cache = self.analyzer.analyze_frame_full(
                        to_analyzer_landmarks(px, vis, w, h), self.skill, self.level, self.hand)
                except Exception as e:  # surface analyzer bugs in the UI instead of crashing
                    self._analysis_cache = {"feedback": [f"Analyzer error: {type(e).__name__}: {e}"]}
                t["analyzer"] = (time.perf_counter() - t0) * 1000
                self._last_analysis = now
        else:
            res.note = "No athlete pose in frame"
        res.analysis = self._analysis_cache if chosen is not None else None

        if self.scene is not None and time.monotonic() - self._last_scene > 0.5:
            t0 = time.perf_counter(); self._scene_cache = self._run_scene(frame); self._last_scene = time.monotonic()
            t["scene"] = (time.perf_counter() - t0) * 1000
        res.scene = self._scene_cache

        if self.tcn is not None and len(self.world_buf) >= 16:
            t0 = time.perf_counter(); res.exercise = self._run_tcn(); t["exercise"] = (time.perf_counter() - t0) * 1000
        res.timings_ms = t
        return res

    def _run_scene(self, frame: np.ndarray) -> dict[str, float]:
        S = 224; h, w = frame.shape[:2]; s = S / max(h, w)
        im = cv2.resize(cv2.cvtColor(frame, cv2.COLOR_BGR2RGB), (max(1, int(w * s)), max(1, int(h * s))))
        pad = np.zeros((S, S, 3), np.uint8); y0 = (S - im.shape[0]) // 2; x0 = (S - im.shape[1]) // 2
        pad[y0:y0 + im.shape[0], x0:x0 + im.shape[1]] = im
        x = ((pad.astype(np.float32) / 255 - [0.485, 0.456, 0.406]) / [0.229, 0.224, 0.225]).transpose(2, 0, 1)[None].astype(np.float32)
        logits = self.scene.run(None, {"image": x})[0][0]
        idx = [i for i, c in enumerate(self.scene_classes) if c.startswith(self.sport + "__")]
        if not idx:
            return {}
        z = logits[idx] - logits[idx].max(); p = np.exp(z) / np.exp(z).sum()
        return {self.scene_classes[i].split("__")[1]: float(v) for i, v in zip(idx, p)}

    def _run_tcn(self) -> list[tuple[str, float]]:
        m = self.tcn_meta
        f = resample(frame_feats(np.stack(list(self.world_buf)[-64:])), m["win"])
        x = ((f - np.array(m["mu"], np.float32)) / np.array(m["sd"], np.float32))[None].astype(np.float32)
        logits = self.tcn.run(None, {"window": x})[0][0]
        p = np.exp(logits - logits.max()); p /= p.sum()
        top = np.argsort(-p)[:3]
        return [(m["classes"][i], float(p[i])) for i in top]


def draw(res: FrameResult, show_boxes=True, show_pose=True, show_angles=True) -> np.ndarray:
    """Traffic-camera style overlay: tracked boxes with IDs, athlete highlighted, skeleton + angles."""
    img = res.frame.copy()
    h, w = img.shape[:2]; th = max(1, int(round(min(h, w) / 360)))
    if show_boxes:
        for d in res.detections:
            x1, y1, x2, y2 = map(int, d["xyxy"])
            col = (0, 200, 255) if d["athlete"] else ((60, 220, 60) if d["class"] == "person" else (255, 160, 40))
            cv2.rectangle(img, (x1, y1), (x2, y2), col, 2 * th)
            label = f"#{d['id']} {'ATHLETE' if d['athlete'] else d['class']} {d['conf']:.2f}"
            (tw, tht), _ = cv2.getTextSize(label, cv2.FONT_HERSHEY_SIMPLEX, 0.5 * th, th)
            cv2.rectangle(img, (x1, max(0, y1 - tht - 8)), (x1 + tw + 6, y1), col, -1)
            cv2.putText(img, label, (x1 + 3, y1 - 5), cv2.FONT_HERSHEY_SIMPLEX, 0.5 * th, (0, 0, 0), th, cv2.LINE_AA)
    if show_pose and res.pose_px is not None:
        px, vis = res.pose_px, res.pose_vis
        for a, b in MP_EDGES:
            if vis[a] > 0.5 and vis[b] > 0.5:
                cv2.line(img, tuple(map(int, px[a])), tuple(map(int, px[b])), (255, 255, 255), 2 * th, cv2.LINE_AA)
        for i in range(11, 33):
            if vis[i] > 0.5:
                cv2.circle(img, tuple(map(int, px[i])), 3 * th, (0, 140, 255), -1, cv2.LINE_AA)
        if show_angles:
            for name, (a, b, c) in ANGLES.items():
                if name in res.angles:
                    p = tuple(map(int, px[b] + [6, -6]))
                    cv2.putText(img, f"{res.angles[name]:.0f}", p, cv2.FONT_HERSHEY_SIMPLEX, 0.5 * th, (0, 0, 0), 3 * th, cv2.LINE_AA)
                    cv2.putText(img, f"{res.angles[name]:.0f}", p, cv2.FONT_HERSHEY_SIMPLEX, 0.5 * th, (255, 255, 0), th, cv2.LINE_AA)
    return img
