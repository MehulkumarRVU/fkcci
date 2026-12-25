"""What /api/analysis/analyze may score, and that it scores the right thing."""
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from fastapi.testclient import TestClient
from sqlalchemy import text

from app.database import SessionLocal
from app.pose_engine.analyzer_factory import AnalyzerFactory
from app.routes import analysis
from main import app

client = TestClient(app)


def _login(username):
    client.post("/api/auth/signup", json={
        "email": f"{username}@example.com", "username": username, "password": "testpass123",
        "sport_type": "boxing", "skill_level": "beginner",
    })
    resp = client.post("/api/auth/login", data={"username": username, "password": "testpass123"})
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


def _create(headers, sport="boxing", skill="Jab"):
    body = {"sport_type": sport, "session_type": "drill", "skill_name": skill}
    resp = client.post("/api/sessions/", json=body, headers=headers)
    assert resp.status_code == 201, resp.text
    return resp.json()["id"]


def _pose(bent_arm=False):
    pose = [{"x": 0.5, "y": 0.2, "z": 0.0, "visibility": 0.9} for _ in range(33)]
    points = {11: (.45, .3), 12: (.55, .3), 13: (.40, .4), 14: (.60, .4), 15: (.45, .3), 16: (.55, .3),
              23: (.46, .55), 24: (.54, .55), 25: (.46, .7), 26: (.54, .7), 27: (.46, .85), 28: (.54, .85)}
    if bent_arm:
        points[16] = (.50, .38)
    for i, (x, y) in points.items():
        pose[i].update(x=x, y=y)
    return pose


def _analyze(headers, session_id=None, sport="boxing", skill="Jab", samples=None, **extra):
    samples = samples or [{"landmarks": _pose(), "timestamp": t * 0.5} for t in range(4)]
    return client.post("/api/analysis/analyze", headers=headers, json={
        "sport_type": sport, "skill_name": skill, "session_id": session_id, "pose_data": samples, **extra,
    })


def test_a_session_is_only_scored_for_its_own_skill():
    headers = _login("skill_mismatch_user")
    session_id = _create(headers, skill="Jab")
    assert _analyze(headers, session_id, skill="Hook").status_code == 400
    assert client.get(f"/api/sessions/{session_id}", headers=headers).json()["session_data"] is None
    assert _analyze(headers, session_id, skill="jab").status_code == 200


def test_a_session_completed_during_its_analysis_keeps_its_final_scores(monkeypatch):
    headers = _login("late_score_user")
    session_id = _create(headers)
    run = analysis._run_analysis

    def complete_meanwhile(request, athlete):
        result = run(request, athlete)
        done = client.put(f"/api/sessions/{session_id}", json={"is_completed": True}, headers=headers)
        assert done.status_code == 200
        return result

    monkeypatch.setattr(analysis, "_run_analysis", complete_meanwhile)
    assert _analyze(headers, session_id).status_code == 409
    assert client.get(f"/api/sessions/{session_id}", headers=headers).json()["performance_score"] is None


def test_skill_names_are_scored_the_same_in_any_letter_case():
    headers = _login("skill_case_user")
    samples = [{"landmarks": _pose(bent_arm=True), "timestamp": t * 0.5} for t in range(4)]
    scores = [
        _analyze(headers, sport="badminton", skill=skill, samples=samples).json()["technique_accuracy"]
        for skill in ("Smash", "smash", "Badminton Smash", "badminton smash")
    ]
    assert scores[0] < 100
    assert len(set(scores)) == 1


def test_each_sample_can_carry_its_own_frame_size():
    """A phone turned during the session: the size sent with the request is
    only the last one."""
    headers = _login("rotated_phone_user")
    pose = _pose()
    pose[14].update(x=0.75, y=0.40)  # elbow about 124 degrees in a tall frame, 82 in a wide one
    pose[16].update(x=0.70, y=0.60)
    plain = [{"landmarks": pose, "timestamp": t * 0.5} for t in range(4)]
    sized = [{**sample, "frame_width": 720, "frame_height": 1280} for sample in plain]
    ask = lambda samples, w, h: _analyze(
        headers, sport="badminton", skill="Smash", samples=samples, frame_width=w, frame_height=h).json()
    expected = ask(plain, 720, 1280)
    assert ask(sized, 1280, 720)["overall_score"] == expected["overall_score"]
    assert ask(plain, 1280, 720)["overall_score"] != expected["overall_score"]


