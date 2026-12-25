import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketcoach/engine/analyzers/registry.dart';
import 'package:pocketcoach/engine/landmark.dart';
import 'package:pocketcoach/engine/session.dart';
import 'package:pocketcoach/pose/pose_source.dart';
import 'package:pocketcoach/pose/replay_pose_source.dart';
import 'package:pocketcoach/training/live_counter.dart';
import 'package:pocketcoach/training/training_controller.dart';

import '../engine/fixture.dart';

Map<String, dynamic> sessionCase(String sport) =>
    (parity['sessions'] as List).cast<Map<String, dynamic>>().firstWhere((s) => s['sport'] == sport);

List<PoseFrame> framesOf(Map<String, dynamic> c) => [
      for (var t = 0; t < (c['frames'] as List).length; t++)
        PoseFrame(poseFrom((c['frames'] as List)[t] as List), const Size(1, 1),
            Duration(milliseconds: ((c['timestamps'] as List)[t] as num) * 1000 ~/ 1)),
    ];

TrainingController controllerFor(Map<String, dynamic> c, PoseSource source) => TrainingController(
      source: source,
      sport: c['sport'] as String,
      skill: c['skill'] as String,
      level: c['level'] as String,
      hand: c['hand'] as String,
    );

void main() {
  test('training_controller_handles_empty_frames', () async {
    final c = sessionCase('boxing');
    final ctrl = controllerFor(c, ReplayPoseSource(const []));
    for (var t = 0; t < 10; t++) {
      ctrl.handle(PoseFrame(null, const Size(1, 1), Duration(milliseconds: t * 100)));
      expect(ctrl.state, TrainingState.stepIntoFrame);
      expect(ctrl.liveScore, isNull);
    }
    final record = await ctrl.finish();
    expect(record.result.evaluationStatus, 'insufficient_evidence');
    expect(record.sport, 'boxing');
  });

  test('controller_produces_session_result', () async {
    final c = sessionCase('gym');
    final frames = framesOf(c);
    final ctrl = controllerFor(c, ReplayPoseSource(const []));
    for (final f in frames) {
      ctrl.handle(f);
    }
    final record = await ctrl.finish();
    final expected = analyzeSession(analyzerFor('gym'), [for (final f in frames) f.pose!],
        [for (final f in frames) f.timestamp.inMicroseconds / 1e6], c['skill'] as String, c['level'] as String, c['hand'] as String);
    expect(record.result.overallScore, closeTo(expected.overallScore!, 1e-9));
    expect(record.result.counters, expected.counters);
    expect(record.duration, frames.last.timestamp - frames.first.timestamp);
    expect(record.issueCounts.values.every((v) => v > 0), isTrue);
    expect(record.issueCounts.keys.every((k) => k.startsWith('❌') || k.startsWith('⚠️')), isTrue);
  });

  test('pause_excludes_frames', () async {
    final c = sessionCase('gym');
    final frames = framesOf(c);
    final ctrl = controllerFor(c, ReplayPoseSource(const []));
    for (final f in frames.take(10)) {
      ctrl.handle(f);
    }
    ctrl.pause();
    expect(ctrl.state, TrainingState.paused);
    for (final f in frames.skip(10).take(20)) {
      ctrl.handle(f);
    }
    ctrl.resume();
    for (final f in frames.skip(30)) {
      ctrl.handle(f);
    }
    final record = await ctrl.finish();
    final kept = [...frames.take(10), ...frames.skip(30)];
    final expected = analyzeSession(analyzerFor('gym'), [for (final f in kept) f.pose!],
        [for (final f in kept) f.timestamp.inMicroseconds / 1e6], c['skill'] as String, c['level'] as String, c['hand'] as String);
    expect(record.result.overallScore, closeTo(expected.overallScore!, 1e-9));
  });

  test('frames arriving from a pose source stream reach the controller', () async {
    final c = sessionCase('table_tennis');
    final source = ReplayPoseSource(framesOf(c).take(5).toList());
    final ctrl = controllerFor(c, source);
    await ctrl.start();
    await source.done;
    expect(ctrl.framesSeen, 5);
    expect(ctrl.cue, isNotNull);
    await ctrl.finish();
  });

  test('time without frames (paused, app in the background) is not counted', () async {
    final c = sessionCase('gym');
    final pose = framesOf(c).first.pose;
    PoseFrame at(int ms) => PoseFrame(pose, const Size(1, 1), Duration(milliseconds: ms));
    final ctrl = controllerFor(c, ReplayPoseSource(const []));
    ctrl.handle(at(0));
    ctrl.handle(at(500));
    ctrl.pause();
    ctrl.handle(at(30000));
    ctrl.resume();
    ctrl.handle(at(60000));
    ctrl.handle(at(60500));
    ctrl.handle(at(660500)); // ten minutes in another app: the camera sent nothing
    ctrl.handle(at(661000));
    expect(ctrl.elapsed, const Duration(milliseconds: 1500));
    expect(ctrl.sampleTimes, [0, 0.5, 0.5, 1.0, 1.0, 1.5]);
    await ctrl.finish();
  });

  test('a hidden joint does not count as a rep, live or in the summary', () {
    const standing = {23: (0.5, 0.5), 25: (0.5, 0.7), 27: (0.5, 0.9)};
    Pose pose(Map<int, (double, double)> joints) => [
          for (var i = 0; i < 33; i++)
            if (joints[i] case (final x, final y)) Landmark(x, y, 0, 0.9) else Landmark.missing,
        ];
    final up = pose(standing);
    final hidden = pose({23: standing[23]!});
    final down = pose({...standing, 25: (0.35, 0.68)});
    int summary(List<Pose> frames) => analyzeSession(analyzerFor('gym'), frames, [for (var i = 0; i < frames.length; i++) i * 0.5],
        'Squat Form', 'beginner', 'right').counters['estimated_reps']!;
    int live(List<Pose> frames) {
      final counter = LiveCounter('gym', 'Squat Form');
      for (final f in frames) {
        counter.update(f, analyzerFor('gym').analyzeFrameFull(f, 'Squat Form', 'beginner', 'right'));
      }
      return counter.count;
    }

    final collapsed = pose({...standing, 25: standing[23]!}); // knee placed exactly on the hip
    for (final count in [summary, live]) {
      expect(count([up, collapsed, up]), 0);
      expect(count([up, hidden, up]), 0);
      expect(count([up, down, up]), 1);
      expect(count([up, down, hidden, up]), 1);
    }
  });
}
