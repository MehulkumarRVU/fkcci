/// A body landmark in frame units: x and y share one unit (the camera image's
/// longer side), y grows downward. Index layout is MediaPipe/ML Kit BlazePose (33 points).
class Landmark {
  final double x, y, z, visibility;
  const Landmark(this.x, this.y, this.z, this.visibility);

  static const missing = Landmark(0, 0, 0, 0);

  Landmark copyWith({double? x, double? y, double? z, double? visibility}) =>
      Landmark(x ?? this.x, y ?? this.y, z ?? this.z, visibility ?? this.visibility);

  List<double> toList() => [x, y, z, visibility];

  @override
  String toString() => 'Landmark($x, $y, $z, v=$visibility)';
}

typedef Pose = List<Landmark>;

/// Landmark indices used by the rules (mirrors PoseUtils.LANDMARKS).
abstract final class L {
  static const nose = 0;
  static const leftShoulder = 11, rightShoulder = 12;
  static const leftElbow = 13, rightElbow = 14;
  static const leftWrist = 15, rightWrist = 16;
  static const leftHip = 23, rightHip = 24;
  static const leftKnee = 25, rightKnee = 26;
  static const leftAnkle = 27, rightAnkle = 28;
}

Landmark landmarkAt(Pose pose, int index) => index < pose.length ? pose[index] : Landmark.missing;
