from typing import List, Optional
from datetime import datetime, timedelta
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict, field_validator
from sqlalchemy.orm import Session

from ..database import get_db
from ..models.session import Session as SessionModel
from ..models.athlete import Athlete
from ..services.gamification_service import update_streak, check_and_award_achievements
from ..adaptive_training import (
    AdaptiveAnalysisConfig,
    ACTIVE_ADAPTIVE_CATEGORIES,
    is_exercise_supported,
)
from .auth import get_current_athlete
from ..time_utils import as_utc, utc_now

router = APIRouter(prefix="/api/sessions", tags=["Sessions"])

FREE_TIER_SESSIONS_PER_30_DAYS = 5


# Pydantic Models
class SessionCreate(BaseModel):
    sport_type: str
    session_type: str  # drill / sparring / shadow / match_simulation
    skill_name: Optional[str] = None
    adaptive: Optional[AdaptiveAnalysisConfig] = None


class SessionUpdate(BaseModel):
    # Scores (performance_score, technique_accuracy, reaction_score,
    # balance_score), joint_summary and scoring_version are deliberately NOT
    # accepted here: POST /api/analysis/analyze with this session's id
    # computes and stores them on the server. Any such fields a client still
    # sends are ignored (pydantic drops unknown fields), so older frontends
    # keep working but can no longer set their own score.
    end_time: Optional[datetime] = None
    duration_minutes: Optional[int] = None
    is_completed: Optional[bool] = None
    session_data: Optional[dict] = None
    adaptive_mode: Optional[bool] = None
    adaptive_setup: Optional[str] = None
    adaptive_exercise: Optional[str] = None
    adaptive_reference: Optional[dict] = None


class SessionResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    athlete_id: int
    sport_type: str
    session_type: str
    skill_name: Optional[str] = None
    start_time: datetime
    end_time: Optional[datetime]
    duration_minutes: int
    is_completed: bool
    performance_score: Optional[float] = None
    technique_accuracy: Optional[float] = None
    reaction_score: Optional[float] = None
    balance_score: Optional[float] = None
    session_data: Optional[dict]
    scoring_version: Optional[str] = None
    joint_summary: Optional[dict] = None
    adaptive_mode: bool = False
    adaptive_setup: Optional[str] = None
    adaptive_exercise: Optional[str] = None
    adaptive_reference: Optional[dict] = None
    created_at: datetime

    @field_validator("duration_minutes", mode="before")
    @classmethod
    def _no_duration_is_zero(cls, value):
        # Rows saved before updates refused a null duration.
        return 0 if value is None else value

    @field_validator("is_completed", mode="before")
    @classmethod
    def _no_completed_flag_is_false(cls, value):
        return False if value is None else value

def _measured_rating(db: Session, athlete_id: int) -> float:
    """Average over the athlete's completed sessions that have a score."""
    db.flush()
    scores = [score for (score,) in db.query(SessionModel.performance_score).filter(
        SessionModel.athlete_id == athlete_id,
        SessionModel.is_completed == True,
        SessionModel.performance_score.isnot(None),
    )]
    return sum(scores) / len(scores) if scores else 0.0


def _recent_deleted_starts(athlete: Athlete) -> List[str]:
    cutoff = utc_now() - timedelta(days=30)
    return [s for s in athlete.deleted_session_starts or [] if as_utc(datetime.fromisoformat(s)) >= cutoff]


