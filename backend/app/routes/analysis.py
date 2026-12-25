from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field, model_validator
from sqlalchemy.orm import Session
from typing import List, Dict, Optional, Any
from ..database import get_db
from ..models.athlete import Athlete
from ..models.session import Session as SessionModel
from ..services.analysis_service import AnalysisService
from ..pose_engine.analyzer_factory import UnregisteredSportError
from ..pose_engine.shared.aspect import to_frame_units
from .auth import get_current_athlete
from ..adaptive_training import (
    AdaptiveAnalysisConfig,
    ACTIVE_ADAPTIVE_CATEGORIES,
    evaluate_adaptive_frame,
    is_exercise_supported,
)

router = APIRouter(prefix="/api/analysis", tags=["Analysis"])


# Pydantic Models
class FrameSize(BaseModel):
    """Camera frame size in pixels. Landmark x/y are fractions of width/height, so angles
    can only be computed correctly when the server knows the frame's shape."""
    frame_width: Optional[int] = Field(None, gt=0, le=16384)
    frame_height: Optional[int] = Field(None, gt=0, le=16384)

    @model_validator(mode="after")
    def _both_or_neither(self):
        if (self.frame_width is None) != (self.frame_height is None):
            raise ValueError("frame_width and frame_height must be sent together")
        return self

    def in_frame_units(self, landmarks: List[Dict[str, float]]) -> List[Dict[str, float]]:
        return to_frame_units(landmarks, self.frame_width, self.frame_height)


class PoseData(FrameSize):
    """One sample. Its own frame size wins over the request's: the size changes
    when a phone is turned during the session."""
    landmarks: List[Dict[str, float]]  # x, y, z, visibility for each landmark
    timestamp: float


class AnalysisRequest(FrameSize):
    sport_type: str
    skill_name: str
    pose_data: List[PoseData]
    session_id: Optional[int] = None
    adaptive: Optional[AdaptiveAnalysisConfig] = None

    def sample_in_frame_units(self, pose: PoseData) -> List[Dict[str, float]]:
        return (pose if pose.frame_width else self).in_frame_units(pose.landmarks)


class AnalysisResponse(BaseModel):
    sport_type: str
    skill_name: str
    supported: bool = True
    reason: Optional[str] = None
    overall_score: Optional[float] = None
    technique_accuracy: Optional[float] = None
    balance_score: Optional[float] = None
    reaction_score: Optional[float] = None
    reaction_status: Optional[str] = None
    pose_confidence: Optional[float] = None
    calibration_status: Optional[str] = None
    evaluation_status: Optional[str] = None
    reliability_reasons: List[str] = []
    feedback_messages: List[str] = []
    detailed_analysis: Dict[str, Any] = {}


class RealtimeFeedbackRequest(FrameSize):
    sport_type: str
    skill_name: str
    landmarks: List[Dict[str, float]]
    adaptive: Optional[AdaptiveAnalysisConfig] = None


def _athlete_context(current_athlete: Athlete):
    # getattr-defensive: some auth test doubles are minimal stand-ins without
    # every Athlete field populated.
    skill_level = getattr(current_athlete, "skill_level", None) or "beginner"
    dominant_hand = getattr(current_athlete, "dominant_hand", None) or "right"
    return skill_level, dominant_hand


def _validate_sport(sport_type: str):
    from ..sports_registry import is_valid_sport

    if not is_valid_sport(sport_type):
        raise HTTPException(status_code=400, detail="Invalid sport type")


def _analyzer_skill_name(sport_type: str, skill_name: str) -> str:
    """Skill names are unique across sports in the database, so a name two
    sports share is stored with its sport in front ("Badminton Smash"). The
    analyzers know it without the sport ("Smash")."""
    from ..sports_registry import SUPPORTED_SPORTS

    name = skill_name.strip()
    prefix = f"{SUPPORTED_SPORTS[sport_type]['name']} "
    return name[len(prefix):] if name.casefold().startswith(prefix.casefold()) else name


