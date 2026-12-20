// Port of backend/app/pose_engine/shared/skill_profiles.py.

class ToleranceProfile {
  final double rangeMultiplier, penaltyMultiplier;
  const ToleranceProfile(this.rangeMultiplier, this.penaltyMultiplier);
}

const Map<String, ToleranceProfile> profiles = {
  'beginner': ToleranceProfile(1.4, 1.4),
  'intermediate': ToleranceProfile(1.0, 1.0),
  'advanced': ToleranceProfile(0.7, 0.7),
};

const List<String> skillLevels = ['beginner', 'intermediate', 'advanced'];

ToleranceProfile profileFor(String? level) => profiles[(level ?? '').toLowerCase()] ?? profiles['beginner']!;

(double, double) widenRange(double low, double high, String? level) {
  final p = profileFor(level);
  final center = (low + high) / 2.0;
  final half = (high - low) / 2.0 * p.rangeMultiplier;
  return (center - half, center + half);
}

double effectiveMin(double threshold, String? level) {
  final p = profileFor(level);
  return p.rangeMultiplier != 0 ? threshold / p.rangeMultiplier : threshold;
}

double effectiveMax(double threshold, String? level) => threshold * profileFor(level).rangeMultiplier;

double scalePenalty(double penalty, String? level) {
  final p = profileFor(level);
  return p.penaltyMultiplier != 0 ? penalty / p.penaltyMultiplier : penalty;
}
