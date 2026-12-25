import 'package:flutter/foundation.dart';

import '../coach/coach_client.dart';
import '../data/history_store.dart';
import '../data/key_store.dart';
import '../data/profile.dart';
import '../data/settings_store.dart';
import '../pose/pose_source.dart';

typedef PoseSourceFactory = PoseSource Function({required bool front});
typedef Speak = Future<void> Function(String text);

/// Everything the screens need, injected so tests can swap the camera, storage and network.
class AppServices {
  final SettingsStore settings;
  final HistoryStore history;
  final KeyStore keys;
  final CoachClient coach;
  final PoseSourceFactory poseSource;
  final Speak speak;
  late final ValueNotifier<Profile> profile = ValueNotifier(settings.profile);

  AppServices({
    required this.settings,
    required this.history,
    required this.keys,
    required this.coach,
    required this.poseSource,
    required this.speak,
  });

  /// Percent of the on-phone model downloaded, null when no download is running. Kept here,
  /// not in Settings: that screen is rebuilt on every visit while the download goes on.
  final ValueNotifier<int?> modelDownload = ValueNotifier(null);
  Future<void>? _download;

  /// Downloads the on-phone model; a call during a running download joins it.
  Future<void> downloadModel() => _download ??= _runDownload().whenComplete(() => _download = null);

  Future<void> _runDownload() async {
    modelDownload.value = 0;
    try {
      await for (final p in coach.local!.install()) {
        modelDownload.value = p;
      }
    } finally {
      modelDownload.value = null;
    }
  }

  Future<void> updateProfile(Profile p) async {
    await settings.saveProfile(p);
    profile.value = p;
  }

  Future<void> deleteEverything() async {
    await deleteAllData(history: history, settings: settings, keys: keys);
    profile.value = settings.profile;
  }
}

/// Speaks a cue (emoji stripped) only when voice is on and the shown cue changed.
class CueSpeaker {
  final Speak speak;
  bool enabled;
  String? _last;
  CueSpeaker(this.speak, {required this.enabled});

  static String plain(String cue) => cue.replaceAll(RegExp(r'[^\x20-\x7E\u2013\u2014]'), '').trim();

  void onCue(String? cue) {
    if (cue == null || cue == _last) return;
    _last = cue;
    if (enabled) speak(plain(cue));
  }
}
