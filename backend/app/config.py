import os

from pydantic import AliasChoices, Field, field_validator
from pydantic_settings import BaseSettings, NoDecode, SettingsConfigDict
from typing import Annotated, List, Optional

DEFAULT_SECRET_KEY = "your-secret-key-change-in-production-use-env-variable"


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        env_prefix="",
    )

    SECRET_KEY: str = Field(
        DEFAULT_SECRET_KEY,
        description="Secret key for signing tokens. Must be changed in production.",
    )
    ALGORITHM: str = Field("HS256")
    ACCESS_TOKEN_EXPIRE_MINUTES: int = Field(15, gt=0, le=15)
    # Accept legacy .env files, but do not use this insecurely long lifetime.
    ACCESS_TOKEN_EXPIRE_DAYS: Optional[int] = Field(None, gt=0)
    DATABASE_URL: str = Field("sqlite:///./db.sqlite3")
    POSTGRES_USER: Optional[str] = Field(None)
    POSTGRES_PASSWORD: Optional[str] = Field(None)
    POSTGRES_DB: Optional[str] = Field(None)

    # Rate limiting
    # Per client IP, for requests without a valid access token (login,
    # signup, public pages).
    RATE_LIMIT_REQUESTS: int = Field(60)
    RATE_LIMIT_WINDOW_SECONDS: int = Field(60)
    # Per account, for requests with a valid access token. Counted by account
    # rather than IP so people sharing one Wi-Fi don't share one limit. A live
    # session sends about one request a second, so this leaves headroom.
    RATE_LIMIT_ACCOUNT_REQUESTS: int = Field(180, gt=0)
    # Header holding the real client IP, set by a proxy that overwrites any
    # value the client sends. On Render (which sets RENDER=true) Cloudflare
    # sits in front and sets CF-Connecting-IP. Elsewhere it is empty and the
    # entry added to X-Forwarded-For by the nearest proxy is used instead.
    CLIENT_IP_HEADER: str = Field(
        default_factory=lambda: "cf-connecting-ip" if os.environ.get("RENDER") else ""
    )
    RATE_LIMIT_KEY_PREFIX: str = Field("pocketcoach:rl")
    # Unset by default: rate limiting falls back to in-memory. Docker Compose,
    # CI and .env.example set REDIS_URL explicitly.
    REDIS_URL: Optional[str] = Field(None)
    REDIS_CONNECT_TIMEOUT_SECONDS: float = Field(1.0, gt=0)
    REDIS_RETRY_INTERVAL_SECONDS: float = Field(5.0, gt=0)
    # Threads for PBKDF2 password hashing (signup/login/reset). hashlib
    # releases the GIL, so hashes run in parallel on separate cores. Unset:
    # one per CPU available to the process (respecting a container CPU quota).
    PASSWORD_HASH_WORKERS: Optional[int] = Field(None, gt=0, le=64)
    # Comma-separated list, e.g. "https://fkcci.vercel.app,http://localhost:3000".
    # NoDecode stops pydantic-settings from parsing the env value as JSON, which
    # made any comma-separated value crash the app at startup. CORS_ORIGINS is
    # accepted as an alternative name.
    CORS_ALLOWED_ORIGINS: Annotated[List[str], NoDecode] = Field(
        default_factory=lambda: ["*"],
        validation_alias=AliasChoices("CORS_ALLOWED_ORIGINS", "CORS_ORIGINS"),
    )
    ENV: str = Field("development")

    # Password reset delivery is disabled when SMTP is not configured; reset
    # links and recipient addresses are never written to application logs.
    SMTP_HOST: Optional[str] = Field(None)
    SMTP_PORT: int = Field(587)
    SMTP_USERNAME: Optional[str] = Field(None)
    SMTP_PASSWORD: Optional[str] = Field(None)
    SMTP_FROM_EMAIL: Optional[str] = Field(None)
    SMTP_USE_TLS: bool = Field(True)
    FRONTEND_BASE_URL: str = Field("http://localhost:3000")

    @field_validator("CORS_ALLOWED_ORIGINS", mode="before")
    @classmethod
    def split_cors_origins(cls, v):
        if isinstance(v, str):
            return [origin.strip() for origin in v.split(",") if origin.strip()]
        return v

    @field_validator("DATABASE_URL")
    @classmethod
    def normalize_postgres_scheme(cls, v: str) -> str:
        # Render/Heroku hand out "postgres://" URLs, which SQLAlchemy 2.x rejects, and
        # SQLAlchemy 2.1 maps a bare "postgresql://" to psycopg 3, which is not
        # installed. Pin both to the psycopg2 driver from requirements.txt; URLs
        # that already name a driver ("postgresql+...://") are left alone.
        for prefix in ("postgres://", "postgresql://"):
            if v.startswith(prefix):
                return "postgresql+psycopg2://" + v[len(prefix):]
        return v

    @field_validator("SECRET_KEY")
    @classmethod
    def secret_key_not_default(cls, v: str) -> str:
        if v == "your-secret-key-change-in-production-use-env-variable":
            print("WARNING: SECRET_KEY is using the insecure default — set SECRET_KEY in environment for production")
        return v


settings = Settings()


def validate_production_security(config: Settings) -> None:
    """Reject configuration that would expose a production deployment."""
    if config.ENV.lower() != "production":
        return

    if config.SECRET_KEY == DEFAULT_SECRET_KEY or len(config.SECRET_KEY) < 32:
        raise RuntimeError("Production requires SECRET_KEY with at least 32 characters.")

    if "*" in config.CORS_ALLOWED_ORIGINS:
        raise RuntimeError("Production requires explicit CORS_ALLOWED_ORIGINS; wildcard CORS is not allowed.")

    if not config.SMTP_HOST or not config.SMTP_FROM_EMAIL:
        raise RuntimeError(
            "Production requires SMTP_HOST and SMTP_FROM_EMAIL for password-reset delivery."
        )

    if not config.SMTP_USE_TLS and config.SMTP_PORT != 465:
        raise RuntimeError(
            "Production requires encrypted SMTP: enable SMTP_USE_TLS or use port 465."
        )

    if bool(config.SMTP_USERNAME) != bool(config.SMTP_PASSWORD):
        raise RuntimeError(
            "SMTP_USERNAME and SMTP_PASSWORD must be configured together."
        )
