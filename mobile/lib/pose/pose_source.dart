import 'dart:ui' show Size;

import '../engine/landmark.dart';

/// One detector result. [pose] is in frame units (see live/frame_units.dart) or null when
/// nobody was found; [space] is the frame-unit extent (width, height <= 1) for drawing.
class PoseFrame {
  final Pose? pose;
  final Size space;
  final Duration timestamp;
  const PoseFrame(this.pose, this.space, this.timestamp);
}

/// Where poses come from: the live camera + ML Kit, or a recorded replay (tests, simulator).
abstract class PoseSource {
  Stream<PoseFrame> get frames;
  Future<void> start();
  Future<void> stop();
  Future<void> switchCamera() async {}

  /// Releases everything (camera, detector). Called when the training screen closes.
  Future<void> dispose() => stop();
  bool get isFrontCamera => false;
}