def _validate_skill(analyzer, skill_name: str) -> str:
    """Return the skill as the analyzer spells it (its rules compare the exact
    letters), or refuse a skill it has no rules for."""
    supported_skills = analyzer.get_supported_skills()
    name = _analyzer_skill_name(analyzer.sport_type, skill_name)
    spelling = {skill.casefold(): skill for skill in supported_skills}
    if supported_skills and name.casefold() not in spelling:
        raise HTTPException(
            status_code=400,
            detail={
                "message": "Unsupported skill for this sport",
                "sport_type": analyzer.sport_type,
                "skill_name": skill_name,
                "supported_skills": supported_skills,
            },
        )
    return spelling.get(name.casefold(), name)


def is_scorable(sport_type: str, skill_name: str) -> bool:
    """Whether the analyzers have rules for this skill of the catalogue."""
    try:
        analyzer = AnalysisService().analyzer_for(sport_type)
    except UnregisteredSportError:
        return False
    supported = {skill.casefold() for skill in analyzer.get_supported_skills()}
    return bool(supported) and _analyzer_skill_name(sport_type, skill_name).casefold() in supported


def _load_open_session(
    db: Session,
    session_id: int,
    current_athlete: Athlete,
    sport_type: str,
    skill_name: str,
    adaptive: Optional[AdaptiveAnalysisConfig] = None,
) -> SessionModel:
    """Fetch the session an analysis will score, refusing any the caller
    can't legitimately score: someone else's, an already-completed one (its
    scores are final), or one for a different sport or skill."""
    session = db.query(SessionModel).filter(SessionModel.id == session_id).first()
    # 404 rather than 403 for someone else's session: it doesn't reveal that
    # the id exists, and the frontend treats any 403 as an expired login.
    if session is None or session.athlete_id != getattr(current_athlete, "id", None):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Session not found")
    if session.is_completed:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Session is already completed; its scores can no longer change",
        )
    if session.sport_type != sport_type:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="sport_type does not match the session",
        )
    # Older sessions may have no skill recorded.
    if session.skill_name and (
        _analyzer_skill_name(sport_type, session.skill_name).casefold()
        != _analyzer_skill_name(sport_type, skill_name).casefold()
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="skill_name does not match the session",
        )
    # Adaptive exercises have their own scoring rules, whatever the skill is called.
    recorded = (session.adaptive_setup, session.adaptive_exercise) if session.adaptive_mode else None
    requested = (adaptive.setup, adaptive.exercise) if adaptive else None
    if recorded != requested:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="adaptive exercise does not match the session",
        )
    return session


def _store_server_scores(db: Session, session: SessionModel, result: Dict[str, Any]) -> None:
    """Persist the server-computed result on the session.

    This is the only way a session gets scores: PUT /api/sessions/{id} no
    longer accepts score fields from the browser, so a client can't simply
    claim a 100.
    """
    if result.get("supported") is False:
        values = {
            "performance_score": None,
            "technique_accuracy": None,
            "balance_score": None,
            "reaction_score": None,
            "joint_summary": None,
            "session_data": {
                "evaluation_status": "unsupported",
                "reason": result.get("reason"),
                "server_scored": True,
            },
        }
    else:
        values = {
            "performance_score": result.get("overall_score"),
            "technique_accuracy": result.get("technique_accuracy"),
            "balance_score": result.get("balance_score"),
            "reaction_score": result.get("reaction_score"),
            "joint_summary": (result.get("detailed_analysis") or {}).get("joint_deviation_summary"),
            "session_data": {
                "reaction_status": result.get("reaction_status"),
                "pose_confidence": result.get("pose_confidence"),
                "calibration_status": result.get("calibration_status"),
                "evaluation_status": result.get("evaluation_status"),
                "reliability_reasons": result.get("reliability_reasons", []),
                "server_scored": True,
            },
        }
    # The analysis takes a while; the session may have been completed meanwhile
    # and its (missing) score already counted in the athlete's stats. Checked in
    # the UPDATE itself, so it also holds on SQLite, which has no row locks.
    written = db.query(SessionModel).filter(
        SessionModel.id == session.id, SessionModel.is_completed.isnot(True)
    ).update(values, synchronize_session=False)
    if not written:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Session is already completed; its scores can no longer change",
        )
    db.commit()


