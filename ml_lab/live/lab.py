"""PocketCoach Live Lab — desktop test bench for the vision pipeline.

Run from fkcci/ml_lab:
    .venv/bin/python live/lab.py                # default webcam
    .venv/bin/python live/lab.py --source 1     # another camera
    .venv/bin/python live/lab.py --source clip.mp4

Pick the sport and skill so the models use that context: object classes, scene classes and the
backend analyzer all follow the selection. Switch the webcam ratio live to check that angles,
feedback and scores stay the same at 16:9, 4:3, 3:4, 9:16, 1:1 and 21:9.
"""
from __future__ import annotations

import argparse
import sys
import time
from pathlib import Path

import cv2
import numpy as np
from PySide6.QtCore import QObject, Qt, QThread, Signal, Slot  # noqa: F401
from PySide6.QtGui import QFont, QImage, QPixmap
from PySide6.QtWidgets import (QApplication, QCheckBox, QComboBox, QFileDialog, QFormLayout, QGroupBox,
                               QHBoxLayout, QLabel, QListWidget, QMainWindow, QProgressBar, QPushButton,
                               QSizePolicy, QVBoxLayout, QWidget)

sys.path.insert(0, str(Path(__file__).resolve().parent))
from engine import POSE_ENGINES, RATIOS, Engine, draw  # noqa: E402

from app.sports_registry import ACTIVE_CATEGORIES  # noqa: E402  (backend package, path set by engine)


class Worker(QObject):
    frame_ready = Signal(QImage, dict)
    status = Signal(str)

    def __init__(self, source):
        super().__init__()
        self.source = source
        self.running = True
        self.engine: Engine | None = None
        self.pending: dict = {}
        self.overlay = {"show_boxes": True, "show_pose": True, "show_angles": True}

    @Slot()
    def run(self):
        self.status.emit("Loading models…")
        self.engine = Engine()
        src = int(self.source) if str(self.source).isdigit() else str(self.source)
        cap = cv2.VideoCapture(src)
        if isinstance(src, int):
            cap.set(cv2.CAP_PROP_FRAME_WIDTH, 1280); cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 720)
        if not cap.isOpened():
            self.status.emit(f"Could not open source {self.source!r}. On macOS allow camera access for your terminal "
                             "(System Settings > Privacy & Security > Camera).")
            return
        self.status.emit("Running")
        fps = 0.0; last = time.perf_counter()
        while self.running:
            ok, frame = cap.read()
            if not ok:
                if isinstance(src, str):  # loop video files
                    cap.set(cv2.CAP_PROP_POS_FRAMES, 0); continue
                self.status.emit("Camera stopped delivering frames"); break
            if isinstance(src, int):
                frame = cv2.flip(frame, 1)  # mirror like the web client
            self._apply_pending()
            res = self.engine.process(frame)
            img = draw(res, **self.overlay)
            now = time.perf_counter(); fps = 0.9 * fps + 0.1 / max(now - last, 1e-6); last = now
            rgb = cv2.cvtColor(img, cv2.COLOR_BGR2RGB)
            qimg = QImage(rgb.data, rgb.shape[1], rgb.shape[0], rgb.strides[0], QImage.Format_RGB888).copy()
            self.frame_ready.emit(qimg, {
                "fps": fps, "size": f"{img.shape[1]}x{img.shape[0]}", "timings": res.timings_ms,
                "detections": res.detections, "angles": res.angles, "analysis": res.analysis,
                "scene": res.scene, "exercise": res.exercise, "note": res.note, "skills": self.engine.skills,
                "skill": self.engine.skill})
        cap.release()

    def _apply_pending(self):
        p, self.pending = self.pending, {}
        e = self.engine
        if e is None:
            return
        if "sport" in p:
            e.set_sport(p["sport"], p.get("skill"))
        elif "skill" in p:
            e.skill = p["skill"]
        if "pose" in p:
            self.status.emit(f"Loading {p['pose']}… (first use downloads the model)")
            e.set_pose(p["pose"]); self.status.emit("Running")
        if "ratio" in p:
            e.ratio = p["ratio"]
        if "level" in p:
            e.level = p["level"]
        if "hand" in p:
            e.hand = p["hand"]


