from collections import deque
from datetime import datetime, timedelta
from typing import Deque, Dict, List, Optional
import secrets
import threading
import time

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..models.athlete import Athlete
from ..models.coach_connection_request import CoachConnectionRequest
from ..models.coach_invite import CoachInvite
from .auth import get_current_athlete
from ..time_utils import as_utc, utc_now

router = APIRouter(prefix="/api/coaches", tags=["Coaches"])

# Invite-code policy (documented in COACH_FEATURE.md):
# - 12 URL-safe characters from secrets.token_urlsafe(9): 72 random bits.
# - A code stops working INVITE_CODE_TTL_DAYS after it was made, or as soon
#   as the coach generates a new one.
# - An athlete gets INVITE_JOIN_MAX_FAILURES wrong codes per
#   INVITE_JOIN_WINDOW_SECONDS, on top of the global per-account rate limit.
INVITE_CODE_BYTES = 9
INVITE_CODE_TTL_DAYS = 7
INVITE_JOIN_MAX_FAILURES = 10
INVITE_JOIN_WINDOW_SECONDS = 15 * 60

_join_failures: Dict[int, Deque[float]] = {}
_join_failures_lock = threading.Lock()


def _recent_join_failures(athlete_id: int, now: float) -> Deque[float]:
    failures = _join_failures.setdefault(athlete_id, deque())
    while failures and failures[0] <= now - INVITE_JOIN_WINDOW_SECONDS:
        failures.popleft()
    return failures


def _check_join_attempts(athlete_id: int) -> None:
    with _join_failures_lock:
        failures = _recent_join_failures(athlete_id, time.monotonic())
        if len(failures) >= INVITE_JOIN_MAX_FAILURES:
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="Too many incorrect invite codes. Try again in 15 minutes.",
                headers={"Retry-After": str(INVITE_JOIN_WINDOW_SECONDS)},
            )


def _record_join_failure(athlete_id: int) -> None:
    with _join_failures_lock:
        now = time.monotonic()
        _recent_join_failures(athlete_id, now).append(now)


def _invite_expires_at(invite: CoachInvite) -> datetime:
    return as_utc(invite.created_at) + timedelta(days=INVITE_CODE_TTL_DAYS)


def _require_role(athlete: Athlete, role: str) -> None:
    if athlete.role != role:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=f"Only {role}s can perform this action")


class CoachSummary(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str

class AthleteSummary(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str
    sport_type: str

class ConnectionRequestOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    athlete_id: int
    coach_id: int
    status: str
    created_at: datetime
    responded_at: Optional[datetime] = None
    athlete: Optional[AthleteSummary] = None
    coach: Optional[CoachSummary] = None

class ConnectionStatusOut(BaseModel):
    connected_coach: Optional[CoachSummary] = None
    pending_request: Optional[ConnectionRequestOut] = None


class InviteCodeOut(BaseModel):
    code: str
    created_at: datetime
    expires_at: datetime


@router.get("/search", response_model=List[CoachSummary])
def search_coaches(
    q: str = "",
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "athlete")

    query = db.query(Athlete).filter(Athlete.role == "coach")
    if q.strip():
        query = query.filter(Athlete.username.ilike(f"%{q.strip()}%"))
    coaches = query.order_by(Athlete.username.asc()).limit(20).all()
    return coaches


@router.post("/{coach_id}/request", response_model=ConnectionRequestOut, status_code=status.HTTP_201_CREATED)
def request_coach(
    coach_id: int,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "athlete")

    if current_athlete.coach_id is not None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="You already have a coach")

    existing_pending = db.query(CoachConnectionRequest).filter(
        CoachConnectionRequest.athlete_id == current_athlete.id,
        CoachConnectionRequest.status == "pending",
    ).first()
    if existing_pending:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="You already have a pending request")

    coach = db.query(Athlete).filter(Athlete.id == coach_id, Athlete.role == "coach").first()
    if not coach:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Coach not found")

    new_request = CoachConnectionRequest(athlete_id=current_athlete.id, coach_id=coach_id, status="pending")
    db.add(new_request)
    try:
        db.commit()
    except IntegrityError:
        # Two requests at once: the database allows one pending per athlete.
        db.rollback()
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="You already have a pending request")
    db.refresh(new_request)
    return new_request


@router.get("/me/requests", response_model=List[ConnectionRequestOut])
def list_pending_requests(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "coach")

    requests = db.query(CoachConnectionRequest).filter(
        CoachConnectionRequest.coach_id == current_athlete.id,
        CoachConnectionRequest.status == "pending",
    ).order_by(CoachConnectionRequest.created_at.asc()).all()

    athlete_ids = {r.athlete_id for r in requests}
    athletes = {a.id: a for a in db.query(Athlete).filter(Athlete.id.in_(athlete_ids)).all()} if athlete_ids else {}

    result = []
    for r in requests:
        out = ConnectionRequestOut.model_validate(r)
        if r.athlete_id in athletes:
            out.athlete = AthleteSummary.model_validate(athletes[r.athlete_id])
        result.append(out)
    return result


