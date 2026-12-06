"""Coach Mode security and regression tests.

Covers input validation (usernames, skill levels, passwords), XSS payloads,
note limits and session ownership, authorization between coaches/athletes
(IDOR), access revocation on disconnect, invite-code policy, and the coach
dashboard aggregations.
"""
import os
import sys
import uuid
from datetime import timedelta

import pytest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy.exc import IntegrityError  # noqa: E402

from main import app  # noqa: E402
from app.database import SessionLocal, init_database  # noqa: E402
from app.middleware.rate_limit import InMemoryBucket, RateLimitMiddleware  # noqa: E402
from app.models.athlete import Athlete  # noqa: E402
from app.models.coach_connection_request import CoachConnectionRequest  # noqa: E402
from app.models.coach_invite import CoachInvite  # noqa: E402
from app.models.session import Session as SessionModel  # noqa: E402
from app.routes import coaches as coaches_routes  # noqa: E402
from app.services.auth_service import AuthService  # noqa: E402
from app.time_utils import utc_now  # noqa: E402

client = TestClient(app)
PASSWORD = "testpass123"

XSS_PAYLOADS = [
    "<script>alert(1)</script>",
    "<img src=x onerror=alert(1)>",
    "<svg onload=alert(1)>",
    "&lt;script&gt;alert(1)&lt;/script&gt;",
    "\"><b onmouseover=alert(1)>x",
    "javascript:alert(1)",
    "user name",
]


@pytest.fixture(scope="module", autouse=True)
def _database():
    init_database()  # idempotent; makes sure the coach indexes exist


@pytest.fixture(autouse=True)
def _fresh_rate_limits():
    """These tests make many requests from one test client; start each test
    with an empty in-memory rate-limit bucket and invite-failure counter."""
    client.get("/health")  # builds the middleware stack if needed
    layer = app.middleware_stack
    while layer is not None and not isinstance(layer, RateLimitMiddleware):
        layer = getattr(layer, "app", None)
    if layer is not None and isinstance(layer.bucket, InMemoryBucket):
        layer.bucket.hits.clear()
    coaches_routes._join_failures.clear()
    yield


def _name(prefix):
    return f"{prefix}_{uuid.uuid4().hex[:10]}"


def _create(role="athlete", username=None, skill_level="beginner", coach_id=None):
    """Create an account directly (bypassing signup validation, like a
    legacy record) and return (id, username, auth headers)."""
    username = username or _name(role[:2])
    db = SessionLocal()
    try:
        account = Athlete(
            email=f"{uuid.uuid4().hex[:12]}@example.com",
            username=username,
            hashed_password=AuthService(db=None).get_password_hash(PASSWORD),
            role=role,
            sport_type="boxing",
            linked_sports="boxing",
            skill_level=skill_level,
            coach_id=coach_id,
        )
        db.add(account)
        db.commit()
        db.refresh(account)
        token = AuthService(db=None).create_access_token({"sub": account.username})
        return account.id, account.username, {"Authorization": f"Bearer {token}"}
    finally:
        db.close()


def _session(athlete_id, completed=True, score=80.0, days_ago=0):
    db = SessionLocal()
    try:
        session = SessionModel(
            athlete_id=athlete_id,
            sport_type="boxing",
            session_type="drill",
            skill_name="Jab",
            is_completed=completed,
            duration_minutes=10,
            performance_score=score,
            technique_accuracy=score,
            balance_score=score,
            reaction_score=None,
        )
        db.add(session)
        db.commit()
        db.refresh(session)
        if score is None:
            # The column default would turn None into 0.0 on insert; the real
            # completion path sets NULL with an UPDATE, so do the same.
            session.performance_score = None
            session.technique_accuracy = None
            session.balance_score = None
            db.commit()
        if days_ago:
            session.created_at = utc_now() - timedelta(days=days_ago)
            db.commit()
        return session.id
    finally:
        db.close()


def _connect(coach_id, athlete_id):
    db = SessionLocal()
    try:
        db.query(Athlete).filter(Athlete.id == athlete_id).update({"coach_id": coach_id})
        db.commit()
    finally:
        db.close()


