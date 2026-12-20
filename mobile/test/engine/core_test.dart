import 'package:flutter_test/flutter_test.dart';
import 'package:pocketcoach/engine/body_units.dart';
import 'package:pocketcoach/engine/confidence.dart';
import 'package:pocketcoach/engine/geometry.dart';
import 'package:pocketcoach/engine/landmark.dart';
import 'package:pocketcoach/engine/skill_profiles.dart';

import 'fixture.dart';

void main() {
  test('body unit and torso lean match the Python engine on every fixture case', () {
    for (final c in parity['units'] as List) {
      final pose = poseFrom(c['landmarks'] as List);
      final unit = numOrNull(c['body_unit']);
      final lean = numOrNull(c['lean']);
      final gotUnit = bodyUnit(pose);
      final gotLean = torsoLeanDegrees(pose);
      if (unit == null) {
        expect(gotUnit, isNull);
      } else {
        expect(gotUnit, closeTo(unit, 1e-9));
      }
      if (lean == null) {
        expect(gotLean, isNull);
      } else {
        expect(gotLean, closeTo(lean, 1e-9));
      }
    }
  });

  test('skill-level profiles match Python values', () {
    expect(widenRange(60, 110, 'beginner'), (50.0, 120.0));
    expect(widenRange(60, 110, 'intermediate'), (60.0, 110.0));
    expect(widenRange(60, 110, 'advanced').$1, closeTo(67.5, 1e-9));
    expect(effectiveMin(140, 'beginner'), closeTo(100.0, 1e-9));
    expect(effectiveMax(140, 'advanced'), closeTo(98.0, 1e-9));
    expect(scalePenalty(10, 'beginner'), closeTo(10 / 1.4, 1e-9));
    expect(scalePenalty(10, 'unknown-level'), closeTo(10 / 1.4, 1e-9)); // defaults to beginner
  });

  test('angle helpers', () {
    const a = Landmark(0, 1, 0, 1), b = Landmark(0, 0, 0, 1), c = Landmark(1, 0, 0, 1);
    expect(angle(a, b, c), closeTo(90, 1e-9));
    expect(angle(b, b, c), 0); // zero-length arm
    expect(angleSafe(a, const Landmark(0, 0, 0, 0.2), c), isNull);
  });

  test('confidence gate rejects low visibility and non-finite coordinates', () {
    const gate = ConfidenceGate();
    expect(gate.isConfident(const Landmark(0, 0, 0, 0.5)), isTrue);
    expect(gate.isConfident(const Landmark(0, 0, 0, 0.49)), isFalse);
    expect(gate.isConfident(const Landmark(double.nan, 0, 0, 1)), isFalse);
    expect(gate.isConfident(null), isFalse);
  });
}
