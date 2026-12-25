// Port of backend/app/pose_engine/shared/smoothing.py.
import 'dart:math' as math;

import 'confidence.dart';
import 'landmark.dart';

const double emaAlpha = 0.3;
const double outlierStdMultiplier = 2.5;
const double minSessionFrameCoverage = 0.4;

bool _finite(Landmark l) => l.x.isFinite && l.y.isFinite && l.z.isFinite;

/// Drops frames whose coverage is below [minCoverage], keeping timestamps aligned.
(List<Pose>, List<double>) rejectLowConfidenceFrames(List<Pose> frames, List<double> timestamps,
    {double minCoverage = minSessionFrameCoverage}) {
  final kept = <Pose>[], keptTs = <double>[];
  for (var i = 0; i < frames.length; i++) {
    if (defaultGate.coverage(frames[i]) >= minCoverage) {
      kept.add(frames[i]);
      if (i < timestamps.length) keptTs.add(timestamps[i]);
    }
  }
  return (kept, keptTs);
}

/// EMA on x/y/z of confidently visible landmarks; low-visibility points pass through unchanged.
List<Pose> smoothLandmarks(List<Pose> frames, {double alpha = 0.4}) {
  if (frames.isEmpty) return frames;
  final out = <Pose>[frames.first];
  var prev = frames.first;
  for (final frame in frames.skip(1)) {
    final next = <Landmark>[];
    for (var i = 0; i < frame.length; i++) {
      final lm = frame[i];
      if (lm.visibility < defaultGate.threshold || !_finite(lm)) {
        next.add(lm);
        continue;
      }
      final p = i < prev.length ? prev[i] : lm;
      if (!_finite(p)) {
        next.add(lm);
        continue;
      }
      next.add(Landmark(alpha * lm.x + (1 - alpha) * p.x, alpha * lm.y + (1 - alpha) * p.y,
          alpha * lm.z + (1 - alpha) * p.z, lm.visibility));
    }
    out.add(next);
    prev = next;
  }
  return out;
}

/// Positions of the values [smoothSeries] keeps (within 2.5 standard deviations), so
/// timestamps can be filtered the same way and stay paired with the smoothed scores.
List<int> inlierIndices(List<double> values) {
  final all = [for (var i = 0; i < values.length; i++) i];
  if (values.length < 3) return all;
  final mean = values.reduce((a, b) => a + b) / values.length;
  final variance = values.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) / values.length;
  final std = math.sqrt(variance);
  if (std <= 0) return all;
  final kept = [for (final i in all) if ((values[i] - mean).abs() <= outlierStdMultiplier * std) i];
  return kept.isEmpty ? all : kept;
}

/// Outlier rejection then EMA (alpha 0.3) over a score series.
List<double> smoothSeries(List<double> values) {
  if (values.length < 3) return List.of(values);
  final cleaned = [for (final i in inlierIndices(values)) values[i]];
  var ema = cleaned.first;
  return [
    for (final v in cleaned) ema = emaAlpha * v + (1 - emaAlpha) * ema,
  ];
}
