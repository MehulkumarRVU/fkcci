import sys
import os
from datetime import timedelta

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from fastapi.testclient import TestClient
from main import app
from app.database import SessionLocal
from app.models.athlete import Athlete
from app.models.session import Session as SessionModel
from app.time_utils import utc_now

client = TestClient(app)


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


def _create_session(token):
    return client.post(
        "/api/sessions/",
        json={"sport_type": "boxing", "session_type": "drill", "skill_name": "Jab"},
        headers={"Authorization": f"Bearer {token}"},
    )


def test_free_tier_blocked_after_five_sessions_in_30_days():
    token = _signup_and_login("gate_free_athlete")

    for i in range(5):
        resp = _create_session(token)
        assert resp.status_code == 201, f"session {i} failed: {resp.text}"

    sixth = _create_session(token)
    # 402 Payment Required, not 403 - a 403 here would make the frontend's
    # fetchWithAuth() treat this plan-limit rejection as an expired/invalid
    # session and force-log the athlete out.
    assert sixth.status_code == 402
    assert "Free tier is limited" in sixth.json()["detail"]


def test_pro_tier_unlimited():
    token = _signup_and_login("gate_pro_athlete")

    with SessionLocal() as db:
        athlete = db.query(Athlete).filter(Athlete.username == "gate_pro_athlete").first()
        athlete.membership_tier = "pro"
        db.commit()

    for i in range(7):
        resp = _create_session(token)
        assert resp.status_code == 201, f"pro session {i} failed: {resp.text}"


def _delete_session(token, session_id):
    resp = client.delete(f"/api/sessions/{session_id}", headers={"Authorization": f"Bearer {token}"})
    assert resp.status_code == 204, resp.text


def test_deleting_sessions_does_not_give_them_back():
    token = _signup_and_login("gate_delete_athlete")
    for _ in range(5):
        _delete_session(token, _create_session(token).json()["id"])
    blocked = _create_session(token)
    assert blocked.status_code == 402
    assert "deleted" in blocked.json()["detail"]


def test_a_deleted_session_stops_counting_after_30_days():
    token = _signup_and_login("gate_old_delete_athlete")
    ids = [_create_session(token).json()["id"] for _ in range(5)]
    _delete_session(token, ids[0])
    with SessionLocal() as db:
        athlete = db.query(Athlete).filter(Athlete.username == "gate_old_delete_athlete").first()
        athlete.deleted_session_starts = [(utc_now() - timedelta(days=31)).isoformat()]
        db.query(SessionModel).filter(SessionModel.id == ids[1]).update(
            {"start_time": utc_now() - timedelta(days=31)}
        )
        db.commit()
    # Deleting a session that is itself too old uses nothing up either, and clears old entries.
    _delete_session(token, ids[1])
    with SessionLocal() as db:
        athlete = db.query(Athlete).filter(Athlete.username == "gate_old_delete_athlete").first()
        assert athlete.deleted_session_starts == []
    assert [_create_session(token).status_code for _ in range(3)] == [201, 201, 402]
