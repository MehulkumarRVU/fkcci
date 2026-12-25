// Port of backend/app/pose_engine/shared/reaction.py.

const double readyThreshold = 85.0;
const double triggeredThreshold = 70.0;
const int minReactionFrames = 3;

/// Time from a technique fault (<70) back to good form (>=85), scored 0-100;
/// null with a status when there is nothing honest to measure.
(double?, String) measureReaction(List<double> techniqueScores, List<double>? timestamps) {
  if (techniqueScores.length < minReactionFrames) return (null, 'insufficient_data');
  final useTs = timestamps != null && timestamps.isNotEmpty && timestamps.length == techniqueScores.length;
  final gaps = <double>[];
  var triggered = false;
  var triggerIndex = 0;
  for (var i = 0; i < techniqueScores.length; i++) {
    final s = techniqueScores[i];
    if (!triggered && s < triggeredThreshold) {
      triggered = true;
      triggerIndex = i;
    } else if (triggered && s >= readyThreshold) {
      final gap = useTs ? timestamps[i] - timestamps[triggerIndex] : (i - triggerIndex).toDouble();
      if (gap.isFinite && gap >= 0) gaps.add(gap); // a broken clock measures nothing
      triggered = false;
    }
  }
  if (gaps.isEmpty) return (null, 'not_measured');
  final avg = gaps.reduce((a, b) => a + b) / gaps.length;
  final scale = useTs ? 1.5 : 5.0;
  return ((100.0 * (scale / (scale + avg))).clamp(0.0, 100.0), 'measured');
}
