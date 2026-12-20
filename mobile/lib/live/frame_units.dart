import 'dart:math' as math;
import 'dart:ui' show Size;

import '../engine/landmark.dart';

/// A pose point as the detector reports it: pixels in its output space, plus likelihood (0-1).
class RawPoint {
  final double x, y, z, likelihood;
  const RawPoint(this.x, this.y, this.z, this.likelihood);
}

/// Size of the pixel space ML Kit reports points in for a camera image with the given
/// sensor rotation. Android reports in the rotated (upright) image, so width and height
/// swap at 90/270 degrees; iOS reports in the image's own size.
Size uprightSpace(Size image, int rotationDegrees, {required bool iosStyle}) {
  final sideways = rotationDegrees % 180 != 0;
  return (!iosStyle && sideways) ? Size(image.height, image.width) : image;
}

/// Pixels -> frame units: x and y both divided by the space's longer side, so angles and
/// distances are true at any camera ratio (mirrors backend shared/aspect.py). With
/// [mirror] (front camera) x flips to match the mirrored preview; landmark labels are
/// anatomical already, so left stays the athlete's left.
Pose toFrameUnits(List<RawPoint> points, Size space, {required bool mirror}) {
  final longest = math.max(space.width, space.height);
  if (longest <= 0) return const [];
  return [
    for (final p in points)
      Landmark((mirror ? space.width - p.x : p.x) / longest, p.y / longest, p.z / longest, p.likelihood),
  ];
}
