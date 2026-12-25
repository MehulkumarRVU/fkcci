// Port of backend/app/pose_engine/sports/fitness_analyzer.py.
import 'dart:math' as math;

import '../body_units.dart';
import '../geometry.dart';
import '../landmark.dart';
import '../scoring.dart';
import '../thresholds.dart';
import 'base.dart';

class FitnessAnalyzer extends Analyzer {
  const FitnessAnalyzer(super.sport);

  @override
  List<String> get skills => const ['Squat Form', 'Push-Up Form', 'Lunge Form', 'Plank Stability'];

  @override
  FrameResult analyzeFrame(Pose p, String skill, String level, String hand) {
    final feedback = <String>[];
    var technique = 100.0;
    final (d, msg) = checkMax(torsoLeanDegrees(p), torsoLeanMaxDeg, level,
        penalty: 8, pass: '✅ Good upright torso posture.', fail: '⚠️ Adjust torso alignment to keep spine neutral.');
    technique += d;
    if (msg != null) feedback.add(msg);
    final (balance, balanceMsg) = analyzeBalance(p);
    feedback.add(balanceMsg);
    technique = math.max(0.0, technique);
    return FrameResult(
      score: blendScores(technique, balance, 0.6),
      techniqueAccuracy: technique,
      balanceScore: balance,
      feedback: feedback,
    );
  }
}
