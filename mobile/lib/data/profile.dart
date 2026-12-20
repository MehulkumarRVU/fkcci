/// What onboarding asks: only what the rules use (no name, age or email).
class Profile {
  final String sport, level, hand;
  final bool onboarded;
  const Profile({this.sport = 'boxing', this.level = 'beginner', this.hand = 'right', this.onboarded = false});

  Profile copyWith({String? sport, String? level, String? hand, bool? onboarded}) => Profile(
        sport: sport ?? this.sport,
        level: level ?? this.level,
        hand: hand ?? this.hand,
        onboarded: onboarded ?? this.onboarded,
      );

  @override
  bool operator ==(Object other) =>
      other is Profile && other.sport == sport && other.level == level && other.hand == hand && other.onboarded == onboarded;

  @override
  int get hashCode => Object.hash(sport, level, hand, onboarded);
}
