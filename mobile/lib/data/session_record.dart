import '../engine/session.dart';

/// One finished training session, as stored in history and summarised for the AI coach.
class SessionRecord {
  final String id, sport, skill, level, hand;
  final DateTime startedAt;
  final Duration duration;
  final SessionResult result;

  /// How many analysed frames showed each problem/warning cue (❌ / ⚠️).
  final Map<String, int> issueCounts;

  /// Lowest and highest value of each tracked joint angle (degrees).
  final Map<String, (double, double)> angleRanges;
  List<String>? aiTips;

  SessionRecord({
    required this.id,
    required this.sport,
    required this.skill,
    required this.level,
    required this.hand,
    required this.startedAt,
    required this.duration,
    required this.result,
    this.issueCounts = const {},
    this.angleRanges = const {},
    this.aiTips,
  });

  /// The most frequent issues first.
  List<MapEntry<String, int>> topIssues([int n = 3]) =>
      (issueCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(n).toList();

  Map<String, dynamic> toJson() => {
        'version': 1,
        'id': id,
        'sport': sport,
        'skill': skill,
        'level': level,
        'hand': hand,
        'started_at': startedAt.toIso8601String(),
        'duration_ms': duration.inMilliseconds,
        'result': result.toJson(),
        'issue_counts': issueCounts,
        'angle_ranges': {for (final e in angleRanges.entries) e.key: [e.value.$1, e.value.$2]},
        'ai_tips': aiTips,
      };

  factory SessionRecord.fromJson(Map<String, dynamic> j) => SessionRecord(
        id: j['id'] as String,
        sport: j['sport'] as String,
        skill: j['skill'] as String,
        level: j['level'] as String,
        hand: j['hand'] as String,
        startedAt: DateTime.parse(j['started_at'] as String),
        duration: Duration(milliseconds: j['duration_ms'] as int),
        result: SessionResult.fromJson(j['result'] as Map<String, dynamic>),
        issueCounts: Map<String, int>.from(j['issue_counts'] as Map),
        angleRanges: {
          for (final e in (j['angle_ranges'] as Map).entries)
            e.key as String: ((e.value[0] as num).toDouble(), (e.value[1] as num).toDouble()),
        },
        aiTips: (j['ai_tips'] as List?)?.cast<String>(),
      );
}
