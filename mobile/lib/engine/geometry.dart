// Port of the PoseUtils helpers in backend/app/pose_engine/shared/utils.py.
import 'dart:math' as math;

import 'body_units.dart';
import 'confidence.dart';
import 'landmark.dart';
import 'thresholds.dart';

/// Angle at b in degrees (0 when an arm has zero length), from x/y only.
double angle(Landmark a, Landmark b, Landmark c) {
  final bax = a.x - b.x, bay = a.y - b.y, bcx = c.x - b.x, bcy = c.y - b.y;
  final mBa = math.sqrt(bax * bax + bay * bay), mBc = math.sqrt(bcx * bcx + bcy * bcy);
  if (mBa == 0 || mBc == 0) return 0.0;
  final cos = ((bax * bcx + bay * bcy) / (mBa * mBc)).clamp(-1.0, 1.0);
  final deg = math.acos(cos) * 180 / math.pi;
  return deg.isFinite ? deg : 0.0;
}

double? angleSafe(Landmark a, Landmark b, Landmark c) {
  if (!(defaultGate.isConfident(a) && defaultGate.isConfident(b) && defaultGate.isConfident(c))) return null;
  // Two joints at the same point have no angle (angle() says 0).
  if ((a.x == b.x && a.y == b.y) || (c.x == b.x && c.y == b.y)) return null;
  return angle(a, b, c);
}

double distance(Landmark a, Landmark b) {
  final dx = a.x - b.x, dy = a.y - b.y;
  return math.sqrt(dx * dx + dy * dy);
}

const String moveIntoFrameBalance = "⚠️ Move fully into frame - can't assess stance confidently.";

/// Stance width (ratio of ankle to hip width) and ankle level (body units).
(double, String) analyzeBalance(Pose pose) {
  final la = landmarkAt(pose, L.leftAnkle), ra = landmarkAt(pose, L.rightAnkle);
  final lh = landmarkAt(pose, L.leftHip), rh = landmarkAt(pose, L.rightHip);
  if (![la, ra, lh, rh].every(defaultGate.isConfident)) return (50.0, moveIntoFrameBalance);

  final ankleWidth = (la.x - ra.x).abs(), hipWidth = (lh.x - rh.x).abs();
  var score = 100.0;
  var feedback = 'Good balance and stance width.';
  if (hipWidth > 0 && ankleWidth < hipWidth * balanceNarrowRatio) {
    score = 70.0;
    feedback = '⚠️ Stance too narrow - widen your feet.';
  } else if (hipWidth > 0 && ankleWidth > hipWidth * balanceWideRatio) {
    score = 75.0;
    feedback = '⚠️ Stance too wide - bring feet closer together.';
  }
  final level = inBodyUnits((la.y - ra.y).abs(), bodyUnit(pose));
  if (level != null && level > balanceLevelDiff) {
    score = math.max(0.0, score - 10.0);
    feedback += ' Uneven weight distribution.';
  }
  return (score, feedback);
}
