import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/analyzers/registry.dart';
import '../pose/mlkit_pose_source.dart';
import '../pose/pose_source.dart';
import '../training/training_controller.dart';
import 'services.dart';
import 'skeleton_painter.dart';
import 'summary_screen.dart';
import 'theme.dart';

class TrainingScreen extends StatefulWidget {
  final AppServices services;
  final String sport, skill, level, hand;
  const TrainingScreen({
    super.key,
    required this.services,
    required this.sport,
    required this.skill,
    required this.level,
    required this.hand,
  });

  @override
  State<TrainingScreen> createState() => _TrainingScreenState();
}

class _TrainingScreenState extends State<TrainingScreen> {
  late final PoseSource source;
  late final TrainingController ctrl;
  late final CueSpeaker speaker;
  String? error;
  bool finishing = false;

  @override
  void initState() {
    super.initState();
    final s = widget.services;
    source = s.poseSource(front: s.settings.camera == 'front');
    ctrl = TrainingController(source: source, sport: widget.sport, skill: widget.skill, level: widget.level, hand: widget.hand);
    speaker = CueSpeaker(s.speak, enabled: s.settings.voice);
    ctrl.addListener(() => speaker.onCue(ctrl.cue));
    ctrl.start().catchError((Object e) {
      if (mounted) setState(() => error = 'Camera unavailable: $e');
    });
  }

  @override
  void dispose() {
    source.dispose(); // camera + on-device detector; finish() only stops the stream
    ctrl.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (finishing) return;
    setState(() => finishing = true);
    final record = await ctrl.finish();
    await widget.services.history.save(record);
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => SummaryScreen(services: widget.services, record: record)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final src = source;
    final camera = src is MlKitPoseSource ? src.controller : null;
    return Scaffold(
      backgroundColor: Colors.black,
      body: ListenableBuilder(
        listenable: ctrl,
        builder: (context, _) {
          final frame = ctrl.lastFrame;
          final space = frame?.space ?? const Size(9, 16);
          return Stack(fit: StackFit.expand, children: [
            Center(
              child: AspectRatio(
                aspectRatio: space.width / space.height,
                child: Stack(fit: StackFit.expand, children: [
                  if (camera != null && camera.value.isInitialized) CameraPreview(camera) else Container(color: PC.court),
                  CustomPaint(painter: SkeletonPainter(frame?.pose, space)),
                ]),
              ),
            ),
            SafeArea(child: _overlay()),
          ]);
        },
      ),
    );
  }

  Widget _overlay() {
    final sport = sportInfo(widget.sport);
    final t = ctrl.elapsed;
    final clock = '${t.inMinutes.toString().padLeft(2, '0')}:${(t.inSeconds % 60).toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(children: [
        Row(children: [
          _pill('${sport.icon}  ${widget.skill}'),
          const Spacer(),
          _pill(clock),
          const SizedBox(width: 8),
          _pill(ctrl.liveScore == null ? 'Score –' : 'Score ${ctrl.liveScore!.round()}'),
        ]),
        if (ctrl.counter.hasCounter)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _pill('${ctrl.counter.label}  ${ctrl.count}', big: true),
            ),
          ),
        const Spacer(),
        if (error != null)
          _banner(error!, PC.bad)
        else if (ctrl.state == TrainingState.paused)
          _banner('Paused', PC.muted)
        else if (ctrl.state == TrainingState.stepIntoFrame)
          _banner('Step into frame: whole body visible, about 2–3 m away', PC.signal)
        else if (ctrl.cue != null)
          Container(
            key: const Key('live-cue'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cueColor(ctrl.cue!), width: 2),
            ),
            child: Text(ctrl.cue!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          ),
        const SizedBox(height: 14),
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _round(Icons.cameraswitch, 'Switch camera', () => source.switchCamera()),
          _round(ctrl.state == TrainingState.paused ? Icons.play_arrow : Icons.pause,
              ctrl.state == TrainingState.paused ? 'Resume' : 'Pause',
              () => ctrl.state == TrainingState.paused ? ctrl.resume() : ctrl.pause()),
          _round(Icons.stop, 'Finish', _finish, color: PC.bad),
        ]),
      ]),
    );
  }

  Widget _pill(String text, {bool big = false}) => Container(
        padding: EdgeInsets.symmetric(horizontal: big ? 16 : 12, vertical: big ? 10 : 6),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(fontSize: big ? 22 : 14, fontWeight: FontWeight.w700)),
      );

  Widget _banner(String text, Color color) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(14)),
        child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: color, fontSize: 17, fontWeight: FontWeight.w600)),
      );

  Widget _round(IconData icon, String tip, VoidCallback onTap, {Color color = PC.surface}) => IconButton.filled(
        tooltip: tip,
        iconSize: 30,
        style: IconButton.styleFrom(backgroundColor: color, fixedSize: const Size(64, 64)),
        onPressed: finishing ? null : onTap,
        icon: Icon(icon),
      );
}
