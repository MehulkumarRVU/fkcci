import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../pose/video_pose_source.dart';
import 'services.dart';
import 'theme.dart';
import 'training_screen.dart';

/// A real recorded boxing session played through the app's own coach: the video takes the
/// camera's place, its recorded pose goes through the real analyzer, and the cues, score and
/// summary on screen are what PocketCoach actually says about it. Nothing is saved.
///
/// Clip: Pexels 6296168 (assets/photos/CREDITS.md). Pose: ml_lab/scripts/export_demo_pose.py.
const demoVideoAsset = 'assets/demo/boxing_demo.mp4';
const demoPoseAsset = 'assets/demo/boxing_demo_pose.json';
const demoSport = 'boxing';
const demoSkill = 'Guard Position';

class DemoScreen extends StatefulWidget {
  final AppServices services;
  const DemoScreen({super.key, required this.services});

  @override
  State<DemoScreen> createState() => _DemoScreenState();
}

class _DemoScreenState extends State<DemoScreen> {
  final video = VideoPlayerController.asset(demoVideoAsset);
  PoseClip? pose;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await rootBundle.loadString(demoPoseAsset);
      final clip = PoseClip.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      await video.initialize();
      await video.setLooping(true);
      await video.setVolume(0);
      if (mounted) setState(() => pose = clip);
    } catch (e) {
      if (mounted) setState(() => error = 'The demo could not play on this phone.');
    }
  }

  @override
  void dispose() {
    video.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = pose;
    if (p != null) {
      final profile = widget.services.profile.value;
      return TrainingScreen(
        services: widget.services,
        sport: demoSport,
        skill: demoSkill,
        level: profile.level,
        hand: profile.hand,
        demoVideo: video,
        demoPose: p,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Demo')),
      body: Center(
        child: error == null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(32),
                child: Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: PC.haze)),
              ),
      ),
    );
  }
}

/// Poster for the Settings row that opens the demo.
const demoPoster = 'assets/demo/boxing_guard_poster.jpg';

