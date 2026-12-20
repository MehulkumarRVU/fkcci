"""Export parity test vectors: the Python analyzers are the source of truth for the phone app.

Writes mobile/test/fixtures/parity.json with frame cases (analyze_frame_full), session
cases (analyze_session) and body-unit cases, for every active category x skill x level x
hand, from seeded random poses (some joints occluded). The Dart engine must reproduce them.

    python ml_lab/scripts/export_parity_vectors.py
"""
import json
import math
import os
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))
os.environ.setdefault("SECRET_KEY", "parity-export")

from app.pose_engine.analyzer_factory import AnalyzerFactory  # noqa: E402
from app.pose_engine.shared.body_units import body_unit, torso_lean_degrees  # noqa: E402
from app.sports_registry import ACTIVE_CATEGORIES  # noqa: E402

OUT = ROOT / "mobile" / "test" / "fixtures" / "parity.json"
LEVELS = ["beginner", "intermediate", "advanced"]
HANDS = ["right", "left"]
FRAMES_PER_COMBO = 8
SESSIONS_PER_SKILL = 2
SESSION_LEN = 40

BASE = {0: (0.0, -0.75), 11: (-0.18, -0.5), 12: (0.18, -0.5), 13: (-0.33, -0.25), 14: (0.33, -0.25),
        15: (-0.28, -0.55), 16: (0.28, -0.55), 23: (-0.12, 0.05), 24: (0.12, 0.05),
        25: (-0.15, 0.45), 26: (0.15, 0.45), 27: (-0.15, 0.85), 28: (0.15, 0.85),
        29: (-0.17, 0.9), 30: (0.17, 0.9), 31: (-0.1, 0.92), 32: (0.1, 0.92)}


def base_pose():
    p = dict(BASE)
    for i in range(1, 11):
        p[i] = (p[0][0] + 0.02 * (i - 5), p[0][1] + 0.02)
    for i in (17, 19, 21):
        p[i] = p[15]
    for i in (18, 20, 22):
        p[i] = p[16]
    return p


def to_landmarks(pose, rng, occlude_p=0.05, scale=0.3, cx=0.5, cy=0.3):
    """Pose units -> frame units (longer side = 1), with visibility and a few occluded joints."""
    out = []
    for i in range(33):
        x, y = pose[i]
        vis = rng.uniform(0.6, 1.0)
        if rng.random() < occlude_p:
            vis = rng.uniform(0.0, 0.45)
        out.append([round(cx + x * scale, 6), round(cy + y * scale, 6), round(rng.uniform(-0.2, 0.2), 6), round(vis, 4)])
    return out


def jitter(pose, rng, amount):
    return {i: (x + rng.uniform(-amount, amount), y + rng.uniform(-amount, amount)) for i, (x, y) in pose.items()}


def as_dicts(lms):
    return [{"x": x, "y": y, "z": z, "visibility": v} for x, y, z, v in lms]


def clean(value):
    """JSON-safe copy: int keys -> str, floats kept."""
    if isinstance(value, dict):
        return {str(k): clean(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [clean(v) for v in value]
    if isinstance(value, float) and not math.isfinite(value):
        return None
    return value


def main():
    rng = random.Random(20261220)
    frames, sessions, units = [], [], []
    for sport in ACTIVE_CATEGORIES:
        analyzer = AnalyzerFactory.get_analyzer(sport)
        for skill in analyzer.get_supported_skills():
            for level in LEVELS:
                for hand in HANDS:
                    for k in range(FRAMES_PER_COMBO):
                        occl = 0.4 if k == FRAMES_PER_COMBO - 1 else 0.05   # one heavily occluded frame
                        lms = to_landmarks(jitter(base_pose(), rng, 0.25), rng, occlude_p=occl,
                                           scale=rng.uniform(0.15, 0.45), cx=rng.uniform(0.3, 0.7), cy=rng.uniform(0.2, 0.4))
                        expected = analyzer.analyze_frame_full(as_dicts(lms), skill, level, hand)
                        frames.append({"sport": sport, "skill": skill, "level": level, "hand": hand,
                                       "landmarks": lms, "expected": clean(expected)})
            for s in range(SESSIONS_PER_SKILL):
                level, hand = rng.choice(LEVELS), rng.choice(HANDS)
                start, scale = base_pose(), rng.uniform(0.2, 0.4)
                seq, ts = [], []
                for t in range(SESSION_LEN):
                    phase = math.sin(t / 3.0)
                    pose = dict(start)
                    # arms and knees move, so angles sweep across thresholds; plus noise
                    pose[15] = (start[15][0] - 0.25 * phase, start[15][1] + 0.3 * phase)
                    pose[16] = (start[16][0] + 0.25 * phase, start[16][1] + 0.3 * phase)
                    pose[25] = (start[25][0] - 0.2 * max(0.0, phase), start[25][1] - 0.15 * max(0.0, phase))
                    pose = jitter(pose, rng, 0.04)
                    occl = 0.6 if t in (5, 6) else 0.03   # brief step-out
                    seq.append(to_landmarks(pose, rng, occlude_p=occl, scale=scale))
                    ts.append(round(t * 0.5, 3))
                expected = analyzer.analyze_session([as_dicts(f) for f in seq], skill, level, hand, ts)
                sessions.append({"sport": sport, "skill": skill, "level": level, "hand": hand,
                                 "frames": seq, "timestamps": ts, "expected": clean(expected)})
    for _ in range(60):
        lms = to_landmarks(jitter(base_pose(), rng, 0.3), rng, occlude_p=0.08, scale=rng.uniform(0.1, 0.5))
        units.append({"landmarks": lms, "body_unit": body_unit(as_dicts(lms)),
                      "lean": torso_lean_degrees(as_dicts(lms))})
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps({"frames": frames, "sessions": sessions, "units": units}, ensure_ascii=False))
    print(f"frames={len(frames)} sessions={len(sessions)} units={len(units)} bytes={OUT.stat().st_size}")


if __name__ == "__main__":
    main()
