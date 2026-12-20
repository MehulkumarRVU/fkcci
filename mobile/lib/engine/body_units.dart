// Port of backend/app/pose_engine/shared/body_units.py.
import 'dart:math' as math;

import 'confidence.dart';
import 'landmark.dart';

const double shoulderWidthFactor = 1.4;
const List<int> _torso = [11, 12, 23, 24];

(double, double) _mid(Landmark a, Landmark b) => ((a.x + b.x) / 2, (a.y + b.y) / 2);

double _dist((double, double) a, (double, double) b) {
  final dx = a.$1 - b.$1, dy = a.$2 - b.$2;
  return math.sqrt(dx * dx + dy * dy);
}

List<Landmark>? _confidentTorso(Pose pose) {
  if (pose.length <= 24) return null;
  final pts = [for (final i in _torso) pose[i]];
  return pts.every(defaultGate.isConfident) ? pts : null;
}

/// max(torso length, 1.4 x shoulder width), or null when shoulders/hips aren't confidently visible.
double? bodyUnit(Pose pose) {
  final t = _confidentTorso(pose);
  if (t == null) return null;
  final torso = _dist(_mid(t[0], t[1]), _mid(t[2], t[3]));
  final shoulders = _dist((t[0].x, t[0].y), (t[1].x, t[1].y));
  final unit = math.max(torso, shoulderWidthFactor * shoulders);
  return unit > 1e-6 ? unit : null;
}

double? inBodyUnits(double? distance, double? unit) => (distance == null || unit == null) ? null : distance / unit;

/// Angle of the hip-to-shoulder line from vertical, in degrees (0 = upright).
double? torsoLeanDegrees(Pose pose) {
  final t = _confidentTorso(pose);
  if (t == null) return null;
  final s = _mid(t[0], t[1]), h = _mid(t[2], t[3]);
  final dx = (s.$1 - h.$1).abs(), dy = (s.$2 - h.$2).abs();
  if (dx < 1e-12 && dy < 1e-12) return null;
  return math.atan2(dx, dy) * 180 / math.pi;
}