def _get_own_request_as_coach(request_id: int, current_athlete: Athlete, db: Session) -> CoachConnectionRequest:
    req = db.query(CoachConnectionRequest).filter(
        CoachConnectionRequest.id == request_id, CoachConnectionRequest.coach_id == current_athlete.id
    ).first()
    if not req:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Request not found")
    if req.status != "pending":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Request already resolved")
    return req


@router.post("/requests/{request_id}/accept", response_model=ConnectionRequestOut)
def accept_request(
    request_id: int,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "coach")
    req = _get_own_request_as_coach(request_id, current_athlete, db)

    athlete = db.query(Athlete).filter(Athlete.id == req.athlete_id).first()
    if not athlete:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Athlete not found")
    if athlete.coach_id is not None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Athlete already has a coach")

    req.status = "accepted"
    req.responded_at = utc_now()
    athlete.coach_id = current_athlete.id
    db.commit()
    db.refresh(req)
    return req


@router.post("/requests/{request_id}/reject", response_model=ConnectionRequestOut)
def reject_request(
    request_id: int,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "coach")
    req = _get_own_request_as_coach(request_id, current_athlete, db)

    req.status = "rejected"
    req.responded_at = utc_now()
    db.commit()
    db.refresh(req)
    return req


@router.delete("/requests/{request_id}", status_code=status.HTTP_204_NO_CONTENT)
def cancel_request(
    request_id: int,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    req = db.query(CoachConnectionRequest).filter(
        CoachConnectionRequest.id == request_id, CoachConnectionRequest.athlete_id == current_athlete.id
    ).first()
    if not req:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Request not found")
    if req.status != "pending":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Request already resolved")

    db.delete(req)
    db.commit()


@router.post("/me/invite-code", response_model=InviteCodeOut)
def generate_invite_code(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "coach")

    db.query(CoachInvite).filter(
        CoachInvite.coach_id == current_athlete.id, CoachInvite.revoked == False
    ).update({"revoked": True})

    code = secrets.token_urlsafe(INVITE_CODE_BYTES)
    invite = CoachInvite(coach_id=current_athlete.id, code=code, revoked=False)
    db.add(invite)
    db.commit()
    db.refresh(invite)
    return InviteCodeOut(code=invite.code, created_at=invite.created_at, expires_at=_invite_expires_at(invite))


@router.get("/me/invite-code", response_model=Optional[InviteCodeOut])
def get_invite_code(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "coach")

    invite = db.query(CoachInvite).filter(
        CoachInvite.coach_id == current_athlete.id, CoachInvite.revoked == False
    ).order_by(CoachInvite.created_at.desc()).first()
    if not invite or _invite_expires_at(invite) <= utc_now():
        return None
    return InviteCodeOut(code=invite.code, created_at=invite.created_at, expires_at=_invite_expires_at(invite))


@router.post("/join/{code}", response_model=CoachSummary)
def join_with_code(
    code: str,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "athlete")

    if current_athlete.coach_id is not None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="You already have a coach")

    _check_join_attempts(current_athlete.id)
    invite = None
    if len(code) <= 64:
        invite = db.query(CoachInvite).filter(CoachInvite.code == code, CoachInvite.revoked == False).first()
    if not invite or _invite_expires_at(invite) <= utc_now():
        _record_join_failure(current_athlete.id)
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Invalid or expired invite code")

    coach = db.query(Athlete).filter(Athlete.id == invite.coach_id, Athlete.role == "coach").first()
    if not coach:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Coach not found")

    # Joining by code supersedes any pending request, so the athlete never has
    # both a coach and a pending request at once.
    db.query(CoachConnectionRequest).filter(
        CoachConnectionRequest.athlete_id == current_athlete.id,
        CoachConnectionRequest.status == "pending",
    ).delete(synchronize_session=False)
    current_athlete.coach_id = coach.id
    db.commit()
    return coach


@router.delete("/me/athletes/{athlete_id}", status_code=status.HTTP_204_NO_CONTENT)
def disconnect_athlete(
    athlete_id: int,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "coach")

    athlete = db.query(Athlete).filter(Athlete.id == athlete_id, Athlete.coach_id == current_athlete.id).first()
    if not athlete:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Athlete not found")

    athlete.coach_id = None
    db.commit()


@router.post("/me/leave", status_code=status.HTTP_204_NO_CONTENT)
def leave_coach(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "athlete")

    if current_athlete.coach_id is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="You don't have a coach")

    current_athlete.coach_id = None
    db.commit()


@router.get("/me/connection-status", response_model=ConnectionStatusOut)
def connection_status(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    _require_role(current_athlete, "athlete")

    if current_athlete.coach_id is not None:
        coach = db.query(Athlete).filter(Athlete.id == current_athlete.coach_id).first()
        return ConnectionStatusOut(connected_coach=coach)

    pending = db.query(CoachConnectionRequest).filter(
        CoachConnectionRequest.athlete_id == current_athlete.id,
        CoachConnectionRequest.status == "pending",
    ).first()
    if pending:
        out = ConnectionRequestOut.model_validate(pending)
        coach = db.query(Athlete).filter(Athlete.id == pending.coach_id).first()
        if coach:
            out.coach = CoachSummary.model_validate(coach)
        return ConnectionStatusOut(pending_request=out)

    return ConnectionStatusOut()
