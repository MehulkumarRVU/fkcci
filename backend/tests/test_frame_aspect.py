"""Joint angles and feedback must not depend on the webcam's frame shape.

MediaPipe normalises x by frame width and y by frame height, so on any non-square frame
an angle computed straight from (x, y) is stretched. Clients send frame_width and
frame_height; the server converts landmarks to one unit (the frame's longer side) first.
"""
import math
import os
import sys

import pytest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from fastapi.testclient import TestClient  # noqa: E402

from app.pose_engine.shared.aspect import to_frame_units  # noqa: E402
from main import app  # noqa: E402

FRAMES = {"16:9": (1280, 720), "4:3": (640, 480), "3:4": (480, 640), "9:16": (720, 1280), "1:1": (720, 720)}


def physical_pose():
    """Standing boxer, metres-ish, x right / y down. Left elbow exactly 90 deg, right elbow 135 deg (outside even the beginner range 50-120)."""
    p = {i: (0.0, -0.7) for i in range(11)}
    p.update({11: (-0.2, -0.5), 12: (0.2, -0.5), 23: (-0.12, 0.05), 24: (0.12, 0.05),
              25: (-0.15, 0.45), 26: (0.15, 0.45), 27: (-0.15, 0.85), 28: (0.15, 0.85),
              29: (-0.17, 0.9), 30: (0.17, 0.9), 31: (-0.1, 0.92), 32: (0.1, 0.92)})
    p[13] = (-0.2, -0.2)                      # left elbow straight below shoulder
    p[15] = (-0.2 + 0.3, -0.2)                # left wrist straight out -> 90 deg at elbow
    p[14] = (0.2, -0.2)
    a = math.radians(135)                      # right wrist at 135 deg from the upper arm
    p[16] = (0.2 + 0.3 * math.sin(a), -0.2 - 0.3 * math.cos(a))
    for i in (17, 19, 21):
        p[i] = p[15]
    for i in (18, 20, 22):
        p[i] = p[16]
    return p


def squat_pose():
    """Same body with the left leg bent: thigh at 45 deg, knee angle 125 deg (near the 140 deg depth limit)."""
    p = physical_pose()
    hip = p[23]
    knee = (hip[0] + 0.4 * math.cos(math.radians(135)), hip[1] + 0.4 * math.sin(math.radians(135)))
    shank = math.radians(-45 + 125)
    ankle = (knee[0] + 0.4 * math.cos(shank), knee[1] + 0.4 * math.sin(shank))
    p.update({25: knee, 27: ankle, 29: ankle, 31: ankle})
    return p


def render(width, height, pose=None):
    """Project a physical pose into a frame and normalise like MediaPipe (x/W, y/H)."""
    pose = pose or physical_pose()
    s = 0.4 * min(width, height)
    return [{"x": (width / 2 + x * s) / width, "y": (height / 2 + y * s) / height, "z": 0.0, "visibility": 0.99}
            for x, y in (pose[i] for i in range(33))]


class DummyUser:
    username = "testuser"
    id = 1


@pytest.fixture
def client():
    from app.routes.auth import get_current_athlete
    app.dependency_overrides[get_current_athlete] = lambda: DummyUser()
    try:
        yield TestClient(app)
    finally:
        app.dependency_overrides.pop(get_current_athlete, None)


def test_to_frame_units_landscape_keeps_x_and_scales_y():
    out = to_frame_units([{"x": 0.5, "y": 0.5, "z": 0.1, "visibility": 0.9}], 1280, 720)
    assert out[0]["x"] == pytest.approx(0.5)
    assert out[0]["y"] == pytest.approx(0.5 * 720 / 1280)
    assert out[0]["z"] == 0.1 and out[0]["visibility"] == 0.9


def test_to_frame_units_portrait_keeps_y_and_scales_x():
    out = to_frame_units([{"x": 0.5, "y": 0.5, "z": 0.0, "visibility": 1.0}], 720, 1280)
    assert out[0]["x"] == pytest.approx(0.5 * 720 / 1280)
    assert out[0]["y"] == pytest.approx(0.5)


def test_to_frame_units_without_frame_size_returns_landmarks_unchanged():
    lm = [{"x": 0.25, "y": 0.75, "z": 0.0, "visibility": 1.0}]
    assert to_frame_units(lm, None, None) == lm


@pytest.mark.parametrize("ratio", list(FRAMES))
def test_realtime_feedback_elbow_angles_are_exact_at_every_ratio(client, ratio):
    w, h = FRAMES[ratio]
    r = client.post("/api/analysis/realtime-feedback", json={
        "sport_type": "boxing", "skill_name": "Guard Position",
        "landmarks": render(w, h), "frame_width": w, "frame_height": h})
    assert r.status_code == 200, r.text
    angles = r.json()["joint_angles"]
    assert angles["left_elbow"] == pytest.approx(90.0, abs=0.01)
    assert angles["right_elbow"] == pytest.approx(135.0, abs=0.01)


def test_realtime_feedback_is_identical_across_ratios(client):
    results = []
    for w, h in FRAMES.values():
        r = client.post("/api/analysis/realtime-feedback", json={
            "sport_type": "boxing", "skill_name": "Guard Position",
            "landmarks": render(w, h), "frame_width": w, "frame_height": h})
        body = r.json()
        results.append((body["score"], tuple(body["feedback"])))
    assert len(set(results)) == 1, results


def test_realtime_squat_knee_angle_is_exact_at_every_ratio(client):
    for w, h in FRAMES.values():
        r = client.post("/api/analysis/realtime-feedback", json={
            "sport_type": "gym", "skill_name": "Squat Form",
            "landmarks": render(w, h, squat_pose()), "frame_width": w, "frame_height": h})
        assert r.json()["joint_angles"]["knee_flexion"] == pytest.approx(125.0, abs=0.01), (w, h)


def test_session_analysis_is_identical_across_ratios(client):
    scores = set()
    for w, h in FRAMES.values():
        r = client.post("/api/analysis/analyze", json={
            "sport_type": "boxing", "skill_name": "Guard Position", "frame_width": w, "frame_height": h,
            "pose_data": [{"landmarks": render(w, h), "timestamp": t * 0.1} for t in range(12)]})
        assert r.status_code == 200, r.text
        scores.add((r.json()["overall_score"], r.json()["technique_accuracy"]))
    assert len(scores) == 1, scores


@pytest.mark.parametrize("bad", [{"frame_width": 0, "frame_height": 720}, {"frame_width": 1280, "frame_height": -5},
                                 {"frame_width": 1280}])
def test_frame_size_must_be_positive_and_complete(client, bad):
    r = client.post("/api/analysis/realtime-feedback", json={
        "sport_type": "boxing", "skill_name": "Guard Position", "landmarks": render(1280, 720), **bad})
    assert r.status_code == 422
