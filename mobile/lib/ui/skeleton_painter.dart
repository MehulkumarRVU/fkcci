import 'package:material_ui/material_ui.dart';

import '../engine/landmark.dart';
import 'theme.dart';

const _edges = [
  (11, 12), (11, 13), (13, 15), (12, 14), (14, 16), (11, 23), (12, 24), (23, 24),
  (23, 25), (25, 27), (24, 26), (26, 28), (27, 31), (28, 32), (27, 29), (28, 30),
];

/// Draws the pose over the camera preview. Pose is in frame units; [space] is its extent.
class SkeletonPainter extends CustomPainter {
  final Pose? pose;
  final Size space;
  final Color color;
  SkeletonPainter(this.pose, this.space, {this.color = PC.signal});

  @override
  void paint(Canvas canvas, Size size) {
    final p = pose;
    if (p == null || p.length < 33 || space.width <= 0 || space.height <= 0) return;
    Offset at(Landmark l) => Offset(l.x / space.width * size.width, l.y / space.height * size.height);
    final bone = Paint()
      ..color = PC.line.withValues(alpha: 0.9)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (final (a, b) in _edges) {
      if (p[a].visibility >= 0.5 && p[b].visibility >= 0.5) canvas.drawLine(at(p[a]), at(p[b]), bone);
    }
    final joint = Paint()..color = color;
    for (var i = 11; i < 33; i++) {
      if (p[i].visibility >= 0.5) canvas.drawCircle(at(p[i]), 5, joint);
    }
  }

  @override
  bool shouldRepaint(SkeletonPainter old) => old.pose != pose || old.space != space;
}
