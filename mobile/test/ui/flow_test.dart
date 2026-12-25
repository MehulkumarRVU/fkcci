import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocketcoach/coach/coach_client.dart';
import 'package:pocketcoach/data/history_store.dart';
import 'package:pocketcoach/data/key_store.dart';
import 'package:pocketcoach/data/profile.dart';
import 'package:pocketcoach/data/session_record.dart';
import 'package:pocketcoach/data/settings_store.dart';
import 'package:pocketcoach/pose/pose_source.dart';
import 'package:pocketcoach/pose/replay_pose_source.dart';
import 'package:pocketcoach/engine/analyzers/registry.dart';
import 'package:pocketcoach/ui/app.dart';
import 'package:pocketcoach/ui/services.dart';
import 'package:pocketcoach/ui/settings_screen.dart';
import 'package:pocketcoach/ui/summary_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../coach/coach_test.dart' show FakeLocalModel;
import '../data/data_test.dart' show record;
import '../engine/fixture.dart';

class MemoryHistory extends HistoryStore {
  final items = <String, SessionRecord>{};
  MemoryHistory() : super(Directory('/unused'));
  @override
  Future<void> save(SessionRecord r) async => items[r.id] = r;
  @override
  Future<bool> updateIfExists(SessionRecord r) async {
    if (!items.containsKey(r.id)) return false;
    await save(r);
    return true;
  }

  @override
  Future<List<SessionRecord>> list() async =>
      items.values.toList()..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  @override
  Future<void> delete(String id) async => items.remove(id);
  @override
  Future<void> deleteAll() async => items.clear();
}

List<PoseFrame> gymFrames() {
  final c = (parity['sessions'] as List).cast<Map<String, dynamic>>().firstWhere((s) => s['sport'] == 'gym');
  return [
    for (var t = 0; t < (c['frames'] as List).length; t++)
      PoseFrame(poseFrom((c['frames'] as List)[t] as List), const Size(1, 0.5625), Duration(milliseconds: t * 500)),
  ];
}

class FullDiskHistory extends MemoryHistory {
  bool full = true;
  @override
  Future<void> save(SessionRecord r) async {
    if (full) throw const FileSystemException('No space left on device');
    await super.save(r);
  }
}

class SlowKeyStore extends KeyStore {
  final gate = Completer<void>();
  SlowKeyStore() : super(const FlutterSecureStorage());
  @override
  Future<void> write({required String provider, required String model, required String key, String? address}) async {
    await gate.future;
    await super.write(provider: provider, model: model, key: key, address: address);
  }
}

class SlowLocalModel extends FakeLocalModel {
  final progress = StreamController<int>();
  int installs = 0;
  SlowLocalModel() : super(installed: false, reply: '- tip');
  @override
  Stream<int> install() {
    installs++;
    return progress.stream;
  }
}

class TrackingSource extends ReplayPoseSource {
  bool disposed = false;
  TrackingSource() : super(gymFrames(), interval: const Duration(milliseconds: 30));
  @override
  Future<void> dispose() async {
    disposed = true;
    await super.dispose();
  }
}

