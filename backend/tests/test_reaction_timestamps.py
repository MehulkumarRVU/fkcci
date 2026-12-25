"""Reaction time must stay in seconds when some frames are dropped."""
import os
import sys

import pytest

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from app.pose_engine.base_analyzer import BaseAnalyzer

FRAME = [{"x": 0.5, "y": 0.5, "z": 0.0, "visibility": 0.9} for _ in range(33)]


class ScriptedAnalyzer(BaseAnalyzer):
    """Returns a fixed technique score per frame; None = frame not scorable."""

    def __init__(self, scores):
        super().__init__("boxing")
        self.scores = iter(scores)

    def get_supported_skills(self):
        return []

    def analyze_frame(self, landmarks, skill_name, skill_level="beginner", dominant_hand="right"):
        raise NotImplementedError

    def analyze_frame_full(self, *_args):
        score = next(self.scores)
        return {"score": score, "technique_accuracy": score, "balance_score": score}


def _reaction(scores, seconds_per_frame):
    timestamps = [i * seconds_per_frame for i in range(len(scores))]
    result = ScriptedAnalyzer(scores).analyze_session([FRAME] * len(scores), "Jab", timestamps=timestamps)
    assert result["reaction_status"] == "measured"
    return result["reaction_score"]


GOOD_FAULT_GOOD = [100.0] * 5 + [20.0] * 8 + [100.0] * 15


@pytest.mark.parametrize("scores", [
    GOOD_FAULT_GOOD,
    [None] + GOOD_FAULT_GOOD,                      # one frame could not be scored
    GOOD_FAULT_GOOD + [100.0] * 40 + [-400.0],     # one outlier is rejected
])
def test_reaction_is_measured_in_seconds_even_when_a_frame_is_dropped(scores):
    slow, fast = _reaction(scores, 1.0), _reaction(scores, 0.1)
    assert fast > slow
    # Same recovery, same number of frames: only the clock differs.
    gap = 1.5 * (100.0 / slow - 1.0)
    assert fast == pytest.approx(100.0 * 1.5 / (1.5 + gap / 10), abs=0.1)
