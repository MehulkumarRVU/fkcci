import 'dart:async';

import 'dart:ui' show Size;
import 'package:video_player/video_player.dart';

import '../engine/landmark.dart';
import 'pose_source.dart';

/// Pose frames recorded from a clip (see ml_lab/scripts/export_demo_pose.py), in frame units.
class PoseClip {
  final Size space;
  final int fps;
  final List<Pose> frames;
  const PoseClip(this.space, this.fps, this.frames);

  factory PoseClip.fromJson(Map<String, dynamic> c) => PoseClip(
        Size((c['space'][0] as num).toDouble(), (c['space'][1] as num).toDouble()),
        c['fps'] as int,
        [
          for (final f in c['frames'] as List)
            [for (final p in f as List) Landmark((p[0] as num).toDouble(), (p[1] as num).toDouble(), 0, (p[3] as num).toDouble())],
        ],
      );

  /// The frame shown at [t] into the clip.
  Pose? at(Duration t) {
    if (frames.isEmpty) return null;
    final i = (t.inMilliseconds * fps / 1000).floor();
    return frames[i.clamp(0, frames.length - 1)];
  }
}

/// Feeds the analyzer the recorded pose of whatever the video is showing, so the live
/// coaching on screen is the app's real output for that clip, in step with the picture.
class VideoPoseSource extends PoseSource {
  final VideoPlayerController video;
  final PoseClip clip;
  final _out = StreamController<PoseFrame>.broadcast();
  Duration _last = Duration.zero, _offset = Duration.zero;
  int _lastIndex = -1;
  Timer? _timer;
  bool _reading = false;

  VideoPoseSource(this.video, this.clip);

  @override
  Stream<PoseFrame> get frames => _out.stream;

  @override
  Future<void> start() async {
    // The plugin only refreshes video.value.position every 100 ms, so ask the player for the
    // exact position at about 30 Hz: the skeleton then follows the picture frame by frame.
    _timer ??= Timer.periodic(const Duration(milliseconds: 33), (_) => _tick());
    if (!video.value.isPlaying) await video.play();
  }

  Future<void> _tick() async {
    if (_reading || _out.isClosed) return;
    _reading = true;
    try {
      final pos = await video.position ?? video.value.position;
      if (pos < _last) _offset += _last; // looped: keep time moving forward for the analyzer
      _last = pos;
      final i = (pos.inMilliseconds * clip.fps / 1000).floor();
      if (i == _lastIndex || _out.isClosed) return;
      _lastIndex = i;
      _out.add(PoseFrame(clip.at(pos), clip.space, _offset + pos));
    } finally {
      _reading = false;
    }
  }

  @override
  void pause() => video.pause();

  @override
  void resume() => video.play();

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    await video.pause();
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _out.close();
  }
}
