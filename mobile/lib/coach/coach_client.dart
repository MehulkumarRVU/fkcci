import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../data/session_record.dart';
import 'local_model.dart';
import 'providers.dart';

class CoachReply {
  final List<String> tips;
  final String? error;
  const CoachReply(this.tips, [this.error]);
  const CoachReply.failed(String message) : this(const [], message);
}

/// Everything the AI coach is told about a session: numbers and cue texts only.
/// No images, video, landmarks or anything identifying.
Map<String, dynamic> buildSummary(SessionRecord r) {
  double? round1(double? v) => v == null ? null : (v * 10).round() / 10;
  return {
    'sport': r.sport,
    'skill': r.skill,
    'level': r.level,
    'hand': r.hand,
    'duration_s': r.duration.inSeconds,
    'overall_score': round1(r.result.overallScore),
    'technique_accuracy': round1(r.result.techniqueAccuracy),
    'balance_score': round1(r.result.balanceScore),
    'counters': r.result.counters,
    'top_issues': [for (final e in r.topIssues(5)) {'cue': e.key, 'frames': e.value}],
    'angle_ranges': {for (final e in r.angleRanges.entries) e.key: [round1(e.value.$1), round1(e.value.$2)]},
    'angle_notes': {
      for (final k in r.angleRanges.keys)
        if (angleNotes[k] != null) k: angleNotes[k],
    },
  };
}

/// What each measured joint angle means, sent with the angles: small models otherwise read
/// "higher knee angle" as "deeper squat" (seen on a local 4B model), which is backwards.
const Map<String, String> angleNotes = {
  'knee_flexion': 'knee angle: 180 = straight leg; smaller = deeper bend',
  'knee_bend': 'knee angle: 180 = straight leg; smaller = deeper bend',
  'elbow_flexion': 'elbow angle: 180 = straight arm; smaller = more bent',
  'left_elbow': 'elbow angle: 180 = straight arm; smaller = more bent',
  'right_elbow': 'elbow angle: 180 = straight arm; smaller = more bent',
  'hook_elbow': 'elbow angle: 180 = straight arm; 90 is the ideal hook',
  'arm_extension': 'arm angle: 180 = fully extended arm; smaller = more bent',
  'punch_extension': 'arm angle: 180 = fully extended punch; smaller = shorter punch',
  'body_line': 'shoulder-hip-knee angle: 180 = straight body; smaller = hips sagging or piking',
};

/// Ollama's OpenAI-compatible endpoint on the user's computer, from what they typed
/// (an IP or hostname, with or without scheme, port or /v1). Null when empty.
String? ollamaBaseUrl(String input) {
  var s = input.trim();
  if (s.isEmpty) return null;
  if (!s.contains('://')) s = 'http://$s';
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty) return null;
  final port = u.hasPort ? u.port : 11434;
  return '${u.scheme}://${u.host}:$port/v1';
}

const _system = 'You are a concise, encouraging sports technique coach. You get a summary of one '
    'practice session measured by a phone camera: scores out of 100, how many frames showed each '
    'issue, and joint-angle ranges in degrees with what each angle means (angle_notes). Reply with '
    '3 to 5 short, specific tips for the next session, one per line, each starting with "- ". '
    'No introduction, no medical advice.';

class CoachClient {
  final http.Client _http;
  final Duration timeout;

  /// The on-phone model; null on builds without one.
  final LocalModel? local;
  CoachClient(this._http, {this.timeout = const Duration(seconds: 25), this.local});

  Future<CoachReply> tips(SessionRecord r, Provider p, String model, String key, {String? address}) =>
      _ask(p, model, key, 'Session summary (JSON): ${jsonEncode(buildSummary(r))}', parse: true, address: address);

  Future<CoachReply> testKey(Provider p, String model, String key, {String? address}) =>
      _ask(p, model, key, 'Reply with: ok', parse: false, address: address);

