from typing import Any, Dict, List
from ..base_analyzer import BaseAnalyzer
from ..shared.utils import PoseUtils
from ..shared.body_units import body_unit, in_body_units
from ..shared.thresholds import KNEE_LEVEL_DIFF_MAX


class CourtAnalyzer(BaseAnalyzer):
    def __init__(self, sport_type: str = "court"):
        super().__init__(sport_type=sport_type)

    def analyze_frame(self, landmarks: List[Dict[str, float]], skill_name: str,
                       skill_level: str = "beginner", dominant_hand: str = "right") -> Dict[str, Any]:
        feedback = []
        technique_score = 100.0

        # Jump/landing checks using knees
        left_knee = PoseUtils.get_landmark(landmarks, PoseUtils.LANDMARKS["LEFT_KNEE"])
        right_knee = PoseUtils.get_landmark(landmarks, PoseUtils.LANDMARKS["RIGHT_KNEE"])

        knee_diff = None
        if PoseUtils.is_confident(left_knee) and PoseUtils.is_confident(right_knee):
            knee_diff = in_body_units(abs(left_knee["y"] - right_knee["y"]), body_unit(landmarks))
        delta, msg = self.check_max(
            knee_diff, KNEE_LEVEL_DIFF_MAX, skill_level, penalty=10,
            pass_msg="✅ Even leg drive/landing.",
            fail_msg="⚠️ Uneven knee bend/landing - try to land symmetrically.",
        )
        technique_score += delta
        if msg:
            feedback.append(msg)

        balance_score, balance_feedback = PoseUtils.analyze_balance(landmarks)
        feedback.append(balance_feedback)

        technique_score = max(0.0, technique_score)
        overall_score = self.blend_scores(technique_score, balance_score, 0.6)

        return {
            "score": overall_score,
            "technique_accuracy": technique_score,
            "balance_score": balance_score,
            "feedback": feedback,
        }

    def get_supported_skills(self) -> List[str]:
        return ["Jump", "Landing", "Lateral Shuffle", "Block"]
