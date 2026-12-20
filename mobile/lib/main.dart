import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'coach/coach_client.dart';
import 'coach/local_model.dart';
import 'data/history_store.dart';
import 'data/key_store.dart';
import 'data/settings_store.dart';
import 'engine/landmark.dart';
import 'pose/mlkit_pose_source.dart';
import 'pose/pose_source.dart';
import 'pose/replay_pose_source.dart';
import 'ui/app.dart';
import 'ui/services.dart';

/// Debug builds only: `flutter run --dart-define=REPLAY=squat` plays a recorded pose clip
/// instead of the camera (the iOS simulator has no camera).
const _replayClip = String.fromEnvironment('REPLAY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final support = await getApplicationSupportDirectory();
  final tts = FlutterTts();
  final replay = kDebugMode && _replayClip.isNotEmpty ? await _loadReplay(_replayClip) : null;

  runApp(PocketCoachApp(
    services: AppServices(
      settings: SettingsStore(prefs),
      history: HistoryStore(Directory('${support.path}/history')),
      keys: const KeyStore(FlutterSecureStorage()),
      coach: CoachClient(http.Client(), local: EdgeAiGemma()),
      poseSource: ({required bool front}) => replay != null
          ? ReplayPoseSource(replay, interval: const Duration(milliseconds: 66), loop: true)
          : MlKitPoseSource(preferFront: front),
      speak: (text) async {
        await tts.stop();
        await tts.speak(text);
      },
    ),
  ));
}

Future<List<PoseFrame>> _loadReplay(String clip) async {
  final String raw;
  try {
    raw = await rootBundle.loadString('assets/replay/clips.json');
  } catch (_) {
    throw StateError('Replay clips missing: run ml_lab/scripts/export_replay_asset.py (see assets/replay/README.md).');
  }
  final all = jsonDecode(raw) as Map<String, dynamic>;
  final c = (all[clip] ?? all.values.first) as Map<String, dynamic>;
  final space = Size((c['space'][0] as num).toDouble(), (c['space'][1] as num).toDouble());
  final step = 1000 ~/ (c['fps'] as int);
  final frames = c['frames'] as List;
  return [
    for (var i = 0; i < frames.length; i++)
      PoseFrame(
        [for (final p in frames[i] as List) Landmark((p[0] as num).toDouble(), (p[1] as num).toDouble(), 0, (p[3] as num).toDouble())],
        space,
        Duration(milliseconds: i * step),
      ),
  ];
}