  Future<CoachReply> _ask(Provider p, String model, String key, String prompt,
      {required bool parse, String? address}) async {
    if (p == Provider.onDevice) return _askLocal(prompt, parse: parse);
    var base = p.baseUrl;
    if (p == Provider.ollama) {
      final url = ollamaBaseUrl(address ?? '');
      if (url == null) return const CoachReply.failed("Set your computer's address in Settings first.");
      base = url;
    }
    try {
      final http.Response res;
      if (p == Provider.gemini) {
        res = await _http
            .post(Uri.parse('${p.baseUrl}/models/$model:generateContent'),
                headers: {'Content-Type': 'application/json', 'x-goog-api-key': key},
                body: jsonEncode({
                  'systemInstruction': {'parts': [{'text': _system}]},
                  'contents': [{'role': 'user', 'parts': [{'text': prompt}]}],
                  'generationConfig': {'temperature': 0.4, 'maxOutputTokens': 400},
                }))
            .timeout(timeout);
      } else {
        res = await _http
            .post(Uri.parse('$base/chat/completions'),
                headers: {
                  'Content-Type': 'application/json',
                  if (p.needsKey) 'Authorization': 'Bearer $key',
                },
                body: jsonEncode({
                  'model': model,
                  'temperature': 0.4,
                  'max_tokens': 400,
                  'messages': [
                    {'role': 'system', 'content': _system},
                    {'role': 'user', 'content': prompt},
                  ],
                }))
            .timeout(timeout);
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        return CoachReply.failed('The key was rejected by ${p.label}. Check it in Settings.');
      }
      if (res.statusCode == 429) {
        return CoachReply.failed('${p.label} free-tier limit reached. Try again later.');
      }
      if (res.statusCode != 200) return CoachReply.failed('${p.label} returned an error (${res.statusCode}).');
      final text = _text(p, res.body);
      if (text == null || text.trim().isEmpty) return CoachReply.failed('Unexpected reply from ${p.label}.');
      if (!parse) return const CoachReply([]);
      final tips = parseTips(text);
      return tips.isEmpty ? CoachReply.failed('Unexpected reply from ${p.label}.') : CoachReply(tips);
    } on TimeoutException {
      return CoachReply.failed('${p.label} took too long to answer.');
    } on SocketException {
      return _offline(p, address);
    } on http.ClientException {
      return _offline(p, address);
    } catch (_) {
      return CoachReply.failed('Unexpected reply from ${p.label}.');
    }
  }

  Future<CoachReply> _askLocal(String prompt, {required bool parse}) async {
    final m = local;
    try {
      if (m == null || !await m.isInstalled()) {
        return const CoachReply.failed('Download the on-phone model in Settings first.');
      }
      final text = await m.generate(_system, prompt);
      if (text.trim().isEmpty) return const CoachReply.failed('The on-phone model gave no answer. Try again.');
      if (!parse) return const CoachReply([]);
      final tips = parseTips(text);
      return tips.isEmpty ? const CoachReply.failed('The on-phone model gave no usable tips. Try again.') : CoachReply(tips);
    } catch (_) {
      return const CoachReply.failed('The on-phone model could not run. This phone may be short of memory '
          '(it needs about 8 GB of RAM); try closing other apps.');
    }
  }

  static CoachReply _offline(Provider p, String? address) => p == Provider.ollama
      ? CoachReply.failed("Can't reach Ollama at ${address ?? ''}. Is it running, set up for the network, "
          'and is the phone on the same Wi-Fi?')
      : const CoachReply.failed('No internet connection. Your session is saved; try again later.');

  static String? _text(Provider p, String body) {
    final j = jsonDecode(body) as Map<String, dynamic>;
    if (p == Provider.gemini) {
      final parts = (j['candidates'] as List).first['content']['parts'] as List;
      return parts.map((e) => e['text'] ?? '').join();
    }
    return (j['choices'] as List).first['message']['content'] as String?;
  }
}

/// Lines that look like list items ("- ", "* ", "• ", "1. "), else non-empty lines; at most 5.
List<String> parseTips(String text) {
  final lines = text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  final bullet = RegExp(r'^(?:[-*•]|\d+[.)])\s+');
  final items = lines.where(bullet.hasMatch).map((l) => l.replaceFirst(bullet, '').trim()).toList();
  return (items.isNotEmpty ? items : lines).where((l) => l.isNotEmpty).take(5).toList();
}
