import sys
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from fastapi.testclient import TestClient
from main import app
from app.database import SessionLocal
from app.models.session import Session as SessionModel

client = TestClient(app)


def _server_score(session_id, performance, technique=80.0, balance=80.0):
    """Give a session the scores /api/analysis/analyze would have stored.

    Scores can only come from the server's own analysis now, and the real
    analyzers need real pose data, so the tests write them straight to the
    database the way _store_server_scores does."""
    with SessionLocal() as db:
        session = db.get(SessionModel, session_id)
        session.performance_score = performance
        session.technique_accuracy = technique
        session.balance_score = balance
        session.session_data = {"evaluation_status": "reliable", "server_scored": True}
        db.commit()


def _new_session(headers):
    resp = client.post(
        "/api/sessions/",
        json={"sport_type": "boxing", "session_type": "drill", "skill_name": "Jab"},
        headers=headers,
    )
    assert resp.status_code == 201, resp.text
    return resp.json()["id"]


def _signup_and_login(username):
    client.post(
        "/api/auth/signup",
        json={
            "email": f"{username}@example.com",
            "username": username,
            "password": "testpass123",
            "sport_type": "boxing",
            "skill_level": "beginner",
        },
    )
    login_resp = client.post("/api/auth/login", data={"username": username, "password": "testpass123"})
    return login_resp.json()["access_token"]


def test_completing_a_session_in_one_put_updates_athlete_stats():
    """Regression test: session.is_completed was being set by the generic
    field-update loop BEFORE the `if session_update.is_completed and not
    session.is_completed` guard ran, so the guard always saw it as already
    True and total_sessions/performance_rating never updated on a real
    single-PUT completion (exactly how the frontend calls it)."""
    token = _signup_and_login("completion_test_user")
    headers = {"Authorization": f"Bearer {token}"}

    create_resp = client.post(
        "/api/sessions/",
        json={"sport_type": "boxing", "session_type": "drill", "skill_name": "Jab"},
        headers=headers,
    )
    assert create_resp.status_code == 201, create_resp.text
    session_id = create_resp.json()["id"]

    me_before = client.get("/api/auth/me", headers=headers).json()
    assert me_before["total_sessions"] == 0
    _server_score(session_id, 88.0)

    put_resp = client.put(
        f"/api/sessions/{session_id}",
        json={
            "end_time": "2026-01-01T12:00:00",
            "duration_minutes": 10,
            "is_completed": True,
            "performance_score": 88.0,
            "technique_accuracy": 85.0,
            "balance_score": 90.0,
        },
        headers=headers,
    )
    assert put_resp.status_code == 200, put_resp.text

    me_after = client.get("/api/auth/me", headers=headers).json()
    assert me_after["total_sessions"] == 1
    assert me_after["performance_rating"] == 88.0


def test_completing_already_completed_session_does_not_double_count():
    token = _signup_and_login("completion_test_user_2")
    headers = {"Authorization": f"Bearer {token}"}

    create_resp = client.post(
        "/api/sessions/",
        json={"sport_type": "boxing", "session_type": "drill", "skill_name": "Jab"},
        headers=headers,
    )
    assert create_resp.status_code == 201, create_resp.text
    session_id = create_resp.json()["id"]

    body = {
        "end_time": "2026-01-01T12:00:00",
        "duration_minutes": 10,
        "is_completed": True,
        "performance_score": 80.0,
        "technique_accuracy": 80.0,
        "balance_score": 80.0,
    }
    client.put(f"/api/sessions/{session_id}", json=body, headers=headers)
    client.put(f"/api/sessions/{session_id}", json=body, headers=headers)

    me = client.get("/api/auth/me", headers=headers).json()
    assert me["total_sessions"] == 1


def test_completing_session_awards_gamification():
    token = _signup_and_login("gamification_route_test_user")
    headers = {"Authorization": f"Bearer {token}"}

    create_resp = client.post(
        "/api/sessions/",
        json={"sport_type": "boxing", "session_type": "drill", "skill_name": "Jab"},
        headers=headers,
    )
    session_id = create_resp.json()["id"]
    _server_score(session_id, 97.0)

    client.put(
        f"/api/sessions/{session_id}",
        json={
            "end_time": "2026-01-01T12:00:00",
            "duration_minutes": 10,
            "is_completed": True,
            "performance_score": 97.0,
            "technique_accuracy": 95.0,
            "balance_score": 90.0,
        },
        headers=headers,
    )

    gam = client.get("/api/gamification/me", headers=headers).json()
    assert gam["current_streak"] == 1
    codes = {a["code"] for a in gam["achievements"]}
    assert "first_session" in codes
    assert "high_score" in codes


def test_unevaluable_session_persists_null_scores_and_reason():
    token = _signup_and_login("unevaluable_session_test_user")
    headers = {"Authorization": f"Bearer {token}"}
    create_resp = client.post(
        "/api/sessions/",
        json={"sport_type": "boxing", "session_type": "drill", "skill_name": "Jab"},
        headers=headers,
    )
    assert create_resp.status_code == 201, create_resp.text
    session_id = create_resp.json()["id"]

    put_resp = client.put(
        f"/api/sessions/{session_id}",
        json={
            "is_completed": True,
            "performance_score": None,
            "technique_accuracy": None,
            "balance_score": None,
            "session_data": {
                "evaluation_status": "insufficient_evidence",
                "reason": "No reliable full-session analysis was completed.",
            },
        },
        headers=headers,
    )
    assert put_resp.status_code == 200, put_resp.text
    data = put_resp.json()
    assert data["performance_score"] is None
    assert data["session_data"]["evaluation_status"] == "insufficient_evidence"


