import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketcoach/engine/geometry.dart';
import 'package:pocketcoach/engine/landmark.dart';
import 'package:pocketcoach/live/cue_selector.dart';
import 'package:pocketcoach/live/frame_units.dart';
import 'package:pocketcoach/live/live_smoother.dart';

/// 33 points with a 90 degree left elbow (shoulder above elbow, wrist out to the side)
/// and a 135 degree right elbow, drawn in pixel space of the given size.
List<RawPoint> body(Size space) {
  final s = math.min(space.width, space.height) * 0.3;
  final cx = space.width / 2, cy = space.height / 2;
  final pts = List.generate(33, (_) => RawPoint(cx, cy, 0, 0.9));
  RawPoint at(double x, double y) => RawPoint(cx + x * s, cy + y * s, 0, 0.95);
  pts[L.leftShoulder] = at(0.3, -0.5); // athlete's left appears on image right
  pts[L.leftElbow] = at(0.3, -0.1);
  pts[L.leftWrist] = at(0.7, -0.1);
  pts[L.rightShoulder] = at(-0.3, -0.5);
  pts[L.rightElbow] = at(-0.3, -0.1);
  final a = 135 * math.pi / 180;
  pts[L.rightWrist] = at(-0.3 - 0.4 * math.sin(a), -0.1 - 0.4 * math.cos(a));
  return pts;
}

void main() {
  test('converter_handles_all_rotations', () {
    const image = Size(1280, 720);
    for (final rotation in [0, 90, 180, 270]) {
      for (final ios in [true, false]) {
        final space = uprightSpace(image, rotation, iosStyle: ios);
        if (!ios && (rotation == 90 || rotation == 270)) {
          expect(space, const Size(720, 1280));
        } else {
          expect(space, image);
        }
        final p = toFrameUnits(body(space), space, mirror: false);
        expect(angle(p[L.leftShoulder], p[L.leftElbow], p[L.leftWrist]), closeTo(90, 1e-6));
        expect(angle(p[L.rightShoulder], p[L.rightElbow], p[L.rightWrist]), closeTo(135, 1e-6));
      }
    }
    for (final space in const [Size(1280, 720), Size(640, 480), Size(480, 640), Size(720, 1280), Size(720, 720), Size(2560, 1080)]) {
      final p = toFrameUnits(body(space), space, mirror: false);
      expect(angle(p[L.rightShoulder], p[L.rightElbow], p[L.rightWrist]), closeTo(135, 1e-6), reason: '$space');
      final longest = math.max(space.width, space.height);
      expect(p.every((l) => l.x <= space.width / longest + 1e-9 && l.y <= space.height / longest + 1e-9), isTrue);
    }
  });

  test('front_camera_keeps_athlete_sides', () {
    const space = Size(720, 1280);
    final plain = toFrameUnits(body(space), space, mirror: false);
    final mirrored = toFrameUnits(body(space), space, mirror: true);
    // Labels stay anatomical: index 11 is still the athlete's left shoulder, only x flips.
    expect(mirrored[L.leftShoulder].x, closeTo(720 / 1280 - plain[L.leftShoulder].x, 1e-9));
    expect(mirrored[L.leftShoulder].y, plain[L.leftShoulder].y);
    expect(plain[L.leftShoulder].x > plain[L.rightShoulder].x, isTrue);
    expect(mirrored[L.leftShoulder].x < mirrored[L.rightShoulder].x, isTrue);
    expect(angle(mirrored[L.rightShoulder], mirrored[L.rightElbow], mirrored[L.rightWrist]), closeTo(135, 1e-6));
  });

  test('live smoother averages visible points and passes hidden ones through', () {
    final sm = LiveSmoother();
    sm.add([const Landmark(0, 0, 0, 1), const Landmark(0, 0, 0, 1)]);
    final out = sm.add([const Landmark(1, 1, 1, 1), const Landmark(5, 5, 5, 0.2)]);
    expect(out[0].x, closeTo(0.4, 1e-12)); // alpha 0.4
    expect(out[1].x, 5); // hidden point not blended
    sm.reset();
    expect(sm.add([const Landmark(2, 2, 2, 1)])[0].x, 2);
  });

  group('cue_hold', () {
    const bad = '❌ Guard dropped - keep hands up at chin level.';
    const warn = '⚠️ Tuck elbows closer to body.';
    const good = '✅ Good guard position - hands up.';
    Duration ms(int v) => Duration(milliseconds: v);

    test('first cue shows at once and prefers problems over praise', () {
      final c = CueSelector();
      expect(c.update([good, warn], ms(0)), warn);
    });

    test('a new cue shows only after staying on top for 400 ms', () {
      final c = CueSelector();
      c.update([good], ms(0));
      expect(c.update([bad], ms(100)), good);
      expect(c.update([bad], ms(450)), good);
      expect(c.update([bad], ms(500)), bad);
    });

    test('a flicker shorter than 400 ms never shows', () {
      final c = CueSelector();
      c.update([good], ms(0));
      expect(c.update([bad], ms(100)), good);
      expect(c.update([good], ms(300)), good);
      expect(c.update([bad], ms(450)), good); // pending restarted
      expect(c.update([bad], ms(800)), good);
      expect(c.update([bad], ms(850)), bad);
    });
  });
}
