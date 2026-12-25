// Port of shared/scoring.py, shared/reference_compare.py and the result shape of
// BaseAnalyzer.analyze_frame_full.
import 'dart:math' as math;

const String calibrationStatus = 'heuristic_v2_biomechanics';
const String unreliableFeedback = '⚠️ Unable to evaluate reliably - move fully into frame and repeat the movement.';

class FrameResult {
  double? score, techniqueAccuracy, balanceScore;
  double poseConfidence;
  String evaluationStatus;
  List<String> reliabilityReasons;
  List<String> feedback;
  Map<String, double> jointAngles;
  Map<int, String> deviations;
  String? stance, dominantSideUsed;

  FrameResult({
    this.score,
    this.techniqueAccuracy,
    this.balanceScore,
    this.poseConfidence = 0,
    this.evaluationStatus = 'reliable',
    List<String>? reliabilityReasons,
    List<String>? feedback,
    Map<String, double>? jointAngles,
    Map<int, String>? deviations,
    this.stance,
    this.dominantSideUsed,
  })  : reliabilityReasons = reliabilityReasons ?? [],
        feedback = feedback ?? [],
        jointAngles = jointAngles ?? {},
        deviations = deviations ?? {};

  bool get isReliable => evaluationStatus == 'reliable';
}

/// combine_scores(...).as_dict(): technique clamped at 0, weighted blend.
FrameResult combineScores({
  required double technique,
  required double balance,
  required double weight,
  required List<String> feedback,
  Map<String, double>? jointAngles,
}) {
  final t = math.max(0.0, technique);
  return FrameResult(
    score: math.max(0.0, t * weight + balance * (1 - weight)),
    techniqueAccuracy: t,
    balanceScore: balance,
    feedback: feedback,
    jointAngles: jointAngles,
  );
}

double blendScores(double technique, double balance, double weight) =>
    math.max(0.0, technique * weight + balance * (1 - weight));

const double mediumDeviationFactor = 0.5;

/// 'low' (in range), 'medium' or 'high'; null when the value is unknown.
String? classifyDeviation(double? value, double low, double high) {
  if (value == null) return null;
  if (low <= value && value <= high) return 'low';
  final halfWidth = math.max((high - low) / 2.0, 1e-6);
  final overshoot = value < low ? (low - value) / halfWidth : (value - high) / halfWidth;
  return overshoot <= mediumDeviationFactor ? 'medium' : 'high';
}