def test_session_stats_ignore_null_scores():
    token = _signup_and_login("unevaluable_stats_test_user")
    headers = {"Authorization": f"Bearer {token}"}
    create_resp = client.post(
        "/api/sessions/",
        json={"sport_type": "boxing", "session_type": "drill", "skill_name": "Jab"},
        headers=headers,
    )
    assert create_resp.status_code == 201, create_resp.text

    session_id = create_resp.json()["id"]
    complete_resp = client.put(
        f"/api/sessions/{session_id}",
        json={
            "is_completed": True,
            "performance_score": None,
            "technique_accuracy": None,
            "reaction_score": None,
            "balance_score": None,
        },
        headers=headers,
    )
    assert complete_resp.status_code == 200, complete_resp.text

    stats_resp = client.get("/api/sessions/stats/summary", headers=headers)
    assert stats_resp.status_code == 200, stats_resp.text
    stats = stats_resp.json()
    assert stats["total_sessions"] == 1
    assert stats["average_performance"] is None
    assert stats["average_technique"] is None
    assert stats["average_reaction"] is None
    assert stats["average_balance"] is None


def test_put_ignores_client_supplied_scores():
    """A browser can no longer save its own score: PUT drops score fields."""
    headers = {"Authorization": f"Bearer {_signup_and_login('fake_score_user')}"}
    session_id = _new_session(headers)

    put_resp = client.put(
        f"/api/sessions/{session_id}",
        json={
            "is_completed": True,
            "performance_score": 100.0,
            "technique_accuracy": 100.0,
            "reaction_score": 100.0,
            "balance_score": 100.0,
            "session_data": {"evaluation_status": "reliable", "server_scored": True},
        },
        headers=headers,
    )
    assert put_resp.status_code == 200, put_resp.text
    data = put_resp.json()
    assert data["performance_score"] is None
    assert data["technique_accuracy"] is None
    assert data["reaction_score"] is None
    assert data["balance_score"] is None
    assert "server_scored" not in data["session_data"]

    me = client.get("/api/auth/me", headers=headers).json()
    assert me["performance_rating"] == 0


def test_server_scores_survive_a_put_that_tries_to_change_them():
    headers = {"Authorization": f"Bearer {_signup_and_login('overwrite_score_user')}"}
    session_id = _new_session(headers)
    _server_score(session_id, 61.0)

    put_resp = client.put(
        f"/api/sessions/{session_id}",
        json={
            "is_completed": True,
            "performance_score": 99.0,
            "session_data": {"evaluation_status": "reliable"},
        },
        headers=headers,
    )
    assert put_resp.status_code == 200, put_resp.text
    data = put_resp.json()
    assert data["performance_score"] == 61.0
    assert data["session_data"]["server_scored"] is True
    assert client.get("/api/auth/me", headers=headers).json()["performance_rating"] == 61.0


def test_completed_session_cannot_be_reopened():
    headers = {"Authorization": f"Bearer {_signup_and_login('reopen_session_user')}"}
    session_id = _new_session(headers)
    client.put(f"/api/sessions/{session_id}", json={"is_completed": True}, headers=headers)

    reopen = client.put(f"/api/sessions/{session_id}", json={"is_completed": False}, headers=headers)
    assert reopen.status_code == 409, reopen.text


def _frame():
    landmarks = [{"x": 0.5, "y": 0.5, "z": 0.0, "visibility": 0.9} for _ in range(33)]
    landmarks[11]["x"] = 0.45
    landmarks[12]["x"] = 0.55
    landmarks[15]["x"] = 0.6
    landmarks[16]["x"] = 0.4
    return landmarks


def _analyze(headers, session_id, sport_type="boxing"):
    return client.post(
        "/api/analysis/analyze",
        json={
            "sport_type": sport_type,
            "skill_name": "Jab",
            "session_id": session_id,
            "pose_data": [
                {"landmarks": _frame(), "timestamp": 0.0},
                {"landmarks": _frame(), "timestamp": 0.033},
            ],
        },
        headers=headers,
    )


def test_analyze_with_session_id_stores_the_server_result():
    headers = {"Authorization": f"Bearer {_signup_and_login('analyze_store_user')}"}
    session_id = _new_session(headers)

    analysis = _analyze(headers, session_id)
    assert analysis.status_code == 200, analysis.text
    result = analysis.json()

    stored = client.get(f"/api/sessions/{session_id}", headers=headers).json()
    assert stored["performance_score"] == result["overall_score"]
    assert stored["technique_accuracy"] == result["technique_accuracy"]
    assert stored["session_data"]["server_scored"] is True
    assert stored["session_data"]["evaluation_status"] == result["evaluation_status"]


def test_analyze_refuses_other_athletes_and_completed_sessions():
    owner = {"Authorization": f"Bearer {_signup_and_login('analyze_owner_user')}"}
    other = {"Authorization": f"Bearer {_signup_and_login('analyze_other_user')}"}
    session_id = _new_session(owner)

    assert _analyze(other, session_id).status_code == 404
    assert _analyze(owner, session_id, sport_type="badminton").status_code == 400

    client.put(f"/api/sessions/{session_id}", json={"is_completed": True}, headers=owner)
    assert _analyze(owner, session_id).status_code == 409