def _signup(path, username, password=PASSWORD, **extra):
    body = {"email": f"{uuid.uuid4().hex[:12]}@example.com", "username": username, "password": password}
    if path == "/api/auth/signup":
        body.setdefault("sport_type", "boxing")
    body.update(extra)
    return client.post(path, json=body)


# ---------------------------------------------------------------- validation

@pytest.mark.parametrize("path", ["/api/auth/signup", "/api/auth/signup-coach"])
@pytest.mark.parametrize("payload", XSS_PAYLOADS)
def test_signup_rejects_unsafe_usernames(path, payload):
    resp = _signup(path, payload)
    assert resp.status_code == 422, resp.text


@pytest.mark.parametrize("path", ["/api/auth/signup", "/api/auth/signup-coach"])
@pytest.mark.parametrize("username", ["ab", "x" * 31, ""])
def test_signup_rejects_bad_username_lengths(path, username):
    assert _signup(path, username).status_code == 422


@pytest.mark.parametrize("path", ["/api/auth/signup", "/api/auth/signup-coach"])
def test_signup_accepts_allowed_username_characters(path):
    username = f"A.b_c-{uuid.uuid4().hex[:6]}"
    resp = _signup(path, username)
    assert resp.status_code == 201, resp.text
    assert resp.json()["username"] == username


@pytest.mark.parametrize("skill_level", ["<b>x</b>", "expert", "BEGINNER", ""])
def test_signup_rejects_unknown_skill_levels(skill_level):
    resp = _signup("/api/auth/signup", _name("sk"), skill_level=skill_level)
    assert resp.status_code == 422, resp.text


def test_signup_rejects_unknown_dominant_hand():
    resp = _signup("/api/auth/signup", _name("dh"), dominant_hand="<img src=x>")
    assert resp.status_code == 422


def test_profile_update_validates_skill_level_and_hand():
    _, _, headers = _create()
    assert client.put("/api/auth/profile", json={"skill_level": "<script>x</script>"}, headers=headers).status_code == 422
    assert client.put("/api/auth/profile", json={"dominant_hand": "both"}, headers=headers).status_code == 422
    ok = client.put("/api/auth/profile", json={"skill_level": "advanced", "dominant_hand": "left"}, headers=headers)
    assert ok.status_code == 200, ok.text
    assert ok.json()["skill_level"] == "advanced"
    assert ok.json()["dominant_hand"] == "left"


@pytest.mark.parametrize("path", ["/api/auth/signup", "/api/auth/signup-coach"])
@pytest.mark.parametrize("password,expected", [("12345", 422), ("123456", 201), ("x" * 129, 422)])
def test_signup_password_length_enforced_by_api(path, password, expected):
    resp = _signup(path, _name("pw"), password=password)
    assert resp.status_code == expected, resp.text


def test_legacy_username_still_logs_in():
    # Old accounts created before the rules keep working.
    _, username, _ = _create(username=f"legacy user {uuid.uuid4().hex[:6]}")
    resp = client.post("/api/auth/login", data={"username": username, "password": PASSWORD})
    assert resp.status_code == 200


# -------------------------------------------------------------------- notes

def _coach_and_athlete():
    coach_id, _, coach_h = _create("coach")
    athlete_id, _, athlete_h = _create(coach_id=coach_id)
    return coach_id, coach_h, athlete_id, athlete_h


def test_note_length_limits():
    _, coach_h, athlete_id, _ = _coach_and_athlete()
    url = f"/api/notes/athlete/{athlete_id}"
    assert client.post(url, json={"message": "x" * 5000}, headers=coach_h).status_code == 201
    assert client.post(url, json={"message": "x" * 5001}, headers=coach_h).status_code == 422
    assert client.post(url, json={"message": "x" * 200_000}, headers=coach_h).status_code == 422
    assert client.post(url, json={"message": ""}, headers=coach_h).status_code == 400
    assert client.post(url, json={"message": "   \n\t "}, headers=coach_h).status_code == 400


def test_note_stored_verbatim_not_truncated_or_altered():
    _, coach_h, athlete_id, athlete_h = _coach_and_athlete()
    message = "<img src=x onerror=alert(1)> keep this exactly"
    client.post(f"/api/notes/athlete/{athlete_id}", json={"message": message}, headers=coach_h)
    notes = client.get(f"/api/notes/athlete/{athlete_id}", headers=athlete_h).json()
    assert notes[-1]["message"] == message  # stored as data; pages render it as text


