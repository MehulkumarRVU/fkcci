import 'package:shared_preferences/shared_preferences.dart';

import 'history_store.dart';
import 'key_store.dart';
import 'profile.dart';

/// Profile and app settings in SharedPreferences (nothing sensitive here; the AI key lives in KeyStore).
class SettingsStore {
  final SharedPreferences prefs;
  SettingsStore(this.prefs);

  Profile get profile => Profile(
        sport: prefs.getString('sport') ?? 'boxing',
        level: prefs.getString('level') ?? 'beginner',
        hand: prefs.getString('hand') ?? 'right',
        onboarded: prefs.getBool('onboarded') ?? false,
      );

  Future<void> saveProfile(Profile p) async {
    await prefs.setString('sport', p.sport);
    await prefs.setString('level', p.level);
    await prefs.setString('hand', p.hand);
    await prefs.setBool('onboarded', p.onboarded);
  }

  bool get voice => prefs.getBool('voice') ?? false;
  Future<void> setVoice(bool on) => prefs.setBool('voice', on);

  /// 'front' or 'back'.
  String get camera => prefs.getString('camera') ?? 'back';
  Future<void> setCamera(String c) => prefs.setString('camera', c);

  /// Whether the user has seen the "your numbers go to the provider" notice.
  bool get aiConsentShown => prefs.getBool('ai_consent_shown') ?? false;
  Future<void> setAiConsentShown() => prefs.setBool('ai_consent_shown', true);

  Future<void> clear() => prefs.clear();
}

/// "Delete all my data": history files, profile/settings and the AI key.
Future<void> deleteAllData({required HistoryStore history, required SettingsStore settings, required KeyStore keys}) async {
  await history.deleteAll();
  await settings.clear();
  await keys.clear();
}
