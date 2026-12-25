// Port of backend/app/pose_engine/sports/badminton_analyzer.py.
import 'dart:math' as math;

import '../confidence.dart';
import '../geometry.dart';
import '../landmark.dart';
import '../scoring.dart';
import '../skill_profiles.dart';
import 'base.dart';

class BadmintonAnalyzer extends Analyzer {
  const BadmintonAnalyzer() : super('badminton');

  @override
  List<String> get skills => const [
        'Serve Technique', 'Clear', 'Smash', 'Drop Shot', 'Net Play', 'Split Step Footwork', 'Defensive Block',
      ];

  @override
  bool hasTechniqueChecks(String skill) => !const {'Drop Shot', 'Defensive Block'}.contains(skill);

  @override
  FrameResult analyzeFrame(Pose p, String skill, String level, String hand) {
    final feedback = <String>[];
    final angles = <String, double>{};
    var technique = 100.0;
    final (dom, off, _) = dominantAndOffSide(p, hand);

    if (skill.contains('Serve') || skill.contains('Clear') || skill.contains('Smash')) {
      final arm = angleSafe(dom.shoulder, dom.elbow, dom.wrist);
      if (arm != null) {
        angles['arm_extension'] = arm;
        if (arm >= effectiveMin(150, level)) {
          feedback.add('✅ Strong extension and reach.');
        } else if (arm >= effectiveMin(130, level)) {
          feedback.add('⚠️ Good extension, keep the arm straighter for more power.');
          technique -= scalePenalty(10.0, level);
        } else {
          feedback.add('❌ Arm too bent - extend more through the shot.');
          technique -= scalePenalty(20.0, level);
        }
      }
    }

    if (skill.contains('Footwork') || skill.contains('Movement')) {
      final knee = angleSafe(off.hip, off.knee, off.ankle);
      if (knee != null) angles['knee_bend'] = knee;
      final (d, msg) = checkRange(knee, 140, 170, level,
          penalty: 10,
          pass: '✅ Good knee bend for quick badminton footwork.',
          lowMsg: '⚠️ Slightly bend your knees more for better balance.',
          highMsg: '⚠️ Avoid over-bending and losing mobility.',
          lowPenalty: 10,
          highPenalty: 5);
      technique += d;
      if (msg != null) feedback.add(msg);
    }

    if (skill.contains('Net Play') && defaultGate.isConfident(dom.wrist) && defaultGate.isConfident(dom.elbow)) {
      if (dom.wrist.y < dom.elbow.y) {
        feedback.add('✅ Good wrist position for net control.');
      } else {
        feedback.add('⚠️ Keep your racket hand higher for delicate net shots.');
        technique -= scalePenalty(10.0, level);
      }
    }

    final (balance, balanceMsg) = analyzeBalance(p);
    feedback.add(balanceMsg);
    technique = math.max(0.0, technique);
    return FrameResult(
      score: blendScores(technique, balance, 0.65),
      techniqueAccuracy: technique,
      balanceScore: balance,
      feedback: feedback,
      jointAngles: angles,
    );
  }
}
