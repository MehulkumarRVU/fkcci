// Port of BaseAnalyzer.analyze_session plus the boxing and gym session counters.
import 'analyzers/base.dart';
import 'analyzers/boxing.dart';
import 'analyzers/gym.dart';
import 'confidence.dart';
import 'geometry.dart';
import 'landmark.dart';
import 'reaction.dart';
import 'smoothing.dart';

class SessionResult {
  final double? overallScore, techniqueAccuracy, balanceScore, reactionScore;
  final String reactionStatus, evaluationStatus;
  final double poseConfidence;
  final int frameCount;
  final List<String> reliabilityReasons;
  final Map<String, int> counters;

  const SessionResult({
    this.overallScore,
    this.techniqueAccuracy,
    this.balanceScore,
    this.reactionScore,
    required this.reactionStatus,
    required this.poseConfidence,
    required this.frameCount,
    required this.evaluationStatus,
    this.reliabilityReasons = const [],
    this.counters = const {},
  });

  bool get isReliable => evaluationStatus == 'reliable';

  Map<String, dynamic> toJson() => {
        'overall_score': overallScore,
        'technique_accuracy': techniqueAccuracy,
        'balance_score': balanceScore,
        'reaction_score': reactionScore,
        'reaction_status': reactionStatus,
        'pose_confidence': poseConfidence,
        'frame_count': frameCount,
        'evaluation_status': evaluationStatus,
        'reliability_reasons': reliabilityReasons,
        'counters': counters,
      };

  factory SessionResult.fromJson(Map<String, dynamic> j) {
    double? n(String k) => (j[k] as num?)?.toDouble();
    return SessionResult(
      overallScore: n('overall_score'),
      techniqueAccuracy: n('technique_accuracy'),
      balanceScore: n('balance_score'),
      reactionScore: n('reaction_score'),
      reactionStatus: j['reaction_status'] as String,
      poseConfidence: n('pose_confidence') ?? 0,
      frameCount: j['frame_count'] as int,
      evaluationStatus: j['evaluation_status'] as String,
      reliabilityReasons: List<String>.from(j['reliability_reasons'] as List),
      counters: Map<String, int>.from(j['counters'] as Map),
    );
  }
}

double _mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;

SessionResult analyzeSession(Analyzer analyzer, List<Pose> frames, List<double> timestamps, String skill,
    String level, String hand) {
  final counters = _counters(analyzer, frames, skill, level, hand);
  final overallCoverage = frames.isEmpty ? 0.0 : _mean([for (final f in frames) defaultGate.frameQuality(f).coverage]);

  SessionResult insufficient(String reason) => SessionResult(
        reactionStatus: 'insufficient_data',
        poseConfidence: overallCoverage,
        frameCount: 0,
        evaluationStatus: 'insufficient_evidence',
        reliabilityReasons: [reason],
        counters: counters,
      );

  final (kept, keptTs) = rejectLowConfidenceFrames(frames, timestamps);
  if (kept.isEmpty) return insufficient('no_reliably_visible_frames');

  final results = [for (final f in smoothLandmarks(kept)) analyzer.analyzeFrameFull(f, skill, level, hand)];
  final reliable = results.where((r) => r.score != null).toList();
  if (reliable.isEmpty) return insufficient('no_reliably_scored_frames');

  final scores = smoothSeries([for (final r in reliable) r.score!]);
  // Every frame has a technique score, or none does (Analyzer.hasTechniqueChecks).
  final rawTech = [for (final r in reliable) ?r.techniqueAccuracy];
  final tech = smoothSeries(rawTech);
  final bal = smoothSeries([for (final r in reliable) r.balanceScore!]);
  // Unscored frames and outliers were dropped above: drop their timestamps too, or the
  // reaction gap falls back from seconds to counting frames.
  final scoredTs = [
    for (var i = 0; i < results.length && i < keptTs.length; i++)
      if (results[i].score != null) keptTs[i],
  ];
  final techTs = [for (final i in inlierIndices(rawTech)) if (i < scoredTs.length) scoredTs[i]];
  final (reaction, reactionStatus) = tech.isEmpty ? (null, 'not_measured') : measureReaction(tech, techTs);
  return SessionResult(
    overallScore: _mean(scores),
    techniqueAccuracy: tech.isEmpty ? null : _mean(tech),
    balanceScore: _mean(bal),
    reactionScore: reaction,
    reactionStatus: reactionStatus,
    poseConfidence: overallCoverage,
    frameCount: results.length,
    evaluationStatus: 'reliable',
    counters: counters,
  );
}

Map<String, int> _counters(Analyzer analyzer, List<Pose> frames, String skill, String level, String hand) {
  if (analyzer is BoxingAnalyzer) {
    // Combinations: runs of 2+ consecutive frames with punch extension > 140 degrees.
    var combos = 0, run = 0;
    for (final f in frames) {
      final v = analyzer.analyzeFrame(f, skill, level, hand).jointAngles['punch_extension'];
      if (v == null) {
        run = 0;
      } else if (v > 140) {
        run++;
      } else {
        if (run >= 2) combos++;
        run = 0;
      }
    }
    if (run >= 2) combos++;
    return {'combination_count': combos};
  }
  if (analyzer is GymAnalyzer) {
    final push = isPushUpSkill(skill);
    final (down, up) = skill.toLowerCase().contains('push') ? (100.0, 150.0) : (140.0, 160.0);
    var reps = 0;
    var inDown = false;
    for (final f in frames) {
      final a = push
          ? angleSafe(landmarkAt(f, L.leftShoulder), landmarkAt(f, L.leftElbow), landmarkAt(f, L.leftWrist))
          : angleSafe(landmarkAt(f, L.leftHip), landmarkAt(f, L.leftKnee), landmarkAt(f, L.leftAnkle));
      if (a == null) continue; // a hidden joint says nothing about the movement
      if (a < down && !inDown) inDown = true;
      if (a >= up && inDown) {
        reps++;
        inDown = false;
      }
    }
    return {'estimated_reps': reps};
  }
  return const {};
}
