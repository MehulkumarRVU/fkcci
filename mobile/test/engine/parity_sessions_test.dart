import 'package:flutter_test/flutter_test.dart';
import 'package:pocketcoach/engine/analyzers/registry.dart';
import 'package:pocketcoach/engine/session.dart';

import 'fixture.dart';
import 'parity_frames_test.dart' show expectNum;

void main() {
  test('session analysis equals the Python analyzers on all fixture sessions', () {
    var checked = 0;
    for (final c in parity['sessions'] as List) {
      final e = c['expected'] as Map<String, dynamic>;
      final what = '${c['sport']} / ${c['skill']} #$checked';
      final r = analyzeSession(
        analyzerFor(c['sport'] as String),
        [for (final f in c['frames'] as List) poseFrom(f as List)],
        [for (final t in c['timestamps'] as List) (t as num).toDouble()],
        c['skill'] as String,
        c['level'] as String,
        c['hand'] as String,
      );
      expect(r.evaluationStatus, e['evaluation_status'], reason: what);
      expect(r.reliabilityReasons, e['reliability_reasons'], reason: what);
      expect(r.reactionStatus, e['reaction_status'], reason: what);
      expect(r.frameCount, e['frame_count'], reason: what);
      expectNum(r.overallScore, e['overall_score'], '$what overall');
      expectNum(r.techniqueAccuracy, e['technique_accuracy'], '$what technique');
      expectNum(r.balanceScore, e['balance_score'], '$what balance');
      expectNum(r.reactionScore, e['reaction_score'], '$what reaction');
      expectNum(r.poseConfidence, e['pose_confidence'], '$what confidence');
      final detailed = (e['detailed'] as Map?) ?? {};
      expect(r.counters, detailed.map((k, v) => MapEntry(k as String, v as int)), reason: '$what counters');
      checked++;
    }
    expect(checked, greaterThanOrEqualTo(80));
  });

  test('a session with no usable frames is reported as insufficient evidence', () {
    final r = analyzeSession(analyzerFor('boxing'), [], [], 'Jab', 'beginner', 'right');
    expect(r.evaluationStatus, 'insufficient_evidence');
    expect(r.overallScore, isNull);
    expect(r.reliabilityReasons, ['no_reliably_visible_frames']);
  });
}
