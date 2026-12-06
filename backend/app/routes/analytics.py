from typing import List, Optional
from datetime import datetime, timedelta
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict
from sqlalchemy.orm import Session
from sqlalchemy import func

from ..database import get_db
from ..models.session import Session as SessionModel
from ..models.athlete import Athlete
from ..services.profile_twin_service import get_athlete_twin
from .auth import get_current_athlete
from ..time_utils import as_utc, utc_now

router = APIRouter(prefix="/api/analytics", tags=["Analytics"])


@router.get("/me/profile-twin")
def get_my_profile_twin(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """The athlete's persistent 'digital twin': score-over-time trend and
    recurring joint-deviation tendencies aggregated across their session
    history."""
    return get_athlete_twin(current_athlete.id, db)


# Pydantic Models
# Scores are Optional: a completed session has no score when the server could
# not measure it (unsupported sport, low pose confidence, ended before
# scoring). Averages only include measured values and are None when there are
# none, so one unscored session can't break a report.
class SessionSummary(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    athlete_username: str
    sport_type: str
    session_type: str
    start_time: datetime
    end_time: Optional[datetime]
    duration_minutes: int
    is_completed: bool
    performance_score: Optional[float] = None
    technique_accuracy: Optional[float] = None
    reaction_score: Optional[float] = None
    balance_score: Optional[float] = None

class MonthlyStats(BaseModel):
    athlete_id: int
    athlete_username: str
    total_sessions: int
    completed_sessions: int
    avg_performance_score: Optional[float] = None
    avg_technique_accuracy: Optional[float] = None
    avg_reaction_score: Optional[float] = None
    avg_balance_score: Optional[float] = None
    highest_performance: Optional[float] = None
    lowest_performance: Optional[float] = None
    total_training_minutes: int = 0
    total_training_hours: float = 0.0


class AthleteReport(BaseModel):
    athlete_id: int
    athlete_username: str
    skill_level: str
    sport_type: str
    linked_sports: List[str]
    total_sessions: int
    this_month_sessions: int
    performance_rating: float
    monthly_stats: MonthlyStats
    recent_sessions: List[SessionSummary]


RECENT_WINDOW_DAYS = 30


def _require_coach(current_athlete: Athlete) -> None:
    if current_athlete.role != "coach":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only coaches can access this endpoint"
        )


def _window_start() -> datetime:
    return utc_now() - timedelta(days=RECENT_WINDOW_DAYS)


def _measured(values) -> List[float]:
    return [v for v in values if v is not None]


def _average(values) -> Optional[float]:
    measured = _measured(values)
    return round(sum(measured) / len(measured), 2) if measured else None


def _coached_athletes(coach: Athlete, db: Session) -> List[Athlete]:
    """The coach's currently connected athletes, ordered for stable output."""
    return (
        db.query(Athlete)
        .filter(Athlete.coach_id == coach.id, Athlete.role == "athlete")
        .order_by(Athlete.username.asc(), Athlete.id.asc())
        .all()
    )


# Routes
@router.get("/coach/athletes", response_model=List[dict])
def get_coach_athletes(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """The current coach's athletes, with their 30-day and all-time session
    counts (two grouped queries, so the dashboard needs no per-athlete calls)."""
    _require_coach(current_athlete)
    athletes = _coached_athletes(current_athlete, db)
    athlete_ids = [a.id for a in athletes]

    all_time, this_month = {}, {}
    if athlete_ids:
        all_time = dict(
            db.query(SessionModel.athlete_id, func.count(SessionModel.id))
            .filter(SessionModel.athlete_id.in_(athlete_ids))
            .group_by(SessionModel.athlete_id)
            .all()
        )
        this_month = dict(
            db.query(SessionModel.athlete_id, func.count(SessionModel.id))
            .filter(SessionModel.athlete_id.in_(athlete_ids), SessionModel.created_at >= _window_start())
            .group_by(SessionModel.athlete_id)
            .all()
        )

    return [
        {
            "id": athlete.id,
            "username": athlete.username,
            "email": athlete.email,
            "skill_level": athlete.skill_level,
            "sport_type": athlete.sport_type,
            "linked_sports": athlete.linked_sports.split(',') if athlete.linked_sports else [],
            "created_at": athlete.created_at,
            "total_sessions": all_time.get(athlete.id, 0),
            "this_month_sessions": this_month.get(athlete.id, 0),
        }
        for athlete in athletes
    ]


def build_athlete_monthly_report(athlete_id: int, current_athlete: Athlete, db: Session) -> AthleteReport:
    """Shared data-gathering for the monthly report - used by both the JSON
    endpoint below and the coach PDF export route, so the 30-day aggregation
    logic exists in exactly one place."""
    _require_coach(current_athlete)

    athlete = db.query(Athlete).filter(Athlete.id == athlete_id).first()
    if not athlete:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Athlete not found"
        )

    # Checked against the database on every request, so a coach loses access
    # the moment either side disconnects.
    if athlete.coach_id != current_athlete.id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="You don't have permission to view this athlete's data"
        )

    total_sessions = (
        db.query(func.count(SessionModel.id)).filter(SessionModel.athlete_id == athlete_id).scalar() or 0
    )
    window_start = _window_start()
    recent_sessions = (
        db.query(SessionModel)
        .filter(SessionModel.athlete_id == athlete_id, SessionModel.created_at >= window_start)
        .order_by(SessionModel.created_at.desc(), SessionModel.id.desc())
        .all()
    )
    # SQLite drops timezones; re-check the boundary in Python on aware datetimes.
    recent_sessions = [s for s in recent_sessions if as_utc(s.created_at) >= window_start]
    completed_sessions = [s for s in recent_sessions if s.is_completed]

    performances = _measured(s.performance_score for s in completed_sessions)
    training_minutes = sum(s.duration_minutes or 0 for s in completed_sessions)

    monthly_stats = MonthlyStats(
        athlete_id=athlete_id,
        athlete_username=athlete.username,
        total_sessions=len(recent_sessions),
        completed_sessions=len(completed_sessions),
        avg_performance_score=_average(performances),
        avg_technique_accuracy=_average(s.technique_accuracy for s in completed_sessions),
        avg_reaction_score=_average(s.reaction_score for s in completed_sessions),
        avg_balance_score=_average(s.balance_score for s in completed_sessions),
        highest_performance=round(max(performances), 2) if performances else None,
        lowest_performance=round(min(performances), 2) if performances else None,
        total_training_minutes=training_minutes,
        total_training_hours=round(training_minutes / 60, 1),
    )

    recent_summary = [
        SessionSummary(
            id=s.id,
            athlete_username=athlete.username,
            sport_type=s.sport_type,
            session_type=s.session_type,
            start_time=s.start_time,
            end_time=s.end_time,
            duration_minutes=s.duration_minutes or 0,
            is_completed=s.is_completed,
            performance_score=s.performance_score,
            technique_accuracy=s.technique_accuracy,
            reaction_score=s.reaction_score,
            balance_score=s.balance_score
        )
        for s in recent_sessions[:10]
    ]

    return AthleteReport(
        athlete_id=athlete_id,
        athlete_username=athlete.username,
        skill_level=athlete.skill_level or "beginner",
        sport_type=athlete.sport_type,
        linked_sports=athlete.linked_sports.split(',') if athlete.linked_sports else [],
        total_sessions=total_sessions,
        this_month_sessions=len(recent_sessions),
        performance_rating=athlete.performance_rating or 0.0,
        monthly_stats=monthly_stats,
        recent_sessions=recent_summary
    )