def test_note_session_must_belong_to_the_athlete():
    coach_id, coach_h, athlete_id, athlete_h = _coach_and_athlete()
    other_id, _, _ = _create()
    own_session = _session(athlete_id)
    other_session = _session(other_id)
    url = f"/api/notes/athlete/{athlete_id}"

    assert client.post(url, json={"message": "ok", "session_id": own_session}, headers=coach_h).status_code == 201
    assert client.post(url, json={"message": "x", "session_id": other_session}, headers=coach_h).status_code == 400
    assert client.post(url, json={"message": "x", "session_id": other_session}, headers=athlete_h).status_code == 400
    assert client.post(url, json={"message": "x", "session_id": 99_999_999}, headers=coach_h).status_code == 400


def test_note_thread_is_paginated_to_latest_messages():
    _, coach_h, athlete_id, _ = _coach_and_athlete()
    for i in range(5):
        client.post(f"/api/notes/athlete/{athlete_id}", json={"message": f"m{i}"}, headers=coach_h)
    latest = client.get(f"/api/notes/athlete/{athlete_id}?limit=2", headers=coach_h).json()
    assert [n["message"] for n in latest] == ["m3", "m4"]


# ----------------------------------------------------------- authorization

def test_coach_cannot_reach_another_coachs_athlete():
    coach_a, coach_a_h, athlete_id, _ = _coach_and_athlete()
    _, _, coach_b_h = _create("coach")
    session_id = _session(athlete_id)

    for url in [
        f"/api/analytics/coach/athlete/{athlete_id}/monthly-report",
        f"/api/reports/coach/athlete/{athlete_id}/pdf",
        f"/api/sessions/{session_id}",
        f"/api/reports/session/{session_id}/pdf",
        f"/api/notes/athlete/{athlete_id}",
    ]:
        assert client.get(url, headers=coach_b_h).status_code == 403, url
    assert client.post(f"/api/notes/athlete/{athlete_id}", json={"message": "hi"}, headers=coach_b_h).status_code == 403


def test_athlete_cannot_reach_another_athletes_data():
    a_id, _, a_h = _create()
    b_id, _, b_h = _create()
    b_session = _session(b_id)

    assert client.get(f"/api/sessions/{b_session}", headers=a_h).status_code == 403
    assert client.get(f"/api/reports/session/{b_session}/pdf", headers=a_h).status_code == 403
    assert client.get(f"/api/notes/athlete/{b_id}", headers=a_h).status_code == 403
    assert client.get(f"/api/analytics/coach/athlete/{b_id}/monthly-report", headers=a_h).status_code == 403
    assert client.put(f"/api/sessions/{b_session}", json={"is_completed": True}, headers=a_h).status_code in (403, 404)


def test_connected_coach_can_read_but_not_change_sessions():
    _, coach_h, athlete_id, _ = _coach_and_athlete()
    session_id = _session(athlete_id)

    assert client.get(f"/api/sessions/{session_id}", headers=coach_h).status_code == 200
    pdf = client.get(f"/api/reports/session/{session_id}/pdf", headers=coach_h)
    assert pdf.status_code == 200 and pdf.content.startswith(b"%PDF")
    assert client.put(f"/api/sessions/{session_id}", json={"is_completed": True}, headers=coach_h).status_code in (403, 404)
    assert client.delete(f"/api/sessions/{session_id}", headers=coach_h).status_code in (403, 404)


