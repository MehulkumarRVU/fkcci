import '../engine/analyzers/gym.dart';
import '../engine/geometry.dart';
import '../engine/landmark.dart';
import '../engine/scoring.dart';

/// Live rep/combo count, the same rules as the session counters (engine/session.dart),
/// applied frame by frame so the number updates during training.
class LiveCounter {
  final String sport, skill;
  int count = 0;
  bool _inDown = false;
  int _run = 0;

  LiveCounter(this.sport, this.skill);

  bool get hasCounter => sport == 'gym' || (sport == 'boxing' && (skill == 'Jab' || skill == 'Cross'));

  String get label => sport == 'boxing' ? 'Combos' : 'Reps';

  void update(Pose pose, FrameResult result) {
    if (sport == 'boxing') {
      final v = result.jointAngles['punch_extension'];
      if (v == null) {
        _run = 0;
      } else if (v > 140) {
        _run++;
      } else {
        if (_run >= 2) count++;
        _run = 0;
      }
    } else if (sport == 'gym') {
      final push = isPushUpSkill(skill);
      final (down, up) = skill.toLowerCase().contains('push') ? (100.0, 150.0) : (140.0, 160.0);
      final a = push
          ? angleSafe(landmarkAt(pose, L.leftShoulder), landmarkAt(pose, L.leftElbow), landmarkAt(pose, L.leftWrist))
          : angleSafe(landmarkAt(pose, L.leftHip), landmarkAt(pose, L.leftKnee), landmarkAt(pose, L.leftAnkle));
      if (a == null) return; // a hidden joint says nothing about the movement
      if (a < down && !_inDown) _inDown = true;
      if (a >= up && _inDown) {
        count++;
        _inDown = false;
      }
    }
  }
}
