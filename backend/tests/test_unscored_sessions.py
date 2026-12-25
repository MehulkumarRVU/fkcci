"""A completed session may honestly have no score (null). Nothing that reads
the athlete's history may crash on it or count it as a zero."""
import os
import sys

import pytest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from fastapi.testclient import TestClient

from app.database import SessionLocal
from app.models.session import Session as SessionModel
from main import app

client = TestClient(app)


def _login(username):
    client.post("/api/auth/signup", json={
        "email": f"{username}@example.com", "username": username, "password": "testpass123",
        "sport_type": "boxing", "skill_level": "beginner",
    })
    resp = client.post("/api/auth/login", data={"username": username, "password": "testpass123"})
    return {"Authorization": f"Bearer {resp.json()['access_token']}"}


def _create(headers):
    resp = client.post(
        "/api/sessions/",
        json={"sport_type": "boxing", "session_type": "drill", "skill_name": "Jab"},
        headers=headers,
    )
    assert resp.status_code == 201, resp.text
    return resp.json()["id"]


def _complete(headers, score=None):
    """Complete one session, scored the way /api/analysis/analyze would store it."""
    session_id = _create(headers)
    if score is not None:
        with SessionLocal() as db:
            session = db.get(SessionModel, session_id)
            session.performance_score = score
            session.session_data = {"evaluation_status": "reliable", "server_scored": True}
            db.commit()
    resp = client.put(f"/api/sessions/{session_id}", json={"is_completed": True}, headers=headers)
    assert resp.status_code == 200, resp.text
    return session_id


def test_profile_twin_and_progress_pdf_survive_an_unscored_session():
    headers = _login("twin_unscored_user")
    _complete(headers, 60.0)
    _complete(headers)
    _complete(headers, 80.0)

    twin = client.get("/api/analytics/me/profile-twin", headers=headers)
    assert twin.status_code == 200, twin.text
    data = twin.json()
    assert data["total_sessions"] == 3
    assert [p["score"] for p in data["score_trend"]] == [60.0, None, 80.0]
    assert data["trend_direction"] == "improving"
    assert data["per_sport"]["boxing"]["session_count"] == 3
    assert data["per_sport"]["boxing"]["avg_score"] == 70.0

    pdf = client.get("/api/reports/progress/pdf", headers=headers)
    assert pdf.status_code == 200
    assert pdf.content[:4] == b"%PDF"


def test_profile_twin_with_only_unscored_sessions_has_no_average():
    headers = _login("twin_only_unscored_user")
    _complete(headers)

    twin = client.get("/api/analytics/me/profile-twin", headers=headers)
    assert twin.status_code == 200, twin.text
    assert twin.json()["per_sport"]["boxing"]["avg_score"] is None
    assert twin.json()["trend_direction"] == "insufficient_data"
    assert client.get("/api/reports/progress/pdf", headers=headers).status_code == 200


def test_unscored_session_does_not_lower_the_performance_rating():
    headers = _login("rating_unscored_user")
    _complete(headers, 80.0)
    _complete(headers)
    me = client.get("/api/auth/me", headers=headers).json()
    assert me["total_sessions"] == 2
    assert me["performance_rating"] == 80.0

    _complete(headers, 60.0)
    assert client.get("/api/auth/me", headers=headers).json()["performance_rating"] == 70.0


@pytest.mark.parametrize("field", ["is_completed", "duration_minutes", "adaptive_mode"])
def test_null_does_not_erase_a_required_session_field(field):
    """A null used to reopen a completed session (so it could be rescored and
    counted twice), or break the stats summary with a 500."""
    headers = _login(f"null_{field}_user")
    session_id = _complete(headers, 50.0)

    resp = client.put(f"/api/sessions/{session_id}", json={field: None}, headers=headers)
    assert resp.status_code == 200, resp.text
    assert resp.json()["is_completed"] is True
    assert resp.json()[field] is not None
    assert client.get("/api/sessions/stats/summary", headers=headers).status_code == 200

    client.put(f"/api/sessions/{session_id}", json={"is_completed": True}, headers=headers)
    assert client.get("/api/auth/me", headers=headers).json()["total_sessions"] == 1


def test_height_and_weight_can_be_cleared():
    headers = _login("clear_body_stats_user")
    client.put("/api/auth/profile", json={"height": 180, "weight": 75}, headers=headers)

    resp = client.put("/api/auth/profile", json={"height": None, "weight": None}, headers=headers)
    assert (resp.json()["height"], resp.json()["weight"]) == (None, None)

    client.put("/api/auth/profile", json={"height": 180}, headers=headers)
    other = client.put("/api/auth/profile", json={"skill_level": "advanced"}, headers=headers)
    assert other.json()["height"] == 180


@pytest.mark.parametrize("sport,skill", [
    ("table_tennis", "Table Tennis Smash"),
    ("badminton", "Badminton Smash"),
    ("badminton", "Badminton Serve Technique"),
])
def test_seeded_skills_with_a_sport_prefix_can_be_analyzed(sport, skill):
    """Skill names are unique across sports, so the seed data prefixes shared
    ones with the sport. The analyzer must still accept them."""
    headers = _login("p_" + skill.lower().replace(" ", "_")[:20])
    landmarks = [{"x": 0.5, "y": 0.5, "z": 0.0, "visibility": 0.9} for _ in range(33)]
    body = {"sport_type": sport, "skill_name": skill, "landmarks": landmarks}
    resp = client.post("/api/analysis/realtime-feedback", json=body, headers=headers)
    assert resp.status_code == 200, resp.text
