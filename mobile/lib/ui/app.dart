import 'package:material_ui/material_ui.dart';

import '../data/profile.dart';
import 'home_screen.dart';
import 'onboarding_screen.dart';
import 'services.dart';
import 'theme.dart';

class PocketCoachApp extends StatelessWidget {
  final AppServices services;
  const PocketCoachApp({super.key, required this.services});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PocketCoach',
      debugShowCheckedModeBanner: false,
      theme: pocketCoachTheme(),
      home: ValueListenableBuilder<Profile>(
        valueListenable: services.profile,
        builder: (context, profile, _) => profile.onboarded
            ? HomeScreen(services: services)
            : OnboardingScreen(services: services),
      ),
    );
  }
}