def test_disconnect_revokes_access_immediately():
    coach_id, coach_h, athlete_id, athlete_h = _coach_and_athlete()
    session_id = _session(athlete_id)
    urls = [
        f"/api/analytics/coach/athlete/{athlete_id}/monthly-report",
        f"/api/reports/coach/athlete/{athlete_id}/pdf",
        f"/api/sessions/{session_id}",
        f"/api/reports/session/{session_id}/pdf",
        f"/api/notes/athlete/{athlete_id}",
    ]
    for url in urls:
        assert client.get(url, headers=coach_h).status_code == 200, url

    assert client.delete(f"/api/coaches/me/athletes/{athlete_id}", headers=coach_h).status_code == 204
    for url in urls:
        assert client.get(url, headers=coach_h).status_code == 403, url

    # Same when the athlete leaves.
    _connect(coach_id, athlete_id)
    assert client.get(urls[0], headers=coach_h).status_code == 200
    assert client.post("/api/coaches/me/leave", headers=athlete_h).status_code == 204
    for url in urls:
        assert client.get(url, headers=coach_h).status_code == 403, url


def test_rejected_or_cancelled_requests_grant_no_access():
    coach_id, _, coach_h = _create("coach")
    athlete_id, _, athlete_h = _create()

    req = client.post(f"/api/coaches/{coach_id}/request", headers=athlete_h).json()
    assert client.get(f"/api/analytics/coach/athlete/{athlete_id}/monthly-report", headers=coach_h).status_code == 403
    client.post(f"/api/coaches/requests/{req['id']}/reject", headers=coach_h)
    assert client.get(f"/api/notes/athlete/{athlete_id}", headers=coach_h).status_code == 403

    req = client.post(f"/api/coaches/{coach_id}/request", headers=athlete_h).json()
    assert client.delete(f"/api/coaches/requests/{req['id']}", headers=athlete_h).status_code == 204
    assert client.get(f"/api/notes/athlete/{athlete_id}", headers=coach_h).status_code == 403


def test_role_is_taken_from_the_database_not_the_request():
    _, _, athlete_h = _create()
    resp = client.get("/api/analytics/coach/summary", headers={**athlete_h, "X-Role": "coach"})
    assert resp.status_code == 403


# ------------------------------------------------------------ invite codes

def test_invite_codes_are_long_and_expire():
    coach_id, _, coach_h = _create("coach")
    _, _, athlete_h = _create()
    invite = client.post("/api/coaches/me/invite-code", headers=coach_h).json()
    assert len(invite["code"]) >= 12
    assert "expires_at" in invite

    db = SessionLocal()
    try:
        db.query(CoachInvite).filter(CoachInvite.code == invite["code"]).update(
            {"created_at": utc_now() - timedelta(days=coaches_routes.INVITE_CODE_TTL_DAYS, minutes=1)}
        )
        db.commit()
    finally:
        db.close()

    assert client.post(f"/api/coaches/join/{invite['code']}", headers=athlete_h).status_code == 404
    assert client.get("/api/coaches/me/invite-code", headers=coach_h).json() is None


def test_invite_code_guessing_is_limited():
    _, _, athlete_h = _create()
    for i in range(coaches_routes.INVITE_JOIN_MAX_FAILURES):
        assert client.post(f"/api/coaches/join/wrong{i}", headers=athlete_h).status_code == 404
    assert client.post("/api/coaches/join/wrong-again", headers=athlete_h).status_code == 429


def test_joining_by_code_clears_pending_request():
    coach_a, _, coach_a_h = _create("coach")
    coach_b, _, _ = _create("coach")
    athlete_id, _, athlete_h = _create()
    assert client.post(f"/api/coaches/{coach_b}/request", headers=athlete_h).status_code == 201

    code = client.post("/api/coaches/me/invite-code", headers=coach_a_h).json()["code"]
    assert client.post(f"/api/coaches/join/{code}", headers=athlete_h).status_code == 200

    status_body = client.get("/api/coaches/me/connection-status", headers=athlete_h).json()
    assert status_body["connected_coach"]["id"] == coach_a
    assert status_body["pending_request"] is None
    db = SessionLocal()
    try:
        pending = db.query(CoachConnectionRequest).filter(
            CoachConnectionRequest.athlete_id == athlete_id, CoachConnectionRequest.status == "pending"
        ).count()
    finally:
        db.close()
    assert pending == 0


def _fresh_engine():
    from sqlalchemy import create_engine
    from app.database import Base

    engine = create_engine("sqlite://")
    Base.metadata.create_all(bind=engine)
    return engine


def _pending(connection, athlete_id, coach_id):
    from sqlalchemy import text

    connection.execute(text(
        "INSERT INTO coach_connection_requests (athlete_id, coach_id, status) VALUES (:a, :c, 'pending')"
    ), {"a": athlete_id, "c": coach_id})


