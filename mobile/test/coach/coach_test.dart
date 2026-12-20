import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pocketcoach/coach/coach_client.dart';
import 'package:pocketcoach/coach/providers.dart';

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
      'balance_score', 'counters', 'top_issues', 'angle_ranges',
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
}
