// Port of backend/app/pose_engine/sports/ai_gym_coach_analyzer.py (frame level).
import 'dart:math' as math;

import '../geometry.dart';
import '../landmark.dart';
import '../scoring.dart';
import 'base.dart';

bool isPushUpSkill(String skill) {
  final s = skill.toLowerCase();
  return s.contains('push-up') || s.contains('push up') || s.contains('pushup');
}

class GymAnalyzer extends Analyzer {
  const GymAnalyzer([super.sport = 'gym']);

  @override
  List<String> get skills => const ['Squat Form', 'Push-Up Form', 'Rep Counting'];

  @override
  bool hasTechniqueChecks(String skill) => skill != 'Rep Counting';

  @override
  FrameResult analyzeFrame(Pose p, String skill, String level, String hand) {
    final feedback = <String>[];
    final angles = <String, double>{};
    var technique = 100.0;
    final hip = landmarkAt(p, L.leftHip), knee = landmarkAt(p, L.leftKnee), ankle = landmarkAt(p, L.leftAnkle);
    final sh = landmarkAt(p, L.leftShoulder), el = landmarkAt(p, L.leftElbow), wr = landmarkAt(p, L.leftWrist);

    if (skill.toLowerCase().contains('squat')) {
      final k = angleSafe(hip, knee, ankle);
      if (k != null) angles['knee_flexion'] = k;
      final (d, msg) = checkMax(k, 140, level,
          penalty: 8, pass: '✅ Deep squat — good range of motion.', fail: '⚠️ Not deep enough — lower hips to improve range.');
      technique += d;
      if (msg != null) feedback.add(msg);
    } else if (isPushUpSkill(skill)) {
      final e = angleSafe(sh, el, wr);
      if (e != null) angles['elbow_flexion'] = e;
      final (d1, m1) = checkMax(e, 100, level,
          penalty: 8, pass: '✅ Good depth — chest low on the down phase.', fail: '⚠️ Lower further for full range of motion.');
      technique += d1;
      if (m1 != null) feedback.add(m1);
      final line = angleSafe(sh, hip, knee);
      if (line != null) angles['body_line'] = line;
      final (d2, m2) = checkMin(line, 160, level,
          penalty: 10,
          pass: '✅ Straight body line - good core engagement.',
          fail: '⚠️ Hips sagging or piking - keep your core tight.');
      technique += d2;
      if (m2 != null) feedback.add(m2);
    }

    final (balance, balanceMsg) = analyzeBalance(p);
    feedback.add(balanceMsg);
    technique = math.max(0.0, technique);
    return FrameResult(
      score: blendScores(technique, balance, 0.6),
      techniqueAccuracy: technique,
      balanceScore: balance,
      feedback: feedback,
      jointAngles: angles,
    );
  }
}