# Routes
@router.post("/", response_model=SessionResponse, status_code=status.HTTP_201_CREATED)
def create_session(
    session_data: SessionCreate,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """Create a new training session"""
    from ..sports_registry import is_valid_sport

    # Validate sport type
    if not is_valid_sport(session_data.sport_type):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid sport_type"
        )
    if session_data.adaptive and session_data.sport_type not in ACTIVE_ADAPTIVE_CATEGORIES:
        raise HTTPException(status_code=400, detail="Adaptive training is unavailable for this category")
    if session_data.adaptive and not is_exercise_supported(
        session_data.sport_type, session_data.adaptive.exercise
    ):
        raise HTTPException(status_code=400, detail="Adaptive exercise is unavailable for this category")
    
    # Validate session type
    valid_session_types = ["drill", "sparring", "shadow", "match_simulation"]
    if session_data.session_type not in valid_session_types:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"session_type must be one of: {', '.join(valid_session_types)}"
        )

    # Free tier: capped at FREE_TIER_SESSIONS_PER_30_DAYS sessions in a
    # rolling 30-day window. Pro tier is unlimited.
    if current_athlete.membership_tier != "pro":
        thirty_days_ago = utc_now() - timedelta(days=30)
        recent_session_count = (
            db.query(SessionModel)
            .filter(SessionModel.athlete_id == current_athlete.id, SessionModel.start_time >= thirty_days_ago)
            .count()
        ) + len(_recent_deleted_starts(current_athlete))
        if recent_session_count >= FREE_TIER_SESSIONS_PER_30_DAYS:
            # 402 Payment Required, not 403 - the frontend's fetchWithAuth
            # treats any 403 as an expired/invalid session and force-logs
            # the athlete out, which is wrong for a plan-limit rejection
            # (the athlete's login is completely fine).
            raise HTTPException(
                status_code=status.HTTP_402_PAYMENT_REQUIRED,
                detail=(
                    f"Free tier is limited to {FREE_TIER_SESSIONS_PER_30_DAYS} sessions per 30 days, deleted ones included — "
                    "upgrade to Pro for unlimited sessions."
                ),
            )

    new_session = SessionModel(
        athlete_id=current_athlete.id,
        sport_type=session_data.sport_type,
        session_type=session_data.session_type,
        skill_name=session_data.skill_name,
        adaptive_mode=session_data.adaptive is not None,
        adaptive_setup=session_data.adaptive.setup if session_data.adaptive else None,
        adaptive_exercise=session_data.adaptive.exercise if session_data.adaptive else None,
        adaptive_reference=session_data.adaptive.reference.model_dump() if session_data.adaptive and session_data.adaptive.reference else None,
    )
    
    db.add(new_session)
    db.commit()
    db.refresh(new_session)
    
    return new_session


@router.get("/", response_model=List[SessionResponse])
def get_athlete_sessions(
    skip: int = 0,
    limit: int = 50,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """Get all sessions for the current athlete"""
    sessions = (
        db.query(SessionModel)
        .filter(SessionModel.athlete_id == current_athlete.id)
        .order_by(SessionModel.created_at.desc())
        .offset(skip)
        .limit(limit)
        .all()
    )
    return sessions


@router.get("/{session_id}", response_model=SessionResponse)
def get_session(
    session_id: int,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """Get a specific session by ID: the owner, or their current coach (read-only)."""
    session, _ = load_viewable_session(session_id, current_athlete, db)
    return session


def load_viewable_session(session_id: int, viewer: Athlete, db: Session):
    """Return (session, owner) if `viewer` may read it, else raise 404/403.

    Readers are the athlete who owns the session and the coach that athlete is
    connected to right now (checked against the database on every request, so
    disconnecting revokes access immediately). Changing or deleting a session
    stays owner-only.
    """
    session = db.query(SessionModel).filter(SessionModel.id == session_id).first()
    if not session:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Session not found")

    if session.athlete_id == viewer.id:
        return session, viewer

    if viewer.role == "coach":
        owner = db.query(Athlete).filter(Athlete.id == session.athlete_id).first()
        if owner is not None and owner.coach_id == viewer.id:
            return session, owner

    raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authorized to access this session")


@router.put("/{session_id}", response_model=SessionResponse)
def update_session(
    session_id: int,
    session_update: SessionUpdate,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """Update a session with performance data"""
    # Locked (where the database supports it) so a second completion or a late
    # analysis can't interleave with this one.
    session = db.query(SessionModel).filter(SessionModel.id == session_id).with_for_update().first()
    
    if not session:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Session not found"
        )
    
    # Ensure the session belongs to the current athlete
    if session.athlete_id != current_athlete.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to update this session"
        )
    
    # Capture completion state BEFORE applying the update - the field-update
    # loop below sets session.is_completed to the new value, so checking
    # session.is_completed afterward would always see it already True and
    # this whole block (total_sessions/performance_rating/gamification)
    # would silently never fire on a real completion.
    was_already_completed = session.is_completed

    if was_already_completed and session_update.is_completed is False:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A completed session cannot be reopened",
        )

    server_scored = bool((session.session_data or {}).get("server_scored"))

    # Update fields
    update_data = session_update.model_dump(exclude_unset=True)
    # A null for these means "not sent": they always hold a value, and clearing
    # is_completed would reopen a finished session.
    for key in ("is_completed", "duration_minutes", "adaptive_mode"):
        if update_data.get(key) is None:
            update_data.pop(key, None)
    client_session_data = update_data.pop("session_data", None)
    for key, value in update_data.items():
        setattr(session, key, value)

    # session_data holds the evaluation status. Once the server has scored
    # the session, its own record wins; before that the client may only
    # report why there is no score (e.g. "insufficient_evidence"), and can't
    # mark its note as server-produced.
    if client_session_data is not None and not server_scored:
        client_session_data.pop("server_scored", None)
        session.session_data = client_session_data

    # A session completed without a server analysis has no measured scores:
    # store honest nulls rather than the column defaults (0.0).
    if session_update.is_completed and not was_already_completed and not server_scored:
        session.performance_score = None
        session.technique_accuracy = None
        session.reaction_score = None
        session.balance_score = None

    # If session is completed, update athlete stats
    if session_update.is_completed and not was_already_completed:
        # Locked: two sessions completed at once must both be counted.
        db.refresh(current_athlete, with_for_update=True)
        current_athlete.total_sessions += 1
        
        # Performance rating: average over the sessions that have a score. A
        # session without one leaves the rating unchanged.
        if session.performance_score is not None:
            current_athlete.performance_rating = _measured_rating(db, current_athlete.id)

        current_athlete.updated_at = utc_now()

        # Gamification: streak + achievements update on the same
        # is_completed transition total_sessions/performance_rating already
        # use, so this fires exactly once per real completion.
        session_day = (session.start_time or utc_now()).date()
        update_streak(current_athlete, session_day)
        check_and_award_achievements(current_athlete, db, session)

    db.commit()
    db.refresh(session)
    
    return session


