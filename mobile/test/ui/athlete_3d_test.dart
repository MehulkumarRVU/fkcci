import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketcoach/engine/analyzers/registry.dart';
import 'package:pocketcoach/ui/athlete_3d.dart';

typedef Vec = ({double x, double y, double z});

void main() {
  final asset = jsonDecode(File('assets/demo/athlete_poses.json').readAsStringSync()) as Map<String, dynamic>;

  test('every sport on offer has its own pose of 19 joints', () {
    for (final sport in activeSports) {
      expect(asset[sport.key], hasLength(19), reason: sport.key);
    }
    for (final name in asset.keys) {
      expect(File('assets/athlete/$name.webp').existsSync(), isTrue, reason: '$name has no picture');
    }
  });

  test('half way between two poses the forearm keeps its length', () {
    Vec at(String name, int i) {
      final v = asset[name][i] as List;
      return (x: (v[0] as num).toDouble(), y: (v[1] as num).toDouble(), z: (v[2] as num).toDouble());
    }

    List<Vec> pose(String name) {
      final p = [for (var i = 0; i < 19; i++) at(name, i)];
      Vec mid(Vec a, Vec b) => (x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, z: (a.z + b.z) / 2);
      return [...p, mid(p[11], p[12]), mid(p[3], p[4]), mid(p[1], p[2])];
    }

    double forearm(List<Vec> p) =>
        math.sqrt(math.pow(p[7].x - p[5].x, 2) + math.pow(p[7].y - p[5].y, 2) + math.pow(p[7].z - p[5].z, 2));
    final a = pose('guard'), b = pose('boxing');
    expect(forearm(blendPose(a, b, .5)), closeTo((forearm(a) + forearm(b)) / 2, 1e-6));
  });

  testWidgets('once formed he is a solid picture, not points', (t) async {
    await t.pumpWidget(
      const Center(
        child: RepaintBoundary(key: Key('shot'), child: SizedBox(width: 300, height: 400, child: ParticleAthlete(sport: 'gym'))),
      ),
    );
    // Loading files and decoding pictures needs real time, the animations need test time.
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(t.binding.hasScheduledFrame, isFalse);
    final box = t.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
    final filled = await t.runAsync(() async {
      final image = await box.toImage(), data = (await image.toByteData())!;
      // The middle of the chest: a surface has no gaps.
      var n = 0;
      for (var y = 170; y < 190; y++) {
        for (var x = 145; x < 160; x++) {
          if (data.getUint8((y * image.width + x) * 4 + 3) > 240) n++;
        }
      }
      return n;
    });
    expect(filled, 20 * 15);
  });

  testWidgets('it comes to rest, also after the sport changes, and with animations off', (t) async {
    Widget athlete(String sport, {bool still = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Center(child: SizedBox(width: 300, height: 400, child: ParticleAthlete(sport: sport))),
    );
    await t.pumpWidget(athlete('gym'));
    await t.pumpAndSettle();
    await t.pumpWidget(athlete('boxing'));
    await t.pumpAndSettle();
    await t.pumpWidget(athlete('badminton', still: true));
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(t.takeException(), isNull);
  });
}
