"""Compatibility shim.

The skill-level tolerance logic that used to live here now lives in
skill_profiles.py (ToleranceProfile per beginner/intermediate/advanced,
covering range width, penalty scaling, and feedback detail together). This
module re-exports the same function names so the sport analyzers that
already import `from ..shared.thresholds import scale_penalty, effective_min,
effective_max, widen_range` keep working unchanged; new code should prefer
importing directly from skill_profiles.
"""
from .confidence import VISIBILITY_THRESHOLD  # noqa: F401 - re-exported for existing imports
from .skill_profiles import (  # noqa: F401
    PROFILES as SKILL_LEVEL_TOLERANCE,
    effective_max,
    effective_min,
    get_profile as get_tolerance_profile,
    scale_penalty,
    widen_range,
)

# Distance thresholds are in BODY UNITS (see body_units.py: ~one torso length), so
# feedback does not change when the athlete stands closer, further, or off-centre.
#
# Conversion from the old frame-fraction values: at the reference framing (athlete
# nose-to-toe = 80% of a 16:9 frame's height) one body unit is 0.31 frame heights
# (old y-thresholds) or 0.176 frame widths (old x-thresholds), so behaviour there is
# unchanged. Values marked RECALIBRATED were above the 95th percentile of what real
# bodies can produce (measured on 672 full-body athlete images: hip width median 0.39,
# p95 0.56 body units), so the check almost never passed; they now sit near the median.

# Balance (PoseUtils.analyze_balance, every sport). Width checks are ratios already.
BALANCE_NARROW_RATIO = 0.8
BALANCE_WIDE_RATIO = 2.0
BALANCE_LEVEL_DIFF = 0.16          # ankle height difference (was 0.05 frame heights)

# Hip rotation / weight shift = horizontal hip width. RECALIBRATED from 0.57-0.68.
HIP_ROTATION_MIN = 0.40            # boxing Cross, combat strikes, tennis weight shift, JS pivot

TABLE_TENNIS_ELBOW_DROP_MAX = 0.32  # elbow below shoulder (was 0.1 frame heights)
TORSO_LEAN_MAX_DEG = 25.0           # fitness posture; was 0.08 frame widths of shoulder-hip offset (~27 deg)
HEAD_OFFSET_MAX = 0.34              # archery nose vs shoulder midline (was 0.06 frame widths)
TENNIS_HEAD_OFFSET_MAX = 0.40       # tennis nose vs shoulder midline (was 0.07 frame widths)
ANCHOR_DISTANCE_MAX = 0.85          # archery draw hand to nose (was 0.15 frame widths)
RELEASE_DISTANCE_MIN = 0.11         # archery release follow-through (was 0.02 frame widths)
KNEE_LEVEL_DIFF_MAX = 0.26          # basketball/court uneven knees (was 0.08 frame heights)
TENNIS_KNEE_LEVEL_DIFF_MAX = 0.19   # tennis uneven knees (was 0.06 frame heights)
LUNGE_KNEE_SEPARATION_MIN = 0.16    # fencing lunge (was 0.05 frame heights)
JUMP_KNEE_RISE_MIN = 0.065          # basketball jump detection per frame (was 0.02 frame heights)

DEFAULT_TOLERANCE = 1.0


def get_tolerance(skill_level) -> float:
    return get_tolerance_profile(skill_level).range_multiplier