@router.delete("/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_session(
    session_id: int,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """Delete a session"""
    session = db.query(SessionModel).filter(SessionModel.id == session_id).first()
    
    if not session:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Session not found"
        )
    
    # Ensure the session belongs to the current athlete
    if session.athlete_id != current_athlete.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to delete this session"
        )
    
    was_rated = session.is_completed and session.performance_score is not None
    started = session.start_time
    db.delete(session)
    # Locked: two deletions at once must both be remembered.
    db.refresh(current_athlete, with_for_update=True)
    if started is not None:
        current_athlete.deleted_session_starts = [
            *(current_athlete.deleted_session_starts or []), as_utc(started).isoformat()
        ]
    current_athlete.deleted_session_starts = _recent_deleted_starts(current_athlete)
    if was_rated:
        current_athlete.performance_rating = _measured_rating(db, current_athlete.id)
    db.commit()
    
    return None


@router.get("/stats/summary")
def get_session_stats(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """Get session statistics summary for the current athlete"""
    sessions = db.query(SessionModel).filter(
        SessionModel.athlete_id == current_athlete.id,
        SessionModel.is_completed == True
    ).all()
    
    if not sessions:
        return {
            "total_sessions": 0,
            "total_minutes": 0,
            "average_performance": 0,
            "average_technique": 0,
            "average_reaction": 0,
            "average_balance": 0
        }
    
    total_minutes = sum(s.duration_minutes or 0 for s in sessions)
    measured_performance = [s.performance_score for s in sessions if s.performance_score is not None]
    measured_technique = [s.technique_accuracy for s in sessions if s.technique_accuracy is not None]
    measured_balance = [s.balance_score for s in sessions if s.balance_score is not None]
    avg_performance = (
        sum(measured_performance) / len(measured_performance)
        if measured_performance else None
    )
    avg_technique = (
        sum(measured_technique) / len(measured_technique)
        if measured_technique else None
    )
    # reaction_score is nullable (honest "not measured" instead of a
    # fabricated number) - average only over sessions where it was actually
    # measured rather than crashing or silently treating None as 0.
    measured_reactions = [s.reaction_score for s in sessions if s.reaction_score is not None]
    avg_reaction = sum(measured_reactions) / len(measured_reactions) if measured_reactions else None
    avg_balance = sum(measured_balance) / len(measured_balance) if measured_balance else None

    return {
        "total_sessions": len(sessions),
        "total_minutes": total_minutes,
        "average_performance": round(avg_performance, 2) if avg_performance is not None else None,
        "average_technique": round(avg_technique, 2) if avg_technique is not None else None,
        "average_reaction": round(avg_reaction, 2) if avg_reaction is not None else None,
        "average_balance": round(avg_balance, 2) if avg_balance is not None else None
    }
