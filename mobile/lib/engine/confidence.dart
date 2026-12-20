// Port of backend/app/pose_engine/shared/confidence.py.
import 'landmark.dart';

const double visibilityThreshold = 0.5;
const double minFrameCoverage = 0.5;
const List<int> coreLandmarkIndices = [11, 12, 23, 24];

class FrameQuality {
  final double coverage, coreCoverage;
  final List<String> reasons;
  const FrameQuality(this.coverage, this.coreCoverage, this.reasons);
  bool get isReliable => reasons.isEmpty;
}

bool _finite(Landmark l) => l.x.isFinite && l.y.isFinite && l.z.isFinite;

class ConfidenceGate {
  final double threshold;
  const ConfidenceGate([this.threshold = visibilityThreshold]);

  bool isConfident(Landmark? l) => l != null && !(l.visibility < threshold) && _finite(l);

  double coverage(Pose pose, [List<int>? indices]) {
    if (pose.isEmpty) return 0;
    final subset = indices == null ? pose : [for (final i in indices) if (i < pose.length) pose[i]];
    if (subset.isEmpty) return 0;
    return subset.where(isConfident).length / subset.length;
  }

  FrameQuality frameQuality(Pose pose) {
    final cov = coverage(pose);
    final core = coverage(pose, coreLandmarkIndices);
    final reasons = <String>[];
    if (pose.isEmpty) {
      reasons.add('no_landmarks');
    } else if (cov < minFrameCoverage) {
      reasons.add('insufficient_landmark_visibility');
    }
    if (core < 1.0) reasons.add('torso_not_reliably_visible');
    if (pose.any((l) => !_finite(l))) reasons.add('invalid_landmark_coordinates');
    return FrameQuality(cov, core, reasons);
  }
}

const defaultGate = ConfidenceGate();
