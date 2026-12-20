from typing import Any, Dict, List, Optional
from ..base_analyzer import BaseAnalyzer
from ..shared.mirroring import get_dominant_and_off_side
from ..shared.thresholds import scale_penalty
from ..shared.utils import PoseUtils
from ..shared.body_units import body_unit, in_body_units
from ..shared.thresholds import JUMP_KNEE_RISE_MIN, KNEE_LEVEL_DIFF_MAX


class BasketballAnalyzer(BaseAnalyzer):
    def __init__(self):
        super().__init__(sport_type="basketball")

    def analyze_frame(self, landmarks: List[Dict[str, float]], skill_name: str,
                       skill_level: str = "beginner", dominant_hand: str = "right") -> Dict[str, Any]:
        feedback = []
        technique_score = 100.0

        left_knee = PoseUtils.get_landmark(landmarks, PoseUtils.LANDMARKS["LEFT_KNEE"])
        right_knee = PoseUtils.get_landmark(landmarks, PoseUtils.LANDMARKS["RIGHT_KNEE"])
        # Shooting arm resolved from the athlete's dominant_hand - previously
        # this hardcoded RIGHT_WRIST/RIGHT_ELBOW regardless of dominant_hand,
        # so a left-handed athlete's shooting form was graded off their
        # non-shooting arm.
        shooting_side, _off_side, _side_label = get_dominant_and_off_side(landmarks, dominant_hand)
        shooting_wrist = shooting_side.wrist
        shooting_elbow = shooting_side.elbow

        # Shooting elbow alignment: elbow should be above wrist
        if PoseUtils.is_confident(shooting_wrist) and PoseUtils.is_confident(shooting_elbow):
            if shooting_wrist["y"] < shooting_elbow["y"]:
                feedback.append("✅ Elbow/wrist alignment good for shooting.")
            else:
                feedback.append("⚠️ Adjust elbow position for better shooting form.")
                technique_score -= scale_penalty(8.0, skill_level)

        # Jump/landing symmetry check
        knee_diff = None
        if PoseUtils.is_confident(left_knee) and PoseUtils.is_confident(right_knee):
            knee_diff = in_body_units(abs(left_knee["y"] - right_knee["y"]), body_unit(landmarks))
        delta, msg = self.check_max(
            knee_diff, KNEE_LEVEL_DIFF_MAX, skill_level, penalty=10,
            pass_msg="✅ Even landing mechanics.",
            fail_msg="⚠️ Asymmetric landing - try to land evenly.",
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

    def analyze_session(self, pose_sequence: List[List[Dict[str, float]]], skill_name: str,
                         skill_level: str = "beginner", dominant_hand: str = "right",
                         timestamps: Optional[List[float]] = None) -> Dict[str, Any]:
        result = super().analyze_session(pose_sequence, skill_name, skill_level, dominant_hand, timestamps)

        # Basic jump count estimation by detecting peaks (troughs in y) in
        # average knee height.
        # Knee heights in body units (median body unit over the session, so one
        # bad frame can't rescale the rest); no unit means no estimate.
        units = sorted(u for u in (body_unit(frame) for frame in pose_sequence) if u is not None)
        unit = units[len(units) // 2] if units else None
        knee_avgs = []
        for frame in pose_sequence:
            lk = PoseUtils.get_landmark(frame, PoseUtils.LANDMARKS["LEFT_KNEE"])
            rk = PoseUtils.get_landmark(frame, PoseUtils.LANDMARKS["RIGHT_KNEE"])
            knee_avgs.append((lk["y"] + rk["y"]) / 2 / unit if unit else 0.0)

        jumps = 0
        rise = JUMP_KNEE_RISE_MIN
        for i in range(1, len(knee_avgs) - 1):
            if unit and knee_avgs[i] < knee_avgs[i - 1] - rise and knee_avgs[i] < knee_avgs[i + 1] - rise:
                jumps += 1

        result["detailed"] = {"estimated_jumps": jumps}
        return result

    def get_supported_skills(self) -> List[str]:
        return ["Jump Shot", "Layup", "Landing Mechanics", "Footwork"]
