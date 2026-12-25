import 'package:material_ui/material_ui.dart';

import '../data/session_record.dart';
import '../engine/analyzers/registry.dart';
import '../pose/mlkit_pose_source.dart';
import '../pose/pose_source.dart';
import '../pose/video_pose_source.dart';

import 'package:video_player/video_player.dart';
import 'package:app_settings/app_settings.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../training/training_controller.dart';
import 'services.dart';
import 'skeleton_painter.dart';
import 'summary_screen.dart';
import 'theme.dart';
import 'widgets.dart' show scoreColor;

class TrainingScreen extends StatefulWidget {
  final AppServices services;
  final String sport, skill, level, hand;

  /// Demo mode: a recorded video and its pose take the camera's place; nothing is saved.
  final VideoPlayerController? demoVideo;
  final PoseClip? demoPose;
  const TrainingScreen({
    super.key,
    required this.services,
    required this.sport,
    required this.skill,
    required this.level,
    required this.hand,
    this.demoVideo,
    this.demoPose,
  });

  bool get isDemo => demoVideo != null && demoPose != null;

  @override
  State<TrainingScreen> createState() => _TrainingScreenState();
}

class _TrainingScreenState extends State<TrainingScreen> {
  late final PoseSource source;
  late final TrainingController ctrl;
  late final CueSpeaker speaker;
  String? error;
  bool finishing = false;

  /// The finished session, kept until it is saved so a failed save can be tried again.
  SessionRecord? _record;

  final _shown = ValueNotifier<Object?>(null);

  // The fitted cue size is measured once per (cue, width, text scale), not on every pose frame.
  (String, double, double, bool)? _cueFitKey;
  double _cueFitSize = 30;

  @override
  void initState() {
    super.initState();
    final s = widget.services;
    source = widget.isDemo
        ? VideoPoseSource(widget.demoVideo!, widget.demoPose!)
        : s.poseSource(front: s.settings.camera == 'front');
    ctrl = TrainingController(
      source: source,
      sport: widget.sport,
      skill: widget.skill,
      level: widget.level,
      hand: widget.hand,
    );
    speaker = CueSpeaker(s.speak, enabled: s.settings.voice);
    ctrl.addListener(() => speaker.onCue(ctrl.cue));
    // Pose frames arrive at camera rate, but the chips and cue only change a few times a second:
    // rebuild the screen when what it shows changes; the skeleton repaints on its own.
    ctrl.addListener(() {
      final f = ctrl.lastFrame;
      final sig = (
        ctrl.state,
        ctrl.cue,
        ctrl.liveScore?.round(),
        ctrl.count,
        ctrl.elapsed.inSeconds,
        f?.space,
        f == null,
      );
      if (sig != _shown.value) _shown.value = sig;
    });
    // Redraw once the camera is running: until pose frames arrive nothing else rebuilds the
    // screen, so the preview stayed black until something (a back gesture) forced a repaint.
    ctrl
        .start()
        .then((_) {
          if (!mounted) return; // left while the camera was starting
          // The phone sits 2–3 m away untouched: keep the screen on for the whole session.
          WakelockPlus.enable().catchError((Object _) {});
          setState(() {});
        })
        .catchError((Object e) {
          if (mounted) {
            setState(
              () => error = "PocketCoach can't use the camera. Allow camera access for PocketCoach in your phone's Settings, then try again.",
            );
          }
        });
  }

  @override
  void dispose() {
    _shown.dispose();
    WakelockPlus.disable().catchError((Object _) {});
    source.dispose(); // camera + on-device detector; finish() only stops the stream
    ctrl.dispose();
    super.dispose();
  }

