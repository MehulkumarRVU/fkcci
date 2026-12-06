"""Server-side rules for user-supplied account fields, in one place.

The frontend has matching hints (HTML pattern/minlength/maxlength), but these
are the rules that count: every API path that accepts these fields uses the
types below, so a direct API call can't bypass them.
"""
import re
from typing import Annotated, Literal

from pydantic import AfterValidator

USERNAME_MIN_LENGTH = 3
USERNAME_MAX_LENGTH = 30
USERNAME_ALLOWED = re.compile(r"[A-Za-z0-9_.-]+")

PASSWORD_MIN_LENGTH = 6
# Upper bound only to stop multi-megabyte "passwords" being hashed.
PASSWORD_MAX_LENGTH = 128

SKILL_LEVELS = ("beginner", "intermediate", "advanced")
DOMINANT_HANDS = ("right", "left")

NOTE_MAX_LENGTH = 5000


def validate_username(value: str) -> str:
    if not USERNAME_MIN_LENGTH <= len(value) <= USERNAME_MAX_LENGTH:
        raise ValueError(
            f"Username must be {USERNAME_MIN_LENGTH}-{USERNAME_MAX_LENGTH} characters long"
        )
    if not USERNAME_ALLOWED.fullmatch(value):
        raise ValueError(
            "Username can only contain letters, numbers, underscores (_), periods (.) and hyphens (-)"
        )
    return value


def validate_password(value: str) -> str:
    if len(value) < PASSWORD_MIN_LENGTH:
        raise ValueError(f"Password must be at least {PASSWORD_MIN_LENGTH} characters")
    if len(value) > PASSWORD_MAX_LENGTH:
        raise ValueError(f"Password must be at most {PASSWORD_MAX_LENGTH} characters")
    return value


def is_valid_username(value: object) -> bool:
    try:
        return isinstance(value, str) and validate_username(value) == value
    except ValueError:
        return False


Username = Annotated[str, AfterValidator(validate_username)]
Password = Annotated[str, AfterValidator(validate_password)]
SkillLevel = Literal["beginner", "intermediate", "advanced"]
DominantHand = Literal["right", "left"]