def test_a_session_saved_earlier_without_a_duration_can_be_opened():
    headers = _login("null_duration_user")
    session_id = _create(headers)
    with SessionLocal() as db:
        db.execute(text("UPDATE sessions SET duration_minutes = NULL WHERE id = :id"), {"id": session_id})
        db.commit()
    assert client.get(f"/api/sessions/{session_id}", headers=headers).json()["duration_minutes"] == 0
    assert client.get("/api/sessions/", headers=headers).status_code == 200


def test_a_hidden_joint_does_not_count_as_a_rep():
    gym = AnalyzerFactory.get_analyzer("gym")
    standing = _pose()
    hidden = _pose()
    for i in (25, 27):
        hidden[i] = {"x": 0.0, "y": 0.0, "z": 0.0, "visibility": 0.0}
    squat = _pose()
    squat[25].update(x=0.36, y=0.68)

    def reps(frames):
        return gym.analyze_session(frames, "Squat Form")["detailed"]["estimated_reps"]

    assert reps([standing, hidden, standing]) == 0
    assert reps([standing, squat, standing]) == 1
    assert reps([standing, squat, hidden, standing]) == 1


def test_two_equal_joint_positions_do_not_count_as_a_rep():
    gym = AnalyzerFactory.get_analyzer("gym")
    collapsed = _pose()
    collapsed[25].update(x=collapsed[23]["x"], y=collapsed[23]["y"])
    result = gym.analyze_session([_pose(), collapsed, _pose()], "Squat Form")
    assert result["detailed"]["estimated_reps"] == 0


def test_a_standard_session_is_not_scored_with_an_adaptive_exercise():
    headers = _login("adaptive_mismatch_user")
    session_id = _create(headers, sport="gym", skill="Squat Form")
    adaptive = {"setup": "standing", "exercise": "standing_upper_body_reach", "camera_view": "front"}
    resp = _analyze(headers, session_id, sport="gym", skill="Squat Form", adaptive=adaptive)
    assert resp.status_code == 400
    assert "session" in resp.json()["detail"]


def test_scores_are_never_written_to_a_completed_row():
    headers = _login("stale_row_user")
    session_id = _create(headers)
    with SessionLocal() as db:
        stale = db.get(analysis.SessionModel, session_id)
        assert stale.is_completed is False
        db.commit()
        client.put(f"/api/sessions/{session_id}", json={"is_completed": True}, headers=headers)
        try:
            analysis._store_server_scores(db, stale, {"overall_score": 88.0})
        except analysis.HTTPException as refused:
            assert refused.status_code == 409
        else:
            raise AssertionError("a completed session accepted new scores")


def test_a_session_whose_completed_flag_was_cleared_earlier_can_be_opened():
    headers = _login("null_flag_user")
    session_id = _create(headers)
    with SessionLocal() as db:
        db.execute(text("UPDATE sessions SET is_completed = NULL WHERE id = :id"), {"id": session_id})
        db.commit()
    body = client.get(f"/api/sessions/{session_id}", headers=headers).json()
    assert body["is_completed"] is False


def test_deleting_a_session_takes_its_score_out_of_the_rating():
    headers = _login("delete_rating_user")
    ids = []
    for score in (80.0, 100.0):
        ids.append(_create(headers))
        with SessionLocal() as db:
            db.execute(text("UPDATE sessions SET performance_score = :s, session_data = '{\"server_scored\": true}' WHERE id = :id"), {"s": score, "id": ids[-1]})
            db.commit()
        client.put(f"/api/sessions/{ids[-1]}", json={"is_completed": True}, headers=headers)
    rating = lambda: client.get("/api/auth/me", headers=headers).json()["performance_rating"]
    assert rating() == 90
    assert client.delete(f"/api/sessions/{ids[1]}", headers=headers).status_code == 204
    assert rating() == 80
    client.delete(f"/api/sessions/{ids[0]}", headers=headers)
    assert rating() == 0


def test_a_clock_that_goes_backwards_does_not_crash_the_reaction_score():
    from app.pose_engine.shared.reaction import measure_state_transition_reaction

    assert measure_state_transition_reaction([90, 60, 90], [0.0, 3.0, 1.5]) == (None, "not_measured")
    assert measure_state_transition_reaction([90, 60, 90], [0.0, float("nan"), 1.5]) == (None, "not_measured")