@router.get("/coach/athlete/{athlete_id}/monthly-report", response_model=AthleteReport)
def get_athlete_monthly_report(
    athlete_id: int,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """Get detailed monthly report for an athlete (coach only)"""
    return build_athlete_monthly_report(athlete_id, current_athlete, db)


@router.get("/coach/summary")
def get_coach_summary(
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db)
):
    """Summary of the coach's athletes over the last 30 days.

    One query for athletes and one for their sessions; everything else is
    computed in memory. Ties are broken by username so the leaderboard order
    is stable between requests.
    """
    _require_coach(current_athlete)
    coached_athletes = _coached_athletes(current_athlete, db)
    usernames = {a.id: a.username for a in coached_athletes}

    if not coached_athletes:
        return {
            "total_athletes": 0,
            "total_sessions_this_month": 0,
            "completed_sessions_this_month": 0,
            "avg_performance_across_athletes": None,
            "most_active_athlete": None,
            "top_performers": []
        }

    window_start = _window_start()
    monthly_sessions = [
        s for s in db.query(SessionModel).filter(
            SessionModel.athlete_id.in_(list(usernames)),
            SessionModel.created_at >= window_start,
        ).all()
        if as_utc(s.created_at) >= window_start
    ]
    completed = [s for s in monthly_sessions if s.is_completed]

    session_counts = {}
    scores_by_athlete = {}
    for s in monthly_sessions:
        session_counts[s.athlete_id] = session_counts.get(s.athlete_id, 0) + 1
    for s in completed:
        if s.performance_score is not None:
            scores_by_athlete.setdefault(s.athlete_id, []).append(s.performance_score)

    most_active = None
    if session_counts:
        most_active_id = min(session_counts, key=lambda aid: (-session_counts[aid], usernames[aid]))
        most_active = {"username": usernames[most_active_id], "sessions": session_counts[most_active_id]}

    averages = {aid: sum(scores) / len(scores) for aid, scores in scores_by_athlete.items()}
    ranked = sorted(averages, key=lambda aid: (-averages[aid], usernames[aid]))[:5]
    top_performers = [
        {"username": usernames[aid], "avg_performance": round(averages[aid], 2)}
        for aid in ranked
    ]

    return {
        "total_athletes": len(coached_athletes),
        "total_sessions_this_month": len(monthly_sessions),
        "completed_sessions_this_month": len(completed),
        "avg_performance_across_athletes": _average(s.performance_score for s in completed),
        "most_active_athlete": most_active,
        "top_performers": top_performers
    }