@router.post("/analyze", response_model=AnalysisResponse)
def analyze_technique(
    request: AnalysisRequest,
    current_athlete: Athlete = Depends(get_current_athlete),
    db: Session = Depends(get_db),
):
    """Analyze a full buffered pose sequence from a session.

    Calls the analyzer's analyze_session implementation (temporal smoothing,
    low-confidence frame rejection, and a real event-based reaction_score)
    instead of only averaging independent single-frame scores - previously
    this endpoint looped analyze_frame per frame and never called
    analyze_session at all, which is why sport-specific session counters
    (e.g. boxing's combination_count) were dead code.
    """
    _validate_sport(request.sport_type)
    session = None
    if request.session_id is not None:
        session = _load_open_session(
            db, request.session_id, current_athlete, request.sport_type, request.skill_name, request.adaptive
        )

    result = _run_analysis(request, current_athlete)
    if session is not None:
        _store_server_scores(db, session, result)
    return result


def _run_analysis(request: AnalysisRequest, current_athlete: Athlete) -> Dict[str, Any]:
    if request.adaptive:
        if request.sport_type not in ACTIVE_ADAPTIVE_CATEGORIES:
            raise HTTPException(status_code=400, detail="Adaptive training is unavailable for this category")
        if not is_exercise_supported(request.sport_type, request.adaptive.exercise):
            raise HTTPException(status_code=400, detail="Adaptive exercise is unavailable for this category")
        _, dominant_hand = _athlete_context(current_athlete)
        adaptive_results = [
            evaluate_adaptive_frame(request.sample_in_frame_units(pose), request.adaptive, dominant_hand)
            for pose in request.pose_data
        ]
        reliable = [result for result in adaptive_results if result.get("score") is not None]
        feedback = list(dict.fromkeys(
            message for result in adaptive_results for message in result.get("feedback", [])
        ))
        scores = [result["score"] for result in reliable]
        return {
            "sport_type": request.sport_type,
            "skill_name": request.skill_name,
            "supported": True,
            "overall_score": round(sum(scores) / len(scores), 2) if scores else None,
            "technique_accuracy": round(sum(scores) / len(scores), 2) if scores else None,
            "balance_score": None,
            "reaction_score": None,
            "reaction_status": "not_measured",
            "pose_confidence": round(
                sum(float(result.get("pose_confidence", 0)) for result in adaptive_results)
                / len(adaptive_results), 2
            ) if adaptive_results else 0.0,
            "calibration_status": "adaptive_reference",
            "evaluation_status": "reliable" if reliable else "insufficient_evidence",
            "reliability_reasons": list(dict.fromkeys(
                reason for result in adaptive_results for reason in result.get("reliability_reasons", [])
            )),
            "feedback_messages": feedback,
            "detailed_analysis": {
                "adaptive": True,
                "setup": request.adaptive.setup,
                "exercise": request.adaptive.exercise,
                "camera_view": request.adaptive.camera_view,
                "frames_analyzed": len(request.pose_data),
                "observed_features": [
                    result.get("observed_features", {}) for result in reliable
                ],
            },
        }

    if not request.pose_data:
        raise HTTPException(status_code=400, detail="No pose data provided")

    skill_level, dominant_hand = _athlete_context(current_athlete)
    analysis_service = AnalysisService()
    skill_name = _validate_skill(
        analysis_service.analyzer_for(request.sport_type),
        request.skill_name,
    )

    pose_sequence = [request.sample_in_frame_units(pose) for pose in request.pose_data]
    timestamps = [pose.timestamp for pose in request.pose_data]

    try:
        session_result = analysis_service.analyze_session(
            request.sport_type, skill_name, pose_sequence, skill_level, dominant_hand, timestamps
        )
    except UnregisteredSportError as e:
        raise HTTPException(status_code=400, detail=str(e))

    if session_result.get("supported") is False:
        return {
            "sport_type": request.sport_type,
            "skill_name": request.skill_name,
            "supported": False,
            "reason": session_result.get("reason"),
            "feedback_messages": [],
            "detailed_analysis": {"frames_analyzed": len(pose_sequence)},
        }

    frame_results = [
        analysis_service.analyzer_for(request.sport_type).analyze_frame_full(
            landmarks, skill_name, skill_level, dominant_hand
        )
        for landmarks in pose_sequence
    ]

    all_feedback = []
    for result in frame_results:
        all_feedback.extend(result.get("feedback", []))
    unique_feedback = list(dict.fromkeys(all_feedback))

    # Per-joint deviation frequency across the session - the raw material a
    # persistent athlete "digital twin" profile aggregates over time to spot
    # recurring weaknesses (e.g. "elbow deviates 'high' in 40% of sessions").
    joint_deviation_summary: Dict[str, Dict[str, int]] = {}
    for result in frame_results:
        for landmark_index, severity in (result.get("deviations") or {}).items():
            key = str(landmark_index)
            joint_deviation_summary.setdefault(key, {"low": 0, "medium": 0, "high": 0})
            joint_deviation_summary[key][severity] = joint_deviation_summary[key].get(severity, 0) + 1

    frame_scores = [r["score"] for r in frame_results if r.get("score") is not None]
    reliability_reasons = list(dict.fromkeys(
        reason
        for result in frame_results
        for reason in result.get("reliability_reasons", [])
    ))
    detailed = {
        "frames_analyzed": len(frame_results),
        "score_range": {
            "min": min(frame_scores) if frame_scores else None,
            "max": max(frame_scores) if frame_scores else None,
        },
        "skill_analyzed": request.skill_name,
        "joint_deviation_summary": joint_deviation_summary,
        **(session_result.get("detailed") or {}),
    }

    return {
        "sport_type": request.sport_type,
        "skill_name": request.skill_name,
        "supported": True,
        "overall_score": session_result.get("overall_score"),
        "technique_accuracy": session_result.get("technique_accuracy"),
        "balance_score": session_result.get("balance_score"),
        "reaction_score": session_result.get("reaction_score"),
        "reaction_status": session_result.get("reaction_status"),
        "pose_confidence": session_result.get("pose_confidence"),
        "calibration_status": session_result.get("calibration_status"),
        "evaluation_status": session_result.get("evaluation_status"),
        "reliability_reasons": reliability_reasons or session_result.get("reliability_reasons", []),
        "feedback_messages": unique_feedback,
        "detailed_analysis": detailed,
    }