class Window(QMainWindow):
    def __init__(self, source):
        super().__init__()
        self.setWindowTitle("PocketCoach Live Lab")
        self.resize(1440, 860)
        self.video = QLabel("Starting…"); self.video.setAlignment(Qt.AlignCenter)
        self.video.setSizePolicy(QSizePolicy.Ignored, QSizePolicy.Ignored)
        self.video.setStyleSheet("background:#0e1116;color:#9aa4b2;")

        self.sport = QComboBox()
        for key, meta in ACTIVE_CATEGORIES.items():
            self.sport.addItem(f"{meta['icon']}  {meta['name']}", key)
        self.sport.setCurrentIndex(list(ACTIVE_CATEGORIES).index("table_tennis"))
        self.skill = QComboBox()
        self.pose = QComboBox(); self.pose.addItems(POSE_ENGINES)
        self.ratio = QComboBox(); self.ratio.addItems(list(RATIOS))
        self.level = QComboBox(); self.level.addItems(["beginner", "intermediate", "advanced"]); self.level.setCurrentIndex(1)
        self.hand = QComboBox(); self.hand.addItems(["right", "left"])
        self.open_btn = QPushButton("Open video file…")
        checks = QHBoxLayout()
        self.cb = {}
        for key, label in (("show_boxes", "Boxes"), ("show_pose", "Skeleton"), ("show_angles", "Angles")):
            c = QCheckBox(label); c.setChecked(True); checks.addWidget(c); self.cb[key] = c

        form = QFormLayout()
        form.addRow("Sport", self.sport); form.addRow("Skill", self.skill); form.addRow("Pose model", self.pose)
        form.addRow("Webcam ratio", self.ratio); form.addRow("Level", self.level); form.addRow("Dominant hand", self.hand)
        setup = QGroupBox("Context"); v = QVBoxLayout(setup); v.addLayout(form); v.addLayout(checks); v.addWidget(self.open_btn)

        mono = QFont("Menlo", 11)
        self.stats = QLabel("–"); self.stats.setFont(mono)
        self.scene_bars: dict[str, QProgressBar] = {}
        self.scene_box = QGroupBox("Scene (selected sport only)"); self.scene_layout = QFormLayout(self.scene_box)
        self.exercise = QLabel("–"); self.exercise.setFont(mono)
        self.score = QLabel("–"); self.score.setFont(QFont("Menlo", 20, QFont.Bold))
        self.feedback = QListWidget(); self.angles = QLabel("–"); self.angles.setFont(mono)
        self.objects = QListWidget(); self.objects.setMaximumHeight(130)

        side = QVBoxLayout()
        side.addWidget(setup)
        for title, w in (("Performance", self.stats), ("Technique score", self.score)):
            g = QGroupBox(title); QVBoxLayout(g).addWidget(w); side.addWidget(g)
        side.addWidget(self.scene_box)
        for title, w in (("Exercise recognition (temporal model)", self.exercise), ("Feedback (backend analyzer)", self.feedback),
                         ("Joint angles (aspect-correct)", self.angles), ("Tracked objects", self.objects)):
            g = QGroupBox(title); QVBoxLayout(g).addWidget(w); side.addWidget(g)
        panel = QWidget(); panel.setLayout(side); panel.setFixedWidth(420)
        root = QWidget(); h = QHBoxLayout(root); h.addWidget(self.video, 1); h.addWidget(panel)
        self.setCentralWidget(root)
        self.statusBar().showMessage("Starting…")

        self.thread = QThread(); self.worker = Worker(source); self.worker.moveToThread(self.thread)
        self.thread.started.connect(self.worker.run)
        self.worker.frame_ready.connect(self.on_frame); self.worker.status.connect(self.statusBar().showMessage)
        self.sport.currentIndexChanged.connect(lambda _: self._queue(sport=self.sport.currentData()))
        self.skill.activated.connect(lambda _: self._queue(skill=self.skill.currentText()))
        self.pose.currentTextChanged.connect(lambda t: self._queue(pose=t))
        self.ratio.currentTextChanged.connect(lambda t: self._queue(ratio=t))
        self.level.currentTextChanged.connect(lambda t: self._queue(level=t))
        self.hand.currentTextChanged.connect(lambda t: self._queue(hand=t))
        for k, c in self.cb.items():
            c.toggled.connect(lambda on, k=k: self.worker.overlay.__setitem__(k, on))
        self.open_btn.clicked.connect(self.open_file)
        self._skills_shown: list[str] = []
        self.thread.start()

    def _queue(self, **kw):
        self.worker.pending.update(kw)

    def open_file(self):
        path, _ = QFileDialog.getOpenFileName(self, "Open video", "", "Video (*.mp4 *.mov *.avi *.mkv)")
        if path:
            self.restart(path)

    def restart(self, source):
        self.worker.running = False; self.thread.quit(); self.thread.wait(3000)
        self.thread = QThread(); self.worker = Worker(source); self.worker.moveToThread(self.thread)
        self.thread.started.connect(self.worker.run)
        self.worker.frame_ready.connect(self.on_frame); self.worker.status.connect(self.statusBar().showMessage)
        self._queue(sport=self.sport.currentData(), pose=self.pose.currentText(), ratio=self.ratio.currentText())
        self.thread.start()

    @Slot(QImage, dict)
    def on_frame(self, img: QImage, info: dict):
        self.video.setPixmap(QPixmap.fromImage(img).scaled(self.video.size(), Qt.KeepAspectRatio, Qt.SmoothTransformation))
        if info["skills"] != self._skills_shown:
            self._skills_shown = list(info["skills"])
            self.skill.blockSignals(True); self.skill.clear(); self.skill.addItems(self._skills_shown)
            self.skill.setCurrentText(info["skill"]); self.skill.blockSignals(False)
        t = info["timings"]
        self.stats.setText(f"{info['fps']:5.1f} FPS   frame {info['size']}\n" +
                           "  ".join(f"{k} {v:.1f}ms" for k, v in t.items()))
        a = info["analysis"] or {}
        score = a.get("technique_accuracy", a.get("score"))
        status = (a.get("evaluation_status") or info["note"] or "").replace("_", " ")
        self.score.setText(f"{score:.0f} / 100   {status}" if isinstance(score, (int, float)) else (status or "–"))
        self.feedback.clear(); self.feedback.addItems([str(x) for x in a.get("feedback", [])] or ["–"])
        self.angles.setText("\n".join(f"{k:<11}{v:6.1f}°" for k, v in info["angles"].items()) or "–")
        for k, p in info["scene"].items():
            if k not in self.scene_bars:
                bar = QProgressBar(); bar.setRange(0, 100); self.scene_bars[k] = bar
                self.scene_layout.addRow(k.replace("_", " "), bar)
            self.scene_bars[k].setValue(int(p * 100))
        for k, bar in self.scene_bars.items():
            bar.setVisible(k in info["scene"]) if info["scene"] else None
        if not info["scene"]:
            for bar in self.scene_bars.values():
                bar.setValue(0)
            self.scene_box.setTitle("Scene: no model for this sport yet (trained: badminton, boxing, table tennis)")
        else:
            self.scene_box.setTitle("Scene (selected sport only)")
        if info["exercise"]:
            self.exercise.setText("\n".join(f"{n:<16}{p*100:5.1f}%" for n, p in info["exercise"]))
        elif not self.pose.currentText().startswith("MediaPipe"):
            self.exercise.setText("needs a MediaPipe pose model\n(trained on 3D world landmarks)")
        else:
            self.exercise.setText("collecting frames…")
        self.objects.clear()
        self.objects.addItems([f"#{d['id']:<3} {'ATHLETE' if d['athlete'] else d['class']:<14} {d['conf']:.2f}" for d in info["detections"]])

    def closeEvent(self, e):
        self.worker.running = False; self.thread.quit(); self.thread.wait(3000)
        super().closeEvent(e)


def main():
    ap = argparse.ArgumentParser(description="PocketCoach Live Lab")
    ap.add_argument("--source", default="0", help="camera index or video file path")
    ap.add_argument("--sport", default="table_tennis", help="initial sport key, e.g. gym, boxing")
    ap.add_argument("--pose", default="MediaPipe Lite", choices=POSE_ENGINES)
    ap.add_argument("--screenshot", help="save a window screenshot to this path after --after seconds, then quit")
    ap.add_argument("--after", type=float, default=8.0)
    a = ap.parse_args()
    app = QApplication(sys.argv)
    w = Window(a.source)
    w.sport.setCurrentIndex(max(0, w.sport.findData(a.sport))); w.pose.setCurrentText(a.pose)
    w.show()
    if a.screenshot:
        from PySide6.QtCore import QTimer
        QTimer.singleShot(int(a.after * 1000), lambda: (w.grab().save(a.screenshot), w.close()))
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
