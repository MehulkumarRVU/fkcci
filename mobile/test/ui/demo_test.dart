import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketcoach/engine/analyzers/registry.dart';
import 'package:pocketcoach/pose/pose_source.dart';
import 'package:pocketcoach/training/training_controller.dart';
import 'package:pocketcoach/pose/video_pose_source.dart';
import 'package:pocketcoach/ui/demo_screen.dart';

void main() {
  test('the demo clip has a recorded pose for every frame, in the full 33-point layout', () {
    final clip = PoseClip.fromJson(jsonDecode(File(demoPoseAsset).readAsStringSync()) as Map<String, dynamic>);
    expect(clip.frames.length, greaterThan(100));
    expect(clip.frames.every((f) => f.length == 33), isTrue);
    expect(clip.at(Duration.zero), same(clip.frames.first));
    expect(clip.at(const Duration(hours: 1)), same(clip.frames.last)); // clamps past the end
  });

  test('the demo skill exists in the boxing analyzer', () {
    expect(analyzerFor(demoSport).skills, contains(demoSkill));
  });

  test('the real analyzer coaches the demo clip: live cues and a reliable session score', () async {
    final clip = PoseClip.fromJson(jsonDecode(File(demoPoseAsset).readAsStringSync()) as Map<String, dynamic>);
    final src = _ListSource([
      for (var i = 0; i < clip.frames.length; i++) PoseFrame(clip.frames[i], clip.space, Duration(milliseconds: i * 1000 ~/ clip.fps)),
    ]);
    final ctrl = TrainingController(source: src, sport: demoSport, skill: demoSkill, level: 'beginner', hand: 'right');
    final cues = <String>{};
    ctrl.addListener(() { if (ctrl.cue != null) cues.add(ctrl.cue!); });
    await ctrl.start();
    for (final f in src.recording) { ctrl.handle(f); }
    final r = await ctrl.finish();
    // ignore: avoid_print
    print('demo cues: $cues  score: ${r.result.overallScore}  reliable: ${r.result.isReliable}  issues: ${r.issueCounts}');
    expect(r.result.isReliable, isTrue);
    expect(cues, isNotEmpty);
  });
}

class _ListSource extends PoseSource {
  final List<PoseFrame> recording;
  _ListSource(this.recording);
  @override
  Stream<PoseFrame> get frames => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}
