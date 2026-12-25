import '../engine/confidence.dart';
import '../engine/landmark.dart';

/// Frame-by-frame EMA (alpha 0.4) over confidently visible landmarks, the same rule as the
/// session smoother (engine/smoothing.dart) applied live, so cues don't jump with detector noise.
class LiveSmoother {
  final double alpha;
  Pose? _prev;
  LiveSmoother({this.alpha = 0.4});

  void reset() => _prev = null;

  Pose add(Pose pose) {
    final prev = _prev;
    if (prev == null || prev.length != pose.length) return _prev = List.of(pose);
    final out = <Landmark>[
      for (var i = 0; i < pose.length; i++)
        if (pose[i].visibility < defaultGate.threshold || !pose[i].x.isFinite || !pose[i].y.isFinite)
          pose[i]
        else
          Landmark(
            alpha * pose[i].x + (1 - alpha) * prev[i].x,
            alpha * pose[i].y + (1 - alpha) * prev[i].y,
            alpha * pose[i].z + (1 - alpha) * prev[i].z,
            pose[i].visibility,
          ),
    ];
    return _prev = out;
  }
}