Future<AppServices> services(
    {http.Client? coachHttp, List<String>? spoken, PoseSource Function()? source, FakeLocalModel? local, HistoryStore? history}) async {
  return AppServices(
    settings: SettingsStore(await SharedPreferences.getInstance()),
    history: history ?? MemoryHistory(),
    keys: const KeyStore(FlutterSecureStorage()),
    coach: CoachClient(coachHttp ?? MockClient((_) async => http.Response('{}', 500)),
        local: local ?? FakeLocalModel(installed: false, reply: '- tip')),
    poseSource: ({required bool front}) =>
        source?.call() ?? ReplayPoseSource(gymFrames(), interval: const Duration(milliseconds: 30)),
    speak: (text) async => spoken?.add(text),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('first launch shows onboarding; finishing it saves the profile and opens Home', (t) async {
    final s = await services();
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    expect(find.text('PICK YOUR SPORT'), findsOneWidget);
    await t.tap(find.text('GYM'));
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    await t.tap(find.text('Advanced'));
    await t.tap(find.text('Left'));
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    expect(find.textContaining('2–3 m'), findsOneWidget);
    await t.tap(find.text('Start'));
    await t.pumpAndSettle();
    expect(s.settings.profile, const Profile(sport: 'gym', level: 'advanced', hand: 'left', onboarded: true));
    expect(find.text('Squat Form'), findsOneWidget);
    expect(find.text('Push-Up Form'), findsOneWidget);
  });

  testWidgets('settings saves the AI key securely and only ever shows it masked', (t) async {
    final s = await services();
    await s.settings.saveProfile(const Profile(onboarded: true));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('ai-key-field')), 200, scrollable: find.byType(Scrollable).first);
    await t.enterText(find.byKey(const Key('ai-key-field')), 'secret-key-1234');
    await t.ensureVisible(find.text('Save key'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save key'));
    await t.pumpAndSettle();
    final saved = await s.keys.read();
    expect(saved?.key, 'secret-key-1234');
    expect(saved?.provider, 'gemini');
    expect(find.text('secret-key-1234'), findsNothing);
    expect(find.textContaining('••••1234'), findsOneWidget);
  });

  testWidgets('delete all my data returns to onboarding', (t) async {
    final s = await services();
    await s.settings.saveProfile(const Profile(onboarded: true));
    await s.history.save(record('x', DateTime(2026, 12, 20)));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Delete all my data'), 200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(find.text('Delete all my data'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete all my data'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete everything'));
    await t.pumpAndSettle();
    expect(find.text('PICK YOUR SPORT'), findsOneWidget);
    expect(await s.history.list(), isEmpty);
  });

  testWidgets('summary hides the AI button without a key', (t) async {
    final s = await services();
    await t.pumpWidget(MaterialApp(home: SummaryScreen(services: s, record: record('a', DateTime(2026, 12, 20))..aiTips = null)));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.textContaining('Turn on the AI coach in Settings'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Get AI coaching tips'), findsNothing);
    expect(find.textContaining('Turn on the AI coach in Settings'), findsOneWidget);
  });

  testWidgets('AI tips: consent notice once, then tips are shown and saved', (t) async {
    final s = await services(
        coachHttp: MockClient((_) async => http.Response(
            '{"candidates":[{"content":{"parts":[{"text":"- Tip one\\n- Tip two\\n- Tip three"}]}}]}', 200)));
    await s.keys.write(provider: 'gemini', model: 'gemini-flash-latest', key: 'k');
    final r = record('a', DateTime(2026, 12, 20))..aiTips = null;
    await s.history.save(r);
    await t.pumpWidget(MaterialApp(home: SummaryScreen(services: s, record: r)));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Get AI coaching tips'), 200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(find.text('Get AI coaching tips'));
    await t.pumpAndSettle();
    await t.tap(find.text('Get AI coaching tips'));
    await t.pumpAndSettle();
    expect(find.textContaining('sends your session numbers (no video) to Google Gemini'), findsOneWidget);
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Tip two'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Tip two'), findsOneWidget);
    expect((await s.history.list()).single.aiTips, ['Tip one', 'Tip two', 'Tip three']);
    expect(s.settings.aiConsentShown, isTrue);
  });

  testWidgets('AI tips that arrive after the session was deleted do not bring it back', (t) async {
    final answer = Completer<http.Response>();
    final s = await services(coachHttp: MockClient((_) => answer.future));
    await s.keys.write(provider: 'gemini', model: 'gemini-flash-latest', key: 'k');
    await s.settings.setAiConsentShown();
    final r = record('a', DateTime(2026, 12, 20))..aiTips = null;
    await s.history.save(r);
    await t.pumpWidget(MaterialApp(home: SummaryScreen(services: s, record: r)));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Get AI coaching tips'), 200, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(find.text('Get AI coaching tips'));
    await t.pumpAndSettle();
    await t.tap(find.text('Get AI coaching tips'));
    await t.pump();
    await t.pumpWidget(const SizedBox()); // left the summary, then deleted everything
    await s.deleteEverything();
    answer.complete(http.Response('{"candidates":[{"content":{"parts":[{"text":"- Tip one"}]}}]}', 200));
    await t.pumpAndSettle();
    expect(await s.history.list(), isEmpty);
  });

  testWidgets('a replayed training session ends on its summary and is saved', (t) async {
    final spoken = <String>[];
    final s = await services(spoken: spoken);
    await s.settings.saveProfile(const Profile(sport: 'gym', onboarded: true));
    await s.settings.setVoice(true);
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Start training'));
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    expect(find.byKey(const Key('live-cue')), findsOneWidget);
    expect(spoken, isNotEmpty);
    for (var i = 1; i < spoken.length; i++) {
      expect(spoken[i], isNot(spoken[i - 1])); // only spoken when the shown cue changes
    }
    await t.tap(find.byTooltip('Finish'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pumpAndSettle();
    expect(find.text('Session summary'), findsOneWidget);
    expect((await s.history.list()).length, 1);
  });

  testWidgets('leaving or finishing training releases the pose source (camera and detector)', (t) async {
    final made = <TrackingSource>[];
    final s = await services(source: () => (made..add(TrackingSource())).last);
    await s.settings.saveProfile(const Profile(sport: 'gym', onboarded: true));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Start training'));
    await t.pump(const Duration(milliseconds: 500));
    await t.binding.handlePopRoute(); // system back button: asks before dropping the session
    await t.pumpAndSettle();
    expect(find.text('End this session?'), findsOneWidget);
    await t.tap(find.text('Discard'));
    await t.pumpAndSettle();
    expect(made.single.disposed, isTrue);
    await t.tap(find.text('Start training'));
    await t.pump();
    await t.pump(const Duration(seconds: 1)); // route transition
    await t.tap(find.byTooltip('Finish'));
    await t.pumpAndSettle();
    expect(made.last.disposed, isTrue);
  });

  testWidgets('when saving fails, the session is kept and can be saved again', (t) async {
    final history = FullDiskHistory();
    final s = await services(history: history);
    await s.settings.saveProfile(const Profile(sport: 'gym', onboarded: true));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Start training'));
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    Future<void> finish(Finder button) async {
      await t.tap(button);
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await finish(find.byTooltip('Finish'));
    expect(find.textContaining("couldn't be saved"), findsOneWidget);
    history.full = false;
    await finish(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('Session summary'), findsOneWidget);
    expect((await history.list()).single.result.frameCount, greaterThan(0));
  });

  testWidgets('leaving Settings while the AI key is being saved is safe', (t) async {
    final base = await services();
    final keys = SlowKeyStore();
    final s = AppServices(
        settings: base.settings, history: base.history, keys: keys, coach: base.coach, poseSource: base.poseSource, speak: base.speak);
    await t.pumpWidget(MaterialApp(home: SettingsScreen(services: s)));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('ai-key-field')), 200, scrollable: find.byType(Scrollable).first);
    await t.enterText(find.byKey(const Key('ai-key-field')), 'secret-key-1234');
    await t.ensureVisible(find.text('Save key'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save key'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    keys.gate.complete();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect((await keys.read())?.key, 'secret-key-1234');
  });

  testWidgets('choosing Ollama asks for the computer address instead of a key', (t) async {
    final s = await services();
    await s.settings.saveProfile(const Profile(onboarded: true));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    final scroll = find.byType(Scrollable).first;
    await t.scrollUntilVisible(find.byKey(const Key('ai-provider')), 200, scrollable: scroll);
    await t.tap(find.byKey(const Key('ai-provider')));
    await t.pumpAndSettle();
    await t.tap(find.text('Ollama (your computer)').last);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('ai-key-field')), findsNothing);
    await t.scrollUntilVisible(find.byKey(const Key('ai-address-field')), 200, scrollable: scroll);
    await t.enterText(find.byKey(const Key('ai-address-field')), '192.168.1.20');
    await t.ensureVisible(find.text('Save'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    final saved = await s.keys.read();
    expect((saved?.provider, saved?.address, saved?.model), ('ollama', '192.168.1.20', 'gemma4:e2b-it-qat'));
  });

  testWidgets('on-phone model: no key or address; download, then save and remove the model', (t) async {
    final local = FakeLocalModel(installed: false, reply: '- tip');
    final s = await services(local: local);
    await s.settings.saveProfile(const Profile(onboarded: true));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    final scroll = find.byType(Scrollable).first;
    await t.scrollUntilVisible(find.byKey(const Key('ai-provider')), 200, scrollable: scroll);
    await t.tap(find.byKey(const Key('ai-provider')));
    await t.pumpAndSettle();
    await t.tap(find.text('On this phone (Gemma 4 E2B)').last);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('ai-key-field')), findsNothing);
    expect(find.byKey(const Key('ai-address-field')), findsNothing);
    await t.scrollUntilVisible(find.byKey(const Key('model-download')), 200, scrollable: scroll);
    expect(find.textContaining('2.6 GB'), findsWidgets);
    await t.tap(find.byKey(const Key('model-download')));
    await t.pumpAndSettle();
    expect(local.installed, isTrue);
    expect(find.byKey(const Key('model-delete')), findsOneWidget);
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect((await s.keys.read())?.provider, 'onDevice');
    await t.tap(find.byKey(const Key('model-delete')));
    await t.pumpAndSettle();
    expect(local.installed, isFalse);
  });

  testWidgets('a model download goes on, once, while another tab is open', (t) async {
    final local = SlowLocalModel();
    final s = await services(local: local);
    await s.settings.saveProfile(const Profile(onboarded: true));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    Future<void> openModelPanel() async {
      await t.tap(find.text('Settings'));
      await t.pumpAndSettle();
      final scroll = find.byType(Scrollable).first;
      await t.scrollUntilVisible(find.byKey(const Key('ai-provider')), 200, scrollable: scroll);
      await t.tap(find.byKey(const Key('ai-provider')));
      await t.pumpAndSettle();
      await t.tap(find.text('On this phone (Gemma 4 E2B)').last);
      await t.pumpAndSettle();
    }

    await openModelPanel();
    await t.ensureVisible(find.byKey(const Key('model-download')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('model-download')));
    local.progress.add(40);
    await t.pump();
    await t.pump();
    expect(find.text('Downloading… 40%'), findsOneWidget);
    await t.tap(find.text('Train'));
    await t.pumpAndSettle();
    await openModelPanel();
    expect(find.text('Downloading… 40%'), findsOneWidget);
    expect(find.byKey(const Key('model-download')), findsNothing);
    expect(local.installs, 1);
    local.installed = true;
    await local.progress.close();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('model-delete')), findsOneWidget);
  });

  testWidgets('settings ends with the demo and the app icon footer', (t) async {
    final s = await services();
    await s.settings.saveProfile(const Profile(onboarded: true));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('PocketCoach AI'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('open-demo')), findsOneWidget);
    expect(find.text('Watch a demo'), findsOneWidget);
    expect(find.bySemanticsLabel('PocketCoach app icon'), findsOneWidget);
  });

  // Harden: every screen lays out without overflow at large text sizes, in landscape and on a tablet.
  for (final (name, size, scale) in [
    ('phone 1.3x text', const Size(360, 780), 1.3),
    ('phone 2x text', const Size(360, 780), 2.0),
    ('phone landscape', const Size(800, 360), 1.0),
    ('S24 landscape 1.5x text', const Size(892, 388), 1.5),
    ('S24 landscape 2x text', const Size(892, 388), 2.0),
    ('foldable inner screen', const Size(673, 841), 1.3),
    ('tablet', const Size(1024, 1366), 1.3),
  ]) {
    testWidgets('no overflow: $name', (t) async {
      t.view.physicalSize = size * 3;
      t.view.devicePixelRatio = 3;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final s = await services();
      await t.pumpWidget(PocketCoachApp(services: s));
      await t.pumpAndSettle();
      _noOverflow(t, 'onboarding 1');
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
      _noOverflow(t, 'onboarding 2');
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
      _noOverflow(t, 'onboarding 3');
      await t.tap(find.text('Start'));
      await t.pumpAndSettle();
      _noOverflow(t, 'home');
      // The live screen, read from across the room: big numbers, the cue and the control dock.
      await t.ensureVisible(find.text('Start training'));
      await t.pumpAndSettle();
      await t.tap(find.text('Start training'));
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      _noOverflow(t, 'training');
      await t.tap(find.byTooltip('Pause'));
      await t.pump(const Duration(milliseconds: 200));
      _noOverflow(t, 'training paused');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.tap(find.text('Discard'));
      await t.pumpAndSettle();
      await s.history.save(record('a', DateTime(2026, 12, 20)));
      await t.tap(find.text('History'));
      await t.pumpAndSettle();
      _noOverflow(t, 'history');
      await t.tap(find.text('Settings'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('PocketCoach AI'), 400, scrollable: find.byType(Scrollable).first);
      _noOverflow(t, 'settings');
      final r = (await s.history.list()).first;
      await t.pumpWidget(MaterialApp(home: SummaryScreen(services: s, record: r)));
      await t.pumpAndSettle();
      _noOverflow(t, 'summary');
      await t.scrollUntilVisible(find.text('AI coach'), 300, scrollable: find.byType(Scrollable).first);
      _noOverflow(t, 'summary scrolled');
      // No issues, and the longest real skill name, scrolled to the end.
      final longest = [for (final x in activeSports) ...analyzerFor(x.key).skills].reduce((a, b) => a.length >= b.length ? a : b);
      final clean = SessionRecord(
        id: 'clean', sport: r.sport, skill: longest, level: r.level, hand: r.hand, startedAt: r.startedAt,
        duration: r.duration, result: r.result, issueCounts: const {}, angleRanges: const {},
      );
      await t.pumpWidget(MaterialApp(home: SummaryScreen(services: s, record: clean)));
      await t.pumpAndSettle();
      _noOverflow(t, 'summary, no issues, long name');
      await t.scrollUntilVisible(find.text('AI coach'), 300, scrollable: find.byType(Scrollable).first);
      _noOverflow(t, 'summary, no issues, scrolled');
    });
  }

  testWidgets('settings: changing sport and level saves without framework errors', (t) async {
    final s = await services();
    await s.settings.saveProfile(const Profile(onboarded: true));
    await t.pumpWidget(PocketCoachApp(services: s));
    await t.pumpAndSettle();
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('Advanced'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(s.profile.value.level, 'advanced');
  });
}

void _noOverflow(WidgetTester t, String where) {
  final errors = <String>[];
  Object? e;
  while ((e = t.takeException()) != null) {
    errors.add(e is FlutterError ? e.toStringDeep().split('\n').take(12).join(' / ') : '$e');
  }
  if (errors.isNotEmpty) fail('$where: ${errors.join(' ||| ')}');
  if (e is FlutterError) {
    final line = e.toStringDeep().split('\n').where((l) => l.contains('lib/ui/')).take(2).join(' | ');
    fail('$where: ${e.message.split('\n').first} $line');
  }
  expect(e, isNull, reason: where);
}
