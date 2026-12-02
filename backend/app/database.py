import os

from sqlalchemy import create_engine, inspect, text
from sqlalchemy.ext.declarative import declarative_base
from sqlalchemy.orm import sessionmaker

# Use DATABASE_URL in production (e.g. a Render PostgreSQL instance). SQLite is the
# local default; on hosts with an ephemeral disk (like Render's free tier) a SQLite
# file is wiped on every redeploy/restart, so all accounts would be lost.
SQLALCHEMY_DATABASE_URL = os.getenv("DATABASE_URL", "sqlite:///./pocketcoach.db")

# Render/Heroku hand out "postgres://" URLs, which SQLAlchemy 2.x no longer accepts.
if SQLALCHEMY_DATABASE_URL.startswith("postgres://"):
    SQLALCHEMY_DATABASE_URL = SQLALCHEMY_DATABASE_URL.replace("postgres://", "postgresql://", 1)

IS_SQLITE = SQLALCHEMY_DATABASE_URL.startswith("sqlite")

engine = create_engine(
    SQLALCHEMY_DATABASE_URL,
    connect_args={"check_same_thread": False} if IS_SQLITE else {},
    pool_pre_ping=not IS_SQLITE,
)

SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

Base = declarative_base()


def get_db():
    """Database dependency for FastAPI routes"""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def init_database():
    """Initialize database and create all tables"""
    # Import models so they are registered on Base before create_all
    from . import models  # noqa: F401

    Base.metadata.create_all(bind=engine)

    # Add columns introduced after the first release to older databases
    column_names = {column["name"] for column in inspect(engine).get_columns("athletes")}

    with engine.begin() as connection:
        if "linked_sports" not in column_names:
            connection.execute(text("ALTER TABLE athletes ADD COLUMN linked_sports VARCHAR DEFAULT '' NOT NULL"))

        if "role" not in column_names:
            connection.execute(text("ALTER TABLE athletes ADD COLUMN role VARCHAR DEFAULT 'athlete' NOT NULL"))

        if "coach_id" not in column_names:
            connection.execute(text("ALTER TABLE athletes ADD COLUMN coach_id INTEGER"))

        connection.execute(
            text(
                """
                UPDATE athletes
                SET linked_sports = sport_type
                WHERE linked_sports IS NULL OR TRIM(linked_sports) = ''
                """
            )
        )
