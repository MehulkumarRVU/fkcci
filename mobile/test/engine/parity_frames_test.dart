import 'package:flutter_test/flutter_test.dart';
import 'package:pocketcoach/engine/analyzers/registry.dart';

import 'fixture.dart';

void expectNum(double? got, dynamic want, String what) {
  final w = numOrNull(want);
  if (w == null) {
    expect(got, isNull, reason: what);
  } else {
    expect(got, isNotNull, reason: what);
    expect(got!, closeTo(w, 0.01), reason: what);
  }
}

void main() {
  test('every active sport has the Python analyzer skills', () {
    expect(activeSports.map((s) => s.key).toList(), [
      'boxing', 'table_tennis', 'gym', 'badminton', 'stretching',
      'mobility_training', 'rehabilitation', 'home_workouts', 'calisthenics',
    ]);
    final skills = <String, Set<String>>{};
    for (final c in parity['frames'] as List) {
      skills.putIfAbsent(c['sport'] as String, () => {}).add(c['skill'] as String);
    }
    for (final s in activeSports) {
      expect(analyzerFor(s.key).skills.toSet(), skills[s.key], reason: s.key);
    }
  });

  test('frame analysis equals the Python analyzers on all fixture cases', () {
    var checked = 0;
    for (final c in parity['frames'] as List) {
      final e = c['expected'] as Map<String, dynamic>;
      final what = '${c['sport']} / ${c['skill']} / ${c['level']} / ${c['hand']} #$checked';
      final r = analyzerFor(c['sport'] as String).analyzeFrameFull(
          poseFrom(c['landmarks'] as List), c['skill'] as String, c['level'] as String, c['hand'] as String);
      expect(r.evaluationStatus, e['evaluation_status'], reason: what);
      expect(r.reliabilityReasons, e['reliability_reasons'], reason: what);
      expect(r.feedback, e['feedback'], reason: what);
      expectNum(r.score, e['score'], '$what score');
      expectNum(r.techniqueAccuracy, e['technique_accuracy'], '$what technique');
      expectNum(r.balanceScore, e['balance_score'], '$what balance');
      expectNum(r.poseConfidence, e['pose_confidence'], '$what confidence');
      final angles = (e['joint_angles'] as Map?) ?? {};
      expect(r.jointAngles.keys.toSet(), angles.keys.toSet(), reason: '$what angle keys');
      for (final k in angles.keys) {
        expectNum(r.jointAngles[k], angles[k], '$what angle $k');
      }
      final dev = ((e['deviations'] as Map?) ?? {}).map((k, v) => MapEntry(int.parse(k as String), v));
      expect(r.deviations, dev, reason: '$what deviations');
      if (e.containsKey('stance')) expect(r.stance, e['stance'], reason: what);
      if (e.containsKey('dominant_side_used')) expect(r.dominantSideUsed, e['dominant_side_used'], reason: what);
      checked++;
    }
    expect(checked, greaterThanOrEqualTo(1500));
  });
}
