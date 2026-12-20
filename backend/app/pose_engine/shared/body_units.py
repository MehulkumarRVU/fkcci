"""Body-relative distances, so feedback does not depend on how far the athlete stands from the camera.

Distances measured in frame fractions change when the athlete steps back, moves sideways
in the frame, or uses a wider lens. Dividing by a body length removes that.

Body unit = max(torso length, 1.4 x shoulder width), both 2D:
  * torso length (mid-shoulder to mid-hip) is stable for front and side views, but shrinks
    when the athlete leans toward or away from the camera;
  * shoulder width does not shrink in that case, but collapses in a side view.
Taking the larger keeps the unit stable in both cases. 1.4 x shoulder width is just below
one torso length for most people (median shoulder width = 0.64 torso lengths, measured on
672 full-body athlete images), so for an upright athlete the unit is the torso length.

Landmarks must already be in one unit on both axes (see aspect.py).
"""
import math
from typing import Dict, List, Optional

from .confidence import DEFAULT_GATE

SHOULDER_WIDTH_FACTOR = 1.4
_TORSO = (11, 12, 23, 24)


def _mid(a: Dict[str, float], b: Dict[str, float]):
    return ((a["x"] + b["x"]) / 2, (a["y"] + b["y"]) / 2)


def body_unit(landmarks: List[Dict[str, float]]) -> Optional[float]:
    """One body unit in landmark coordinates, or None when shoulders/hips aren't confidently visible."""
    if len(landmarks) <= max(_TORSO):
        return None
    ls, rs, lh, rh = (landmarks[i] for i in _TORSO)
    if not all(p and DEFAULT_GATE.is_confident(p) for p in (ls, rs, lh, rh)):
        return None
    torso = math.dist(_mid(ls, rs), _mid(lh, rh))
    shoulders = math.dist((ls["x"], ls["y"]), (rs["x"], rs["y"]))
    unit = max(torso, SHOULDER_WIDTH_FACTOR * shoulders)
    return unit if unit > 1e-6 else None


def in_body_units(distance: Optional[float], unit: Optional[float]) -> Optional[float]:
    """distance / unit, or None when either is unknown (checks then skip instead of guessing)."""
    if distance is None or unit is None:
        return None
    return distance / unit


def torso_lean_degrees(landmarks: List[Dict[str, float]]) -> Optional[float]:
    """Angle of the hip-to-shoulder line from vertical, in degrees (0 = upright). Scale-free."""
    if len(landmarks) <= max(_TORSO):
        return None
    ls, rs, lh, rh = (landmarks[i] for i in _TORSO)
    if not all(p and DEFAULT_GATE.is_confident(p) for p in (ls, rs, lh, rh)):
        return None
    (sx, sy), (hx, hy) = _mid(ls, rs), _mid(lh, rh)
    if abs(sx - hx) < 1e-12 and abs(sy - hy) < 1e-12:
        return None
    return math.degrees(math.atan2(abs(sx - hx), abs(sy - hy)))
