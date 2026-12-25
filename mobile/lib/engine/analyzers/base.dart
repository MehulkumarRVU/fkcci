// Port of backend/app/pose_engine/base_analyzer.py (frame level) and shared/mirroring.py.
import '../confidence.dart';
import '../landmark.dart';
import '../scoring.dart';
import '../skill_profiles.dart';

typedef Check = (double delta, String? message);

abstract class Analyzer {
  final String sport;
  const Analyzer(this.sport);

  List<String> get skills;

  /// False for a skill that is offered but has no technique rules yet: its technique is
  /// reported as not measured, never as a perfect 100.
  bool hasTechniqueChecks(String skill) => true;

  /// One frame of rules; subclasses implement. Landmarks must be in frame units.
  FrameResult analyzeFrame(Pose pose, String skill, String level, String hand);

  /// analyzeFrame plus the reliability gate (BaseAnalyzer.analyze_frame_full).
  FrameResult analyzeFrameFull(Pose pose, String skill, String level, String hand) {
    final r = analyzeFrame(pose, skill, level, hand);
    final q = defaultGate.frameQuality(pose);
    r.poseConfidence = q.coverage;
    r.evaluationStatus = q.isReliable ? 'reliable' : 'insufficient_evidence';
    r.reliabilityReasons = List.of(q.reasons);
    if (!q.isReliable) {
      r.score = null;
      r.techniqueAccuracy = null;
      r.balanceScore = null;
      r.feedback = [unreliableFeedback];
    } else if (!hasTechniqueChecks(skill)) {
      // Only balance was measured, so the score is the balance score.
      r.techniqueAccuracy = null;
      r.score = r.balanceScore;
    }
    return r;
  }

  Check checkRange(double? value, double low, double high, String level,
      {required double penalty, String? pass, String? lowMsg, String? highMsg, double? lowPenalty, double? highPenalty}) {
    if (value == null) return (0.0, null);
    final (aLow, aHigh) = widenRange(low, high, level);
    if (aLow <= value && value <= aHigh) return (0.0, pass);
    if (value < aLow) return (-scalePenalty(lowPenalty ?? penalty, level), lowMsg ?? highMsg);
    return (-scalePenalty(highPenalty ?? penalty, level), highMsg ?? lowMsg);
  }

  Check checkMin(double? value, double minimum, String level,
      {required double penalty, required String pass, required String fail}) {
    if (value == null) return (0.0, null);
    return value >= effectiveMin(minimum, level) ? (0.0, pass) : (-scalePenalty(penalty, level), fail);
  }

  Check checkMax(double? value, double maximum, String level,
      {required double penalty, required String pass, required String fail}) {
    if (value == null) return (0.0, null);
    return value <= effectiveMax(maximum, level) ? (0.0, pass) : (-scalePenalty(penalty, level), fail);
  }
}

class Side {
  final Landmark shoulder, elbow, wrist, hip, knee, ankle;
  Side(Pose p, String side)
      : shoulder = landmarkAt(p, side == 'left' ? L.leftShoulder : L.rightShoulder),
        elbow = landmarkAt(p, side == 'left' ? L.leftElbow : L.rightElbow),
        wrist = landmarkAt(p, side == 'left' ? L.leftWrist : L.rightWrist),
        hip = landmarkAt(p, side == 'left' ? L.leftHip : L.rightHip),
        knee = landmarkAt(p, side == 'left' ? L.leftKnee : L.rightKnee),
        ankle = landmarkAt(p, side == 'left' ? L.leftAnkle : L.rightAnkle);
}

String normalizeHand(String? hand) {
  final s = (hand ?? 'right').trim().toLowerCase();
  return s == 'left' || s == 'right' ? s : 'right';
}

/// (dominant side, off side, dominant label) from the athlete's hand.
(Side, Side, String) dominantAndOffSide(Pose p, String? hand) {
  final side = normalizeHand(hand);
  return (Side(p, side), Side(p, side == 'right' ? 'left' : 'right'), side);
}

/// Orthodox leads with the left hand; southpaw (left-handed) is mirrored. (lead, power).
(String, String) boxingStanceSides(String? hand) => normalizeHand(hand) == 'left' ? ('right', 'left') : ('left', 'right');
