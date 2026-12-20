import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocketcoach/coach/coach_client.dart';
import 'package:pocketcoach/coach/local_model.dart';
import 'package:pocketcoach/coach/providers.dart';
import 'package:pocketcoach/data/session_record.dart';

import '../data/data_test.dart' show record;

const tipsText = '- Keep your rear hand at your chin.\n- Turn your hips through the cross.\n'
    '* Exhale on every punch.\n1. Reset your stance after each combo.';

http.Response geminiReply(String text) => http.Response(
    jsonEncode({
      'candidates': [
        {'content': {'parts': [{'text': text}]}}
      ]
    }),
    200);

http.Response chatReply(String text) => http.Response(
    jsonEncode({
      'choices': [
        {'message': {'role': 'assistant', 'content': text}}
      ]
    }),
    200);

void main() {
  final session = record('a', DateTime(2026, 12, 20));

  test('the summary carries only session numbers and cues', () {
    final s = buildSummary(session);
    expect(s.keys.toSet(), {
      'sport', 'skill', 'level', 'hand', 'duration_s', 'overall_score', 'technique_accuracy',
      'balance_score', 'counters', 'top_issues', 'angle_ranges', 'angle_notes',
    });
    expect(jsonEncode(s), isNot(contains('landmark')));
    expect(s['top_issues'], [
      {'cue': '⚠️ Punch not fully extended.', 'frames': 12}
    ]);
  });

  test('Gemini: generateContent with the key in x-goog-api-key, tips parsed', () async {
    late http.Request sent;
    final client = CoachClient(MockClient((req) async {
      sent = req;
      return geminiReply(tipsText);
    }));
    final reply = await client.tips(session, Provider.gemini, 'gemini-flash-latest', 'G-KEY');
    expect(sent.url.toString(),
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-latest:generateContent');
    expect(sent.headers['x-goog-api-key'], 'G-KEY');
    expect(sent.url.queryParameters, isEmpty); // key never in the URL
    expect(reply.error, isNull);
    expect(reply.tips, [
      'Keep your rear hand at your chin.',
      'Turn your hips through the cross.',
      'Exhale on every punch.',
      'Reset your stance after each combo.',
    ]);
  });

  for (final p in [Provider.openrouter, Provider.groq, Provider.nvidia]) {
    test('${p.name}: OpenAI-style chat completions with a bearer key', () async {
      late http.Request sent;
      final client = CoachClient(MockClient((req) async {
        sent = req;
        return chatReply(tipsText);
      }));
      final reply = await client.tips(session, p, p.defaultModel, 'K-1');
      expect(sent.url.toString(), '${p.baseUrl}/chat/completions');
      expect(sent.headers['Authorization'], 'Bearer K-1');
      final body = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(body['model'], p.defaultModel);
      expect(reply.tips.length, 4);
    });
  }

  group('coach_errors_never_throw', () {
    Future<CoachReply> run(Future<http.Response> Function(http.Request) handler) =>
        CoachClient(MockClient(handler), timeout: const Duration(milliseconds: 50))
            .tips(session, Provider.groq, 'm', 'k');

    test('rejected key', () async {
      final r = await run((_) async => http.Response('{"error": "bad key"}', 401));
      expect(r.tips, isEmpty);
      expect(r.error, contains('rejected'));
    });
    test('rate limit', () async {
      expect((await run((_) async => http.Response('{}', 429))).error, contains('limit'));
    });
    test('timeout', () async {
      final r = await run((_) => Completer<http.Response>().future);
      expect(r.error, contains('too long'));
    });
    test('malformed reply', () async {
      expect((await run((_) async => http.Response('<html>', 200))).error, contains('Unexpected'));
    });
    test('no connection', () async {
      expect((await run((_) async => throw const SocketException('down'))).error, contains('internet'));
    });
    test('empty answer', () async {
      expect((await run((_) async => chatReply('   '))).error, contains('Unexpected'));
    });
  });

  test('testKey sends a tiny request and reports success', () async {
    final client = CoachClient(MockClient((req) async => chatReply('ok')));
    final r = await client.testKey(Provider.openrouter, 'openrouter/free', 'k');
    expect(r.error, isNull);
  });

  test('angle meanings travel with the angles, so models do not read them backwards', () {
    final squat = record('s', DateTime(2026, 12, 20));
    final r = SessionRecordWithAngles.of(squat, {'knee_flexion': (96.0, 171.0), 'punch_extension': (101.0, 171.0)});
    final notes = buildSummary(r)['angle_notes'] as Map<String, dynamic>;
    expect(notes['knee_flexion'], contains('smaller = deeper'));
    expect(notes['punch_extension'], contains('180 = fully extended'));
    expect(notes.keys.toSet(), {'knee_flexion', 'punch_extension'});
  });

  group('ollama (your computer)', () {
    test('address normalisation', () {
      expect(ollamaBaseUrl('192.168.1.20'), 'http://192.168.1.20:11434/v1');
      expect(ollamaBaseUrl(' http://192.168.1.20 '), 'http://192.168.1.20:11434/v1');
      expect(ollamaBaseUrl('mac.local:11500'), 'http://mac.local:11500/v1');
      expect(ollamaBaseUrl('http://10.0.0.5:11434/v1/'), 'http://10.0.0.5:11434/v1');
      expect(ollamaBaseUrl(''), isNull);
      expect(ollamaBaseUrl('http://'), isNull);
    });

    test('chat completions on the computer, no key sent', () async {
      late http.Request sent;
      final client = CoachClient(MockClient((req) async {
        sent = req;
        return chatReply(tipsText);
      }));
      final reply = await client.tips(session, Provider.ollama, 'gemma4:e2b-it-qat', '', address: '192.168.1.20');
      expect(sent.url.toString(), 'http://192.168.1.20:11434/v1/chat/completions');
      expect(sent.headers.containsKey('Authorization'), isFalse);
      expect((jsonDecode(sent.body) as Map)['model'], 'gemma4:e2b-it-qat');
      expect(reply.tips.length, 4);
    });

    test('unreachable computer gives a plain message', () async {
      final r = await CoachClient(MockClient((_) async => throw const SocketException('refused')))
          .tips(session, Provider.ollama, 'm', '', address: '192.168.1.20');
      expect(r.error, contains("Can't reach Ollama at 192.168.1.20"));
    });

    test('missing address is reported before any request', () async {
      var called = false;
      final r = await CoachClient(MockClient((_) async {
        called = true;
        return chatReply('x');
      })).tips(session, Provider.ollama, 'm', '');
      expect(called, isFalse);
      expect(r.error, contains('address'));
    });

    test('ollama needs an address, not a key', () {
      expect(Provider.ollama.needsKey, isFalse);
      expect(Provider.gemini.needsKey, isTrue);
    });
  });

  group('on this phone (Gemma 4 E2B)', () {
    test('tips come from the local model; no network request, no key', () async {
      var network = false;
      final local = FakeLocalModel(installed: true, reply: tipsText);
      final r = await CoachClient(MockClient((_) async {
        network = true;
        return chatReply('x');
      }), local: local).tips(session, Provider.onDevice, Provider.onDevice.defaultModel, '');
      expect(network, isFalse);
      expect(r.error, isNull);
      expect(r.tips, hasLength(4));
      expect(local.lastPrompt, contains('"sport"'));
      expect(local.lastSystem, contains('coach'));
    });

    test('model not downloaded yet is reported before generating', () async {
      final local = FakeLocalModel(installed: false, reply: tipsText);
      final r = await CoachClient(MockClient((_) async => chatReply('x')), local: local)
          .tips(session, Provider.onDevice, 'm', '');
      expect(local.lastPrompt, isNull);
      expect(r.error, contains('Download'));
    });

    test('a model failure becomes a message, never an exception', () async {
      final local = FakeLocalModel(installed: true, reply: tipsText, fail: true);
      final r = await CoachClient(MockClient((_) async => chatReply('x')), local: local)
          .tips(session, Provider.onDevice, 'm', '');
      expect(r.error, contains('on-phone model'));
    });

    test('testKey checks the model answers', () async {
      final local = FakeLocalModel(installed: true, reply: 'ok');
      final r = await CoachClient(MockClient((_) async => chatReply('x')), local: local)
          .testKey(Provider.onDevice, 'm', '');
      expect(r.error, isNull);
    });

    test('needs neither key nor address', () {
      expect(Provider.onDevice.needsKey, isFalse);
      expect(Provider.onDevice.needsAddress, isFalse);
      expect(Provider.ollama.needsAddress, isTrue);
    });
  });
}

/// Test double for the on-phone model.
class FakeLocalModel implements LocalModel {
  bool installed;
  final String reply;
  final bool fail;
  String? lastPrompt, lastSystem;
  FakeLocalModel({required this.installed, required this.reply, this.fail = false});

  @override
  String get name => 'Gemma 4 E2B';
  @override
  int get downloadBytes => 2600000000;
  @override
  Future<bool> isInstalled() async => installed;
  @override
  Stream<int> install() async* {
    for (final p in [0, 50, 100]) {
      yield p;
    }
    installed = true;
  }
  @override
  Future<void> delete() async => installed = false;
  @override
  Future<String> generate(String system, String prompt) async {
    if (fail) throw StateError('native failure');
    lastSystem = system;
    lastPrompt = prompt;
    return reply;
  }
}

/// Test helper: the fixture record with chosen angle ranges.
extension SessionRecordWithAngles on SessionRecord {
  static SessionRecord of(SessionRecord r, Map<String, (double, double)> ranges) => SessionRecord(
        id: r.id, sport: r.sport, skill: r.skill, level: r.level, hand: r.hand, startedAt: r.startedAt,
        duration: r.duration, result: r.result, issueCounts: r.issueCounts, angleRanges: ranges);
}
