from sqlalchemy import Column, Integer, String, Float, Boolean, Date, DateTime, ForeignKey, JSON
from sqlalchemy.orm import relationship
from ..time_utils import utc_now
from ..database import Base


class Athlete(Base):
    __tablename__ = "athletes"

    id = Column(Integer, primary_key=True, index=True)
    email = Column(String, unique=True, index=True, nullable=False)
    username = Column(String, unique=True, index=True, nullable=False)
    hashed_password = Column(String, nullable=False)
    
    # Role & Coach Assignment
    role = Column(String, default="athlete")  # athlete / coach
    coach_id = Column(Integer, ForeignKey("athletes.id"), nullable=True)  # Self-referential for coach assignment
    
    # Sports Profile
    sport_type = Column(String, nullable=False)  # active sport: table_tennis / boxing
    linked_sports = Column(String, default="", nullable=False)  # comma-separated enabled sports
    skill_level = Column(String, default="beginner")  # beginner / intermediate / advanced
    dominant_hand = Column(String, default="right")  # right / left
    adaptive_mode_enabled = Column(Boolean, default=False, nullable=False)
    adaptive_profile = Column(JSON, nullable=True)
    height = Column(Float, nullable=True)  # in cm
    weight = Column(Float, nullable=True)  # in kg
    training_frequency_per_week = Column(Integer, default=0)
    
    # Membership & Performance
    membership_tier = Column(String, default="free")  # free / pro
    # Start times (ISO, UTC) of sessions deleted within the free plan's 30 days:
    # deleting a session doesn't give it back. Holds nothing else about them.
    deleted_session_starts = Column(JSON, nullable=True)
    total_sessions = Column(Integer, default=0)
    performance_rating = Column(Float, default=0.0)  # 0-100

    # Gamification
    current_streak = Column(Integer, default=0)  # consecutive days with a completed session
    longest_streak = Column(Integer, default=0)
    last_session_date = Column(Date, nullable=True)  # date of the most recent completed session

    # Status
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime(timezone=True), default=utc_now)
    updated_at = Column(DateTime(timezone=True), default=utc_now, onupdate=utc_now)
    
    # Relationships
    sessions = relationship("Session", back_populates="athlete", cascade="all, delete-orphan")
    coached_athletes = relationship("Athlete", remote_side=[id], backref="coach")
