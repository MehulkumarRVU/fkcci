"""Feedback must not depend on how far the athlete stands from the camera.

Distance checks (stance, guard height, lean, hip rotation, head offset, knee/ankle level)
are measured in body units (torso length), so the same body gives the same result whether
it fills 30% or 85% of the frame, wherever it stands in the frame, at any frame shape.
"""
import math
import os
import random
import sys

import pytest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from app.pose_engine.analyzer_factory import AnalyzerFactory  # noqa: E402
from app.pose_engine.shared.aspect import to_frame_units  # noqa: E402
from app.pose_engine.shared.body_units import body_unit  # noqa: E402

# Median body proportions (measured on 672 athlete images): shoulder width 0.65 torso lengths.
BASE = {0: (0.0, -0.75), 11: (-0.18, -0.5), 12: (0.18, -0.5), 13: (-0.33, -0.25), 14: (0.33, -0.25),
        15: (-0.28, -0.55), 16: (0.28, -0.55), 23: (-0.12, 0.05), 24: (0.12, 0.05),
        25: (-0.15, 0.45), 26: (0.15, 0.45), 27: (-0.15, 0.85), 28: (0.15, 0.85),
        29: (-0.17, 0.9), 30: (0.17, 0.9), 31: (-0.1, 0.92), 32: (0.1, 0.92)}
BODY_SPAN = 1.67  # nose (-0.75) to toe (0.92) in pose units


def make_pose(rng=None, jitter=0.15, overrides=None):
    p = dict(BASE)
    for i in range(1, 11):
        p[i] = (p[0][0] + 0.02 * (i - 5), p[0][1] + 0.02)
    if rng:
        p = {i: (x + rng.uniform(-jitter, jitter), y + rng.uniform(-jitter, jitter)) for i, (x, y) in p.items()}
    if overrides:
        p.update(overrides)
    for i in (17, 19, 21):
        p[i] = p[15]
    for i in (18, 20, 22):
        p[i] = p[16]
    return p


def render(pose, width, height, fill=0.8, shift=(0.0, 0.0)):
    """Athlete's nose-to-toe height = fill x frame height; shift moves them in the frame."""
    s = fill * height / BODY_SPAN
    cx, cy = width / 2 + shift[0] * width, height / 2 + shift[1] * height
    raw = [{"x": (cx + pose[i][0] * s) / width, "y": (cy + pose[i][1] * s) / height, "z": 0.0, "visibility": 0.99}
           for i in range(33)]
    return to_frame_units(raw, width, height)


FRAMINGS = [((1280, 720), 0.8, (0, 0)), ((1280, 720), 0.45, (0.2, 0.1)), ((1280, 720), 0.3, (-0.25, 0.2)),
            ((720, 1280), 0.5, (0, 0)), ((640, 480), 0.65, (0.1, -0.05)), ((2560, 1080), 0.9, (0, 0))]
ALL_SPORTS = sorted(AnalyzerFactory._registry)


def test_body_unit_is_torso_length_for_an_upright_front_view():
    lm = render(make_pose(), 720, 720, fill=1.0)
    s = 720 / BODY_SPAN / 720
    torso = math.dist((0.0, -0.5), (0.0, 0.05)) * s
    assert body_unit(lm) == pytest.approx(torso, rel=1e-6)


def test_body_unit_uses_shoulder_width_when_torso_is_foreshortened():
    # Leaning toward the camera: shoulders drop close to the hips in 2D.
    pose = make_pose(overrides={11: (-0.18, -0.05), 12: (0.18, -0.05)})
    lm = render(pose, 720, 720, fill=1.0)
    s = 720 / BODY_SPAN / 720
    assert body_unit(lm) == pytest.approx(1.4 * 0.36 * s, rel=1e-6)


def test_body_unit_is_none_without_confident_torso():
    lm = render(make_pose(), 720, 720)
    lm[23]["visibility"] = 0.1
    assert body_unit(lm) is None


@pytest.mark.parametrize("sport", ALL_SPORTS)
def test_feedback_is_identical_at_any_distance_position_and_ratio(sport):
    analyzer = AnalyzerFactory.get_analyzer(sport)
    rng = random.Random(sport)
    for skill in analyzer.get_supported_skills():
        for _ in range(6):
            pose = make_pose(rng)
            outcomes = set()
            for (w, h), fill, shift in FRAMINGS:
                r = analyzer.analyze_frame_full(render(pose, w, h, fill, shift), skill, "intermediate", "right")
                outcomes.add((r.get("technique_accuracy"), r.get("balance_score"), tuple(r.get("feedback", []))))
            assert len(outcomes) == 1, (sport, skill, outcomes)


def lean(deg):
    """Torso leaning sideways by `deg` degrees around the mid-hip, everything above the hips moves with it."""
    a = math.radians(deg)
    hip = (0.0, 0.05)
    out = {}
    for i, (x, y) in BASE.items():
        if i in (23, 24, 25, 26, 27, 28, 29, 30, 31, 32):
            continue
        dx, dy = x - hip[0], y - hip[1]
        out[i] = (hip[0] + dx * math.cos(a) - dy * math.sin(a), hip[1] + dx * math.sin(a) + dy * math.cos(a))
    return make_pose(overrides=out)


def fitness_feedback(pose, fill=0.8):
    r = AnalyzerFactory.get_analyzer("stretching").analyze_frame_full(
        render(pose, 1280, 720, fill), "Basic Stretching Technique", "intermediate", "right")
    return r["feedback"]


@pytest.mark.parametrize("fill", [0.3, 0.8])
def test_upright_torso_passes_lean_check(fill):
    assert "✅ Good upright torso posture." in fitness_feedback(lean(10), fill)


@pytest.mark.parametrize("fill", [0.3, 0.8])
def test_strong_lean_fails_lean_check(fill):
    assert "⚠️ Adjust torso alignment to keep spine neutral." in fitness_feedback(lean(40), fill)


def cross_feedback(hip_half_width, fill):
    pose = make_pose(overrides={23: (-hip_half_width, 0.05), 24: (hip_half_width, 0.05)})
    r = AnalyzerFactory.get_analyzer("boxing").analyze_frame_full(
        render(pose, 1280, 720, fill), "Cross", "intermediate", "right")
    return r["feedback"]


@pytest.mark.parametrize("fill", [0.3, 0.8])
def test_square_hips_count_as_good_rotation_on_a_cross(fill):
    # torso ~0.55 units; hips 0.26 wide = 0.47 torso lengths, a typical square-on stance
    assert "✅ Good hip rotation." in cross_feedback(0.13, fill)


@pytest.mark.parametrize("fill", [0.3, 0.8])
def test_side_on_hips_ask_for_more_rotation_on_a_cross(fill):
    assert "⚠️ Rotate hips more for power." in cross_feedback(0.04, fill)