@router.post("/realtime-feedback")
def get_realtime_feedback(
    request: RealtimeFeedbackRequest,
    current_athlete: Athlete = Depends(get_current_athlete)
):
    """Get instant, structured feedback for a single frame."""
    _validate_sport(request.sport_type)

    if not request.landmarks:
        raise HTTPException(status_code=400, detail="No landmarks provided")
    if request.adaptive:
        if request.sport_type not in ACTIVE_ADAPTIVE_CATEGORIES:
            raise HTTPException(status_code=400, detail="Adaptive training is unavailable for this category")
        if not is_exercise_supported(request.sport_type, request.adaptive.exercise):
            raise HTTPException(status_code=400, detail="Adaptive exercise is unavailable for this category")
        _, dominant_hand = _athlete_context(current_athlete)
        return evaluate_adaptive_frame(request.in_frame_units(request.landmarks), request.adaptive, dominant_hand)

    skill_level, dominant_hand = _athlete_context(current_athlete)
    analysis_service = AnalysisService()
    skill_name = _validate_skill(
        analysis_service.analyzer_for(request.sport_type),
        request.skill_name,
    )

    try:
        result = analysis_service.analyze_frame(
            request.sport_type, skill_name, request.in_frame_units(request.landmarks),
            skill_level, dominant_hand
        )
    except UnregisteredSportError as e:
        raise HTTPException(status_code=400, detail=str(e))

    return result
