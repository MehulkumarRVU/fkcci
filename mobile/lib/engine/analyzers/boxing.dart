// Port of backend/app/pose_engine/sports/boxing_analyzer.py (analyze_frame).
import '../body_units.dart';
import '../confidence.dart';
import '../geometry.dart';
import '../landmark.dart';
import '../scoring.dart';
import '../skill_profiles.dart';
import '../thresholds.dart';
import 'base.dart';

class BoxingAnalyzer extends Analyzer {
  const BoxingAnalyzer() : super('boxing');

  @override
  List<String> get skills => const [
        'Jab', 'Cross', 'Hook', 'Uppercut', 'Guard Position', 'Slip & Roll', 'Pivot Footwork', 'Combination Drills',
      ];

  @override
  bool hasTechniqueChecks(String skill) => !const {'Slip & Roll', 'Pivot Footwork', 'Combination Drills'}.contains(skill);

  @override
  FrameResult analyzeFrame(Pose p, String skill, String level, String hand) {
    final feedback = <String>[];
    final angles = <String, double>{};
    final deviations = <int, String>{};
    var technique = 100.0;
    final g = defaultGate;
    final ls = landmarkAt(p, L.leftShoulder), rs = landmarkAt(p, L.rightShoulder);
    final le = landmarkAt(p, L.leftElbow), re = landmarkAt(p, L.rightElbow);
    final lw = landmarkAt(p, L.leftWrist), rw = landmarkAt(p, L.rightWrist);
    final lh = landmarkAt(p, L.leftHip), rh = landmarkAt(p, L.rightHip);
    final (lead, power) = boxingStanceSides(hand);

    if (skill.contains('Guard') || skill == 'Guard Position') {
      if (g.isConfident(ls) && g.isConfident(rs) && g.isConfident(lw) && g.isConfident(rw)) {
        final avgShoulderY = (ls.y + rs.y) / 2;
        if (lw.y < avgShoulderY && rw.y < avgShoulderY) {
          feedback.add('✅ Good guard position - hands up.');
        } else {
          feedback.add('❌ Guard dropped - keep hands up at chin level.');
          technique -= scalePenalty(20.0, level);
        }
      }
      final la = angleSafe(ls, le, lw), ra = angleSafe(rs, re, rw);
      if (la != null) angles['left_elbow'] = la;
      if (ra != null) angles['right_elbow'] = ra;
      if (la != null && ra != null) {
        final (dl, _) = checkRange(la, 60, 110, level, penalty: 10);
        final (dr, _) = checkRange(ra, 60, 110, level, penalty: 10);
        if (dl == 0.0 && dr == 0.0) {
          feedback.add('✅ Elbows properly tucked.');
        } else {
          feedback.add('⚠️ Tuck elbows closer to body.');
          technique -= scalePenalty(10.0, level);
        }
      }
    }

    if (skill == 'Jab' || skill == 'Cross') {
      final punchSide = skill == 'Jab' ? lead : power;
      final guardSide = skill == 'Jab' ? power : lead;
      final punch = Side(p, punchSide), guard = Side(p, guardSide);
      final punchAngle = angleSafe(punch.shoulder, punch.elbow, punch.wrist);
      if (punchAngle != null) {
        angles['punch_extension'] = punchAngle;
        final full = effectiveMin(160, level), partial = effectiveMin(140, level);
        if (punchAngle > full) {
          feedback.add('✅ Full punch extension.');
        } else if (punchAngle > partial) {
          feedback.add('⚠️ Punch not fully extended.');
          technique -= scalePenalty(10.0, level);
        } else {
          feedback.add('❌ Punch too short - extend fully.');
          technique -= scalePenalty(20.0, level);
        }
        final sev = classifyDeviation(punchAngle, full, 180);
        if (sev != null) deviations[punchSide == 'left' ? L.leftElbow : L.rightElbow] = sev;
      }
      if (g.isConfident(guard.wrist) && g.isConfident(punch.shoulder)) {
        if (guard.wrist.y < punch.shoulder.y) {
          feedback.add('✅ Guard hand maintained.');
        } else {
          feedback.add('❌ Guard hand dropped - protect your face.');
          technique -= scalePenalty(15.0, level);
        }
      }
      if (skill == 'Cross' && g.isConfident(lh) && g.isConfident(rh)) {
        final rotation = inBodyUnits((lh.x - rh.x).abs(), bodyUnit(p));
        final (d, msg) = checkMin(rotation, hipRotationMin, level,
            penalty: 10, pass: '✅ Good hip rotation.', fail: '⚠️ Rotate hips more for power.');
        technique += d;
        if (msg != null) feedback.add(msg);
      }
    }

    if (skill.contains('Hook')) {
      final la = angleSafe(ls, le, lw), ra = angleSafe(rs, re, rw);
      double? hookAngle;
      String? hookSide;
      if (la != null && ra != null && g.isConfident(lw) && g.isConfident(rw)) {
        if ((la - 90).abs() <= (ra - 90).abs()) {
          (hookAngle, hookSide) = (la, 'left');
        } else {
          (hookAngle, hookSide) = (ra, 'right');
        }
      }
      if (hookAngle != null) angles['hook_elbow'] = hookAngle;
      const msg90 = '❌ Maintain 90-degree elbow bend for hook.';
      final (d, msg) = checkRange(hookAngle, 80, 100, level,
          penalty: 15, pass: '✅ Perfect 90-degree elbow for hook.', lowMsg: msg90, highMsg: msg90);
      technique += d;
      if (msg != null) feedback.add(msg);
      final sev = classifyDeviation(hookAngle, 80, 100);
      if (sev != null && hookSide != null) deviations[hookSide == 'left' ? L.leftElbow : L.rightElbow] = sev;
    }

    if (skill.contains('Uppercut') && g.isConfident(lw) && g.isConfident(ls) && g.isConfident(rw) && g.isConfident(rs)) {
      if (lw.y < ls.y || rw.y < rs.y) {
        feedback.add('✅ Good upward drive.');
      } else {
        feedback.add('⚠️ Drive upward more with legs.');
        technique -= scalePenalty(10.0, level);
      }
    }

    final (balance, balanceMsg) = analyzeBalance(p);
    feedback.add(balanceMsg);
    final r = combineScores(technique: technique, balance: balance, weight: 0.7, feedback: feedback, jointAngles: angles);
    r.stance = lead == 'right' ? 'southpaw' : 'orthodox';
    r.deviations = deviations;
    return r;
  }
}
