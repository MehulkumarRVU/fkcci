import 'dart:async';

import 'pose_source.dart';

/// Plays back recorded pose frames, for tests and for the simulator (no camera there).
class ReplayPoseSource extends PoseSource {
  final List<PoseFrame> recording;
  final Duration interval;
  final bool loop;
  final _controller = StreamController<PoseFrame>.broadcast();
  final _done = Completer<void>();
  bool _running = false;

  ReplayPoseSource(this.recording, {this.interval = Duration.zero, this.loop = false});

  @override
  Stream<PoseFrame> get frames => _controller.stream;

  /// Completes when the recording has been played once (or the source is stopped).
  Future<void> get done => _done.future;

  @override
  Future<void> start() async {
    if (_running) return;
    _running = true;
    unawaited(_play());
  }

  Future<void> _play() async {
    var offset = Duration.zero;
    do {
      for (final f in recording) {
        if (!_running) break;
        await Future<void>.delayed(interval);
        if (!_running) break;
        _controller.add(PoseFrame(f.pose, f.space, f.timestamp + offset));
      }
      if (recording.isNotEmpty) offset += recording.last.timestamp + interval;
      if (!_done.isCompleted) _done.complete();
    } while (loop && _running && recording.isNotEmpty);
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> stop() async {
    _running = false;
    if (!_done.isCompleted) _done.complete();
  }
}