def test_database_allows_one_pending_request_per_athlete():
    from app.database import ensure_coach_indexes

    engine = _fresh_engine()
    with engine.begin() as connection:
        ensure_coach_indexes(connection)
    with engine.begin() as connection:
        _pending(connection, athlete_id=1, coach_id=2)
        connection.execute(__import__("sqlalchemy").text(
            "INSERT INTO coach_connection_requests (athlete_id, coach_id, status) VALUES (1, 3, 'rejected')"
        ))
    with pytest.raises(IntegrityError):
        with engine.begin() as connection:
            _pending(connection, athlete_id=1, coach_id=3)


def test_index_setup_survives_existing_duplicate_pending_requests():
    from sqlalchemy import inspect
    from app.database import ensure_coach_indexes

    engine = _fresh_engine()
    with engine.begin() as connection:
        _pending(connection, athlete_id=1, coach_id=2)
        _pending(connection, athlete_id=1, coach_id=3)
    with engine.begin() as connection:
        ensure_coach_indexes(connection)  # must not raise
    names = {ix["name"] for ix in inspect(engine).get_indexes("coach_connection_requests")}
    assert "ix_coach_requests_coach_id_status" in names
    assert "ux_coach_requests_one_pending_per_athlete" not in names


# --------------------------------------------------------------- dashboard

def test_dashboard_handles_unscored_sessions():
    _, coach_h, athlete_id, _ = _coach_and_athlete()
    _session(athlete_id, score=None)  # completed but not scored

    summary = client.get("/api/analytics/coach/summary", headers=coach_h)
    assert summary.status_code == 200, summary.text
    assert summary.json()["avg_performance_across_athletes"] is None

    report = client.get(f"/api/analytics/coach/athlete/{athlete_id}/monthly-report", headers=coach_h)
    assert report.status_code == 200, report.text
    assert report.json()["monthly_stats"]["avg_performance_score"] is None
    pdf = client.get(f"/api/reports/coach/athlete/{athlete_id}/pdf", headers=coach_h)
    assert pdf.status_code == 200 and pdf.content.startswith(b"%PDF")


def test_leaderboard_is_ranked_with_stable_ties_and_30_day_window():
    coach_id, _, coach_h = _create("coach")
    zed, _, _ = _create(username=_name("zed"), coach_id=coach_id)
    amy, _, _ = _create(username=_name("amy"), coach_id=coach_id)
    bob, _, _ = _create(username=_name("bob"), coach_id=coach_id)
    _session(zed, score=90)
    _session(amy, score=90)
    _session(bob, score=70)
    _session(bob, score=100, days_ago=40)  # outside the window

    body = client.get("/api/analytics/coach/summary", headers=coach_h).json()
    names = [p["username"].split("_")[0] for p in body["top_performers"]]
    assert names == ["amy", "zed", "bob"]
    assert body["top_performers"][2]["avg_performance"] == 70
    assert body["total_sessions_this_month"] == 3


def test_coach_athlete_list_includes_session_counts():
    coach_id, coach_h, athlete_id, _ = _coach_and_athlete()
    _session(athlete_id)
    _session(athlete_id, days_ago=40)
    athletes = client.get("/api/analytics/coach/athletes", headers=coach_h).json()
    row = next(a for a in athletes if a["id"] == athlete_id)
    assert row["this_month_sessions"] == 1
    assert row["total_sessions"] == 2


def test_pdf_reports_survive_legacy_markup_in_usernames():
    coach_id, _, coach_h = _create("coach")
    athlete_id, _, _ = _create(
        username=f"<a href='javascript:alert(1)'>x</a>{uuid.uuid4().hex[:4]}",
        skill_level="<b>legacy</b>",
        coach_id=coach_id,
    )
    _session(athlete_id)
    pdf = client.get(f"/api/reports/coach/athlete/{athlete_id}/pdf", headers=coach_h)
    assert pdf.status_code == 200, pdf.text
    assert pdf.content.startswith(b"%PDF")
    assert b"/URI" not in pdf.content  # no link was injected
