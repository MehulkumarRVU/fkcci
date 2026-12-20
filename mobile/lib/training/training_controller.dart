import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../data/session_record.dart';
import '../engine/analyzers/base.dart';
import '../engine/analyzers/registry.dart';
import '../engine/landmark.dart';
import '../engine/scoring.dart';
import '../engine/session.dart';
import '../live/cue_selector.dart';
import '../live/live_smoother.dart';
import '../pose/pose_source.dart';
import 'live_counter.dart';

enum TrainingState { stepIntoFrame, tracking, paused }

/// Runs one training session: live feedback from smoothed poses, a raw pose sample every
/// [sampleEvery] (like the website) for the end-of-session score, and the summary data.
class TrainingController extends ChangeNotifier {
  final PoseSource source;
  final String sport, skill, level, hand;
  final Duration sampleEvery;
  final Analyzer analyzer;
  final LiveCounter counter;

  final _smoother = LiveSmoother();
  final _cues = CueSelector();
  final _samples = <Pose>[];
  final _sampleTimes = <double>[];
  final issueCounts = <String, int>{};
  final angleRanges = <String, (double, double)>{};
  final DateTime startedAt = DateTime.now();

  StreamSubscription<PoseFrame>? _sub;
  TrainingState state = TrainingState.stepIntoFrame;
  String? cue;
  double? liveScore;
  PoseFrame? lastFrame;
  int framesSeen = 0;
  Duration elapsed = Duration.zero;
  Duration? _lastTs, _lastSampleTs;
  bool _paused = false;

  TrainingController({
    required this.source,
    required this.sport,
    required this.skill,
    required this.level,
    required this.hand,
    this.sampleEvery = const Duration(milliseconds: 500),
  })  : analyzer = analyzerFor(sport),
        counter = LiveCounter(sport, skill);

  int get count => counter.count;

  Future<void> start() async {
    _sub ??= source.frames.listen(handle);
    await source.start();
  }

  void pause() {
    _paused = true;
    state = TrainingState.paused;
    notifyListeners();
  }

  void resume() {
    _paused = false;
    _lastTs = null; // paused time doesn't count
    state = TrainingState.stepIntoFrame;
    notifyListeners();
  }

  void handle(PoseFrame frame) {
    lastFrame = frame;
    if (_paused) return;
    framesSeen++;
    final ts = frame.timestamp;
    if (_lastTs != null && ts > _lastTs!) elapsed += ts - _lastTs!;
    _lastTs = ts;

    final pose = frame.pose;
    if (pose == null) {
      _smoother.reset();
      state = TrainingState.stepIntoFrame;
      liveScore = null;
      notifyListeners();
      return;
    }
    if (_lastSampleTs == null || ts - _lastSampleTs! >= sampleEvery) {
      _lastSampleTs = ts;
      _samples.add(pose);
      _sampleTimes.add(ts.inMicroseconds / 1e6);
    }

    final smooth = _smoother.add(pose);
    final r = analyzer.analyzeFrameFull(smooth, skill, level, hand);
    if (!r.isReliable) {
      state = TrainingState.stepIntoFrame;
      liveScore = null;
      notifyListeners();
      return;
    }
    state = TrainingState.tracking;
    liveScore = r.score;
    cue = _cues.update(r.feedback, ts);
    counter.update(smooth, r);
    _record(r);
    notifyListeners();
  }

  void _record(FrameResult r) {
    for (final m in r.feedback) {
      if (m.startsWith('❌') || m.startsWith('⚠️')) issueCounts[m] = (issueCounts[m] ?? 0) + 1;
    }
    r.jointAngles.forEach((k, v) {
      final old = angleRanges[k];
      angleRanges[k] = old == null ? (v, v) : (math.min(old.$1, v), math.max(old.$2, v));
    });
  }

  Future<SessionRecord> finish() async {
    // Cancelling stops delivery immediately; awaiting its future can stall until the
    // stream's next event loop turn, so don't hold the summary on it.
    unawaited(_sub?.cancel());
    _sub = null;
    await source.stop();
    final result = analyzeSession(analyzer, _samples, _sampleTimes, skill, level, hand);
    return SessionRecord(
      id: startedAt.microsecondsSinceEpoch.toString(),
      sport: sport,
      skill: skill,
      level: level,
      hand: hand,
      startedAt: startedAt,
      duration: elapsed,
      result: result,
      issueCounts: Map.of(issueCounts),
      angleRanges: Map.of(angleRanges),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