  Future<void> _switchCamera() async {
    try {
      await source.switchCamera();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 2), // it covers the controls
          content: Text("The camera couldn't be switched. Try again."),
        ),
      );
    }
  }

  Future<void> _finish() async {
    if (finishing) return;
    setState(() => finishing = true);
    final SessionRecord record;
    try {
      record = _record ??= await ctrl.finish();
      if (!widget.isDemo && record.result.frameCount > 0) {
        await widget.services.history.save(record);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => finishing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        // The message covers the Finish button, so it carries the retry itself.
        SnackBar(
          duration: const Duration(minutes: 1),
          content: const Text("The session couldn't be saved. Check the free space on your phone."),
          action: SnackBarAction(label: 'Try again', onPressed: _finish),
        ),
      );
      return;
    }
    // Nothing was seen (no camera, or nobody stepped in): don't put an empty session in History.
    if (!widget.isDemo && record.result.frameCount == 0) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Nothing was recorded, so the session was not saved.'),
        ),
      );
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => SummaryScreen(
          services: widget.services,
          record: record,
          demo: widget.isDemo,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final src = source;
    final camera = src is MlKitPoseSource ? src.camera : null;
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    // Back mid-session asks first instead of silently dropping the recording (demo can just leave).
    return PopScope(
      canPop: widget.isDemo || finishing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: ListenableBuilder(
          // The camera too: switching replaces it, and the old one can't be drawn any more.
          listenable: Listenable.merge([_shown, ?camera]),
          builder: (context, _) {
            final frame = ctrl.lastFrame;
            final space =
                frame?.space ??
                (widget.isDemo
                    ? widget.demoPose!.space
                    : (landscape ? const Size(16, 9) : const Size(9, 16)));
            final view = Center(
              child: AspectRatio(
                aspectRatio: space.width / space.height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // The CameraX preview rotates itself to the device; the camera package's
                    // CameraPreview wrapper rotated it a second time, so landscape came out portrait.
                    // The picture sits in its own layer, so the skeleton repainting every pose
                    // frame doesn't repaint the camera or video with it.
                    if (widget.isDemo)
                      RepaintBoundary(
                        child: FittedBox(
                          fit: BoxFit.cover,
                          child: SizedBox(
                            width: widget.demoVideo!.value.size.width,
                            height: widget.demoVideo!.value.size.height,
                            child: VideoPlayer(widget.demoVideo!),
                          ),
                        ),
                      )
                    else if (camera?.value case final c?)
                      // Rebuilds the moment this camera finishes starting.
                      ListenableBuilder(
                        listenable: c,
                        builder: (_, _) => c.value.isInitialized
                            ? RepaintBoundary(child: c.buildPreview())
                            : const ColoredBox(color: PC.night),
                      )
                    else
                      const ColoredBox(color: PC.night),
                    CustomPaint(painter: _LiveSkeleton(ctrl)),
                  ],
                ),
              ),
            );
            if (landscape) {
              return Row(
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        view,
                        SafeArea(
                          right: false,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: SingleChildScrollView(
                                reverse: true,
                                child: _message(compact: true),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SafeArea(
                    left: false,
                    child: SizedBox(width: 236, child: _side()),
                  ),
                ],
              );
            }
            return Stack(
              fit: StackFit.expand,
              children: [
                view,
                SafeArea(child: _portrait()),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _confirmLeave() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('End this session?'),
        content: const Text('Save it to see your score, or discard it.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, 'keep'),
            child: const Text('Keep training'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, 'discard'),
            style: TextButton.styleFrom(foregroundColor: PC.bad),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, 'save'),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') {
      await _finish();
    } else if (choice == 'discard') {
      setState(() => finishing = true); // lets the pop through
      Navigator.of(context).pop();
    }
  }

  String get _clock {
    final t = ctrl.elapsed;
    return '${t.inMinutes.toString().padLeft(2, '0')}:${(t.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  Widget _skillChip() {
    final sport = sportInfo(widget.sport);
    return _glass(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.isDemo ? 'Demo · ${sport.name}' : sport.name,
            style: const TextStyle(color: PC.haze, fontSize: TS.label),
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            widget.skill,
            style: const TextStyle(
              fontSize: TS.bodyLarge,
              fontWeight: FontWeight.w600,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _scoreStat(double size) {
    final score = ctrl.liveScore;
    return _glass(
      _stat(
        'Score',
        score == null ? '–' : score.round().toString(),
        color: scoreColor(score),
        size: size,
      ),
    );
  }

  /// Portrait: info at the top, the cue and one control dock at the bottom.
  Widget _portrait() {
    final compact = MediaQuery.sizeOf(context).height < 520;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _skillChip()),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: _glass(_stat('Time', _clock, size: TS.statXS)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Readable from 2–3 m: the big numbers share one row.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Alone, the score keeps its own width on the right; with a counter they split the row.
                if (ctrl.counter.hasCounter)
                  Expanded(child: _scoreStat(compact ? TS.statS : TS.statM))
                else ...[
                  const Spacer(),
                  _scoreStat(compact ? TS.statS : TS.statM),
                ],
                if (ctrl.counter.hasCounter) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _glass(
                      _stat(
                        ctrl.counter.label,
                        '${ctrl.count}',
                        size: compact ? TS.statS : TS.statL,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // Takes whatever height is left; at huge text sizes it scrolls instead of overflowing.
          Expanded(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: SingleChildScrollView(
                reverse: true,
                child: _message(compact: compact),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _dock(Axis.horizontal),
        ],
      ),
    );
  }

  /// Landscape: everything but the cue in one column beside the camera.
  Widget _side() => Padding(
    padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The info scrolls if it must (large text in landscape); the controls stay pinned.
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _skillChip(),
                const SizedBox(height: 8),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _glass(_stat('Time', _clock, size: TS.statXXS)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: _scoreStat(TS.statS)),
                      if (ctrl.counter.hasCounter) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: _glass(
                            _stat(
                              ctrl.counter.label,
                              '${ctrl.count}',
                              size: TS.statS,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        _dock(Axis.horizontal, small: true),
      ],
    ),
  );

  /// The three controls together in one glass dock.
  Widget _dock(Axis axis, {bool small = false}) =>
      error != null ? _errorActions() : _liveDock(axis, small: small);

  /// No camera: the way out, instead of controls that can't do anything.
  Widget _errorActions() => OverflowBar(
    alignment: MainAxisAlignment.spaceBetween,
    overflowAlignment: OverflowBarAlignment.end,
    overflowSpacing: 8,
    children: [
      TextButton(
        onPressed: () {
          setState(
            () => finishing = true,
          ); // nothing to save: let the pop through
          Navigator.of(context).pop();
        },
        child: const Text('Back'),
      ),
      FilledButton.icon(
        icon: const Icon(Icons.settings_rounded),
        label: const Text('Open settings'),
        onPressed: () => AppSettings.openAppSettings(),
      ),
    ],
  );

  Widget _liveDock(Axis axis, {bool small = false}) => _glass(
    Flex(
      direction: axis,
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        if (!widget.isDemo)
          _round(
            Icons.cameraswitch_rounded,
            'Switch camera',
            _switchCamera,
            size: small ? 52 : 60,
          ),
        _round(
          ctrl.state == TrainingState.paused
              ? Icons.play_arrow_rounded
              : Icons.pause_rounded,
          ctrl.state == TrainingState.paused ? 'Resume' : 'Pause',
          () =>
              ctrl.state == TrainingState.paused ? ctrl.resume() : ctrl.pause(),
          color: PC.frost,
          foreground: PC.ink,
          size: small ? 60 : 72,
        ),
        _round(
          Icons.stop_rounded,
          'Finish',
          _finish,
          color: PC.bad,
          foreground: PC.ink,
          size: small ? 52 : 60,
        ),
      ],
    ),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    radius: 100,
  );

  Widget _message({required bool compact}) {
    if (error != null) {
      return _banner(error!, PC.bad, Icons.videocam_off_rounded);
    }
    if (ctrl.state == TrainingState.paused) {
      return _banner('Paused', PC.haze, Icons.pause_rounded);
    }
    if (ctrl.state == TrainingState.stepIntoFrame) {
      return _banner(
        'Step into frame: whole body visible, about 2–3 m away',
        PC.ice,
        Icons.accessibility_new_rounded,
      );
    }
    final cue = ctrl.cue;
    if (cue == null) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('live-cue'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 16, 20, 16),
        decoration: BoxDecoration(
          color: PC.scrimStrong,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: cueColor(cue), width: 2),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: compact ? 20 : 26,
              backgroundColor: cueColor(cue),
              child: Icon(cueIcon(cue), color: PC.ink, size: compact ? 24 : 30),
            ),
            const SizedBox(width: 14),
            Expanded(
              // As large as fits in four lines: the whole cue stays readable at any system text size.
              child: LayoutBuilder(
                builder: (context, c) {
                  final text = cueText(cue);
                  final scaler = MediaQuery.textScalerOf(context);
                  final key = (text, c.maxWidth, scaler.scale(1), compact);
                  if (key == _cueFitKey) {
                    return Text(
                      text,
                      style: TextStyle(
                        fontSize: _cueFitSize,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    );
                  }
                  // Largest size at which the whole cue fits in four lines: shrink, never cut it off.
                  var size = compact ? TS.cueCompact : TS.cue;
                  while (size > TS.cueMin) {
                    final tp = TextPainter(
                      text: TextSpan(
                        text: text,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: size,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                      textDirection: TextDirection.ltr,
                      textScaler: scaler,
                      maxLines: 4,
                    )..layout(maxWidth: c.maxWidth);
                    final fits = !tp.didExceedMaxLines;
                    tp.dispose();
                    if (fits) break;
                    size -= 2;
                  }
                  _cueFitKey = key;
                  _cueFitSize = size;
                  return Text(
                    text,
                    style: TextStyle(
                      fontSize: size,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(
    String label,
    String value, {
    Color color = PC.frost,
    double size = TS.statXS,
  }) => MergeSemantics(
    // TalkBack reads "Score 75" as one stop, not "Score" then "75".
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: PC.haze, fontSize: TS.label),
        ),
        const SizedBox(height: 2),
        // Scales down inside its chip at large text sizes instead of overflowing.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(value, style: numerals(size, color: color)),
        ),
      ],
    ),
  );

  /// Panel over the live camera: a solid ink tint, no blur. Re-blurring the camera texture on
  /// every pose frame cost frames and heat while ML Kit runs on the same phone.
  Widget _glass(
    Widget child, {
    EdgeInsets padding = const EdgeInsets.symmetric(
      horizontal: 14,
      vertical: 10,
    ),
    double radius = 20,
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: PC.scrim,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: PC.glassStroke),
    ),
    child: child,
  );

  /// [size] grows with the system text scale up to [max] times, no further (text this big is
  /// already readable from across the room).
  double _capped(double size, double max) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return scale <= max ? size : size * max / scale;
  }

  Widget _banner(String text, Color color, IconData icon) => _glass(
    Row(
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: color,
              // Large already; don't let the system scale push it past ~1.3x.
              fontSize: _capped(TS.banner, 1.3),
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _round(
    IconData icon,
    String tip,
    VoidCallback onTap, {
    Color color = PC.raised,
    Color foreground = PC.frost,
    double size = 64,
  }) => IconButton.filled(
    tooltip: tip,
    iconSize: size * 0.45,
    style: IconButton.styleFrom(
      backgroundColor: color,
      foregroundColor: foreground,
      fixedSize: Size(size, size),
    ),
    onPressed: finishing ? null : onTap,
    icon: Icon(icon),
  );
}

/// Repaints the skeleton for every pose frame without rebuilding the screen around it.
class _LiveSkeleton extends CustomPainter {
  final TrainingController ctrl;
  _LiveSkeleton(this.ctrl) : super(repaint: ctrl);

  @override
  void paint(Canvas canvas, Size size) {
    final f = ctrl.lastFrame;
    if (f == null) return;
    SkeletonPainter(f.pose, f.space).paint(canvas, size);
  }

  @override
  bool shouldRepaint(_LiveSkeleton old) => old.ctrl != ctrl;
}
