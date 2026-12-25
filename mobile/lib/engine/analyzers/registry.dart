// The 9 active categories (backend/app/sports_registry.py) and their analyzers
// (backend/app/pose_engine/analyzer_factory.py).
import 'badminton.dart';
import 'base.dart';
import 'boxing.dart';
import 'fitness.dart';
import 'gym.dart';
import 'table_tennis.dart';

class SportInfo {
  final String key, name, icon;
  const SportInfo(this.key, this.name, this.icon);

  /// Photo of a real person doing this sport (bundled; see assets/photos/CREDITS.md).
  String get photo => 'assets/photos/$key.jpg';
}

const List<SportInfo> activeSports = [
  SportInfo('boxing', 'Boxing', '🥊'),
  SportInfo('table_tennis', 'Table Tennis', '🏓'),
  SportInfo('gym', 'Gym', '🏋️'),
  SportInfo('badminton', 'Badminton', '🏸'),
  SportInfo('stretching', 'Stretching', '🤸'),
  SportInfo('mobility_training', 'Mobility Training', '🦴'),
  SportInfo('rehabilitation', 'Rehabilitation', '🩺'),
  SportInfo('home_workouts', 'Home Workouts', '🏠'),
  SportInfo('calisthenics', 'Calisthenics', '💪'),
];

SportInfo sportInfo(String key) => activeSports.firstWhere((s) => s.key == key, orElse: () => activeSports.first);

Analyzer analyzerFor(String sport) => switch (sport) {
      'boxing' => const BoxingAnalyzer(),
      'table_tennis' => const TableTennisAnalyzer(),
      'badminton' => const BadmintonAnalyzer(),
      'gym' => const GymAnalyzer(),
      'stretching' || 'mobility_training' || 'rehabilitation' || 'home_workouts' || 'calisthenics' => FitnessAnalyzer(sport),
      _ => throw ArgumentError('Unsupported sport: $sport'),
    };
