import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketcoach/data/history_store.dart';
import 'package:pocketcoach/data/key_store.dart';
import 'package:pocketcoach/data/profile.dart';
import 'package:pocketcoach/data/session_record.dart';
import 'package:pocketcoach/data/settings_store.dart';
import 'package:pocketcoach/engine/session.dart';
import 'package:shared_preferences/shared_preferences.dart';

SessionRecord record(String id, DateTime at) => SessionRecord(
      id: id,
      sport: 'boxing',
      skill: 'Jab',
      level: 'beginner',
      hand: 'left',
      startedAt: at,
      duration: const Duration(seconds: 95),
      result: const SessionResult(
        overallScore: 81.5,
        techniqueAccuracy: 77.25,
        balanceScore: 90,
        reactionStatus: 'not_measured',
        poseConfidence: 0.93,
        frameCount: 120,
        evaluationStatus: 'reliable',
        counters: {'combination_count': 4},
      ),
      issueCounts: const {'⚠️ Punch not fully extended.': 12},
      angleRanges: const {'punch_extension': (101.5, 171.0)},
      aiTips: const ['Keep your rear hand at your chin.'],
    );

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pc_history_');
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a session record survives a save and reload unchanged', () async {
    final store = HistoryStore(dir);
    final r = record('a', DateTime(2026, 12, 20, 10));
    await store.save(r);
    final back = (await store.list()).single;
    expect(back.toJson(), r.toJson());
  });

  test('history_skips_unreadable_files', () async {
    final store = HistoryStore(dir);
    await store.save(record('good', DateTime(2026, 12, 20)));
    File('${dir.path}/broken.json').writeAsStringSync('{not json');
    File('${dir.path}/old.json').writeAsStringSync('{"version": 0}');
    final list = await store.list();
    expect(list.map((r) => r.id), ['good']);
  });

  test('history lists newest first and keeps only the latest 500', () async {
    final store = HistoryStore(dir);
    final start = DateTime(2026, 1, 1);
    for (var i = 0; i < 501; i++) {
      await store.save(record('s$i', start.add(Duration(minutes: i))));
    }
    final list = await store.list();
    expect(list.length, 500);
    expect(list.first.id, 's500');
    expect(list.any((r) => r.id == 's0'), isFalse);
  });

  test('profile and settings persist', () async {
    final settings = SettingsStore(await SharedPreferences.getInstance());
    expect(settings.profile.onboarded, isFalse);
    await settings.saveProfile(const Profile(sport: 'gym', level: 'advanced', hand: 'left', onboarded: true));
    await settings.setVoice(true);
    await settings.setCamera('front');
    final again = SettingsStore(await SharedPreferences.getInstance());
    expect(again.profile, const Profile(sport: 'gym', level: 'advanced', hand: 'left', onboarded: true));
    expect(again.voice, isTrue);
    expect(again.camera, 'front');
  });

  test('the AI key is kept in secure storage and can be removed', () async {
    final keys = KeyStore(const FlutterSecureStorage());
    expect(await keys.read(), isNull);
    await keys.write(provider: 'gemini', model: 'gemini-flash-latest', key: 'k-123');
    final saved = await keys.read();
    expect((saved!.provider, saved.model, saved.key), ('gemini', 'gemini-flash-latest', 'k-123'));
    await keys.clear();
    expect(await keys.read(), isNull);
  });

  test('delete all my data empties history, settings and the key', () async {
    final store = HistoryStore(dir);
    final settings = SettingsStore(await SharedPreferences.getInstance());
    final keys = KeyStore(const FlutterSecureStorage());
    await store.save(record('a', DateTime(2026, 12, 20)));
    await settings.saveProfile(const Profile(sport: 'gym', level: 'advanced', hand: 'left', onboarded: true));
    await keys.write(provider: 'groq', model: 'm', key: 'k');
    await deleteAllData(history: store, settings: settings, keys: keys);
    expect(await store.list(), isEmpty);
    expect(settings.profile.onboarded, isFalse);
    expect(await keys.read(), isNull);
  });

  test('the on-phone model setting needs neither key nor address', () async {
    final keys = KeyStore(const FlutterSecureStorage());
    await keys.write(provider: 'onDevice', model: 'gemma-4-E2B-it', key: '');
    final saved = await keys.read();
    expect((saved?.provider, saved?.model, saved?.address), ('onDevice', 'gemma-4-E2B-it', null));
  });

  test('an Ollama setting needs no key but keeps the computer address', () async {
    final keys = KeyStore(const FlutterSecureStorage());
    await keys.write(provider: 'ollama', model: 'gemma4:e2b-it-qat', key: '', address: '192.168.1.20');
    final saved = await keys.read();
    expect((saved!.provider, saved.key, saved.address), ('ollama', '', '192.168.1.20'));
    await keys.write(provider: 'gemini', model: 'm', key: '');
    expect(await keys.read(), isNull); // cloud providers still need a key
  });
}
