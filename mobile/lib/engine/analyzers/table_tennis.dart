// Port of backend/app/pose_engine/sports/table_tennis_analyzer.py.
import '../body_units.dart';
import '../confidence.dart';
import '../geometry.dart';
import '../landmark.dart';
import '../scoring.dart';
import '../skill_profiles.dart';
import '../thresholds.dart';
import 'base.dart';

class TableTennisAnalyzer extends Analyzer {
  const TableTennisAnalyzer() : super('table_tennis');

  @override
  List<String> get skills => const [
        'Forehand Drive', 'Backhand Drive', 'Topspin', 'Backspin', 'Serve Technique', 'Side Shuffle Footwork', 'Smash',
      ];

  @override
  FrameResult analyzeFrame(Pose p, String skill, String level, String hand) {
    final feedback = <String>[];
    final angles = <String, double>{};
    final deviations = <int, String>{};
    var technique = 100.0;
    final (dom, _, side) = dominantAndOffSide(p, hand);
    final elbowIdx = side == 'left' ? L.leftElbow : L.rightElbow;
    final kneeIdx = side == 'left' ? L.leftKnee : L.rightKnee;

    final arm = angleSafe(dom.shoulder, dom.elbow, dom.wrist);
    if (arm != null) angles['arm_extension'] = arm;
    if (skill.contains('Drive') || skill.contains('Topspin')) {
      final (d, msg) = checkRange(arm, 130, 170, level,
          penalty: 10,
          pass: '✅ Good arm extension.',
          lowMsg: '❌ Elbow too bent - extend more.',
          highMsg: '⚠️ Arm too straight - slight bend needed.',
          lowPenalty: 15,
          highPenalty: 10);
      technique += d;
      if (msg != null) feedback.add(msg);
      final sev = classifyDeviation(arm, 130, 170);
      if (sev != null) deviations[elbowIdx] = sev;
    }

    final knee = angleSafe(dom.hip, dom.knee, dom.ankle);
    if (knee != null) angles['knee_flexion'] = knee;
    final (d, msg) = checkRange(knee, 140, 170, level,
        penalty: 10,
        pass: '✅ Good knee bend for stability.',
        lowMsg: '⚠️ Too much knee bend - raise up slightly.',
        highMsg: '❌ Insufficient knee bend - lower your stance.',
        lowPenalty: 10,
        highPenalty: 15);
    technique += d;
    if (msg != null) feedback.add(msg);
    final sev = classifyDeviation(knee, 140, 170);
    if (sev != null) deviations[kneeIdx] = sev;

    if (defaultGate.isConfident(dom.elbow) && defaultGate.isConfident(dom.shoulder)) {
      final drop = inBodyUnits(dom.elbow.y - dom.shoulder.y, bodyUnit(p));
      if (drop != null && drop > tableTennisElbowDropMax) {
        feedback.add('❌ Elbow too low - keep it up.');
        technique -= scalePenalty(15.0, level);
      }
    }

    if (skill.contains('Topspin') && defaultGate.isConfident(dom.wrist) && defaultGate.isConfident(dom.elbow)) {
      if (dom.wrist.y < dom.elbow.y) {
        feedback.add('✅ Good wrist position for topspin.');
      } else {
        feedback.add('⚠️ Wrist should be higher than elbow for topspin.');
        technique -= scalePenalty(10.0, level);
      }
    }

    final (balance, balanceMsg) = analyzeBalance(p);
    feedback.add(balanceMsg);
    final r = combineScores(technique: technique, balance: balance, weight: 0.7, feedback: feedback, jointAngles: angles);
    r.dominantSideUsed = side;
    r.deviations = deviations;
    return r;
  }
}
