import 'package:material_ui/material_ui.dart';

import '../data/profile.dart';
import '../engine/analyzers/registry.dart';
import 'services.dart';
import 'theme.dart';
import 'widgets.dart';

/// Three steps: sport, then level and hand, then where to put the phone.
class OnboardingScreen extends StatefulWidget {
  final AppServices services;
  const OnboardingScreen({super.key, required this.services});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int step = 0;
  late Profile p = widget.services.settings.profile;

  @override
  Widget build(BuildContext context) {
    final pages = [_sport(), _levelHand(), _placement()];
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                for (var i = 0; i < 3; i++)
                  Expanded(
                    child: Container(
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: i <= step ? PC.signal : PC.surface,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: 24),
              Expanded(child: pages[step]),
              Row(children: [
                if (step > 0)
                  TextButton(onPressed: () => setState(() => step--), child: const Text('Back')),
                const Spacer(),
                SizedBox(
                  width: 160,
                  child: FilledButton(
                    onPressed: step < 2 ? () => setState(() => step++) : _finish,
                    child: Text(step < 2 ? 'Next' : 'Start'),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _finish() => widget.services.updateProfile(p.copyWith(onboarded: true));

  Widget _sport() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Heading('Pick your sport', 'You can change it any time in Settings.'),
        const SizedBox(height: 16),
        Expanded(
          child: GridView.count(
            crossAxisCount: 3,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            children: [
              for (final s in activeSports)
                SelectTile(
                  selected: p.sport == s.key,
                  onTap: () => setState(() => p = p.copyWith(sport: s.key)),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(s.icon, style: const TextStyle(fontSize: 30)),
                    const SizedBox(height: 6),
                    Text(s.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
                  ]),
                ),
            ],
          ),
        ),
      ]);

  Widget _levelHand() => ListView(children: [
        const Heading('About you', 'This sets how strict the feedback is and which arm leads.'),
        const SizedBox(height: 20),
        const Label('Level'),
        Choice(
          options: const {'beginner': 'Beginner', 'intermediate': 'Intermediate', 'advanced': 'Advanced'},
          value: p.level,
          onChanged: (v) => setState(() => p = p.copyWith(level: v)),
        ),
        const SizedBox(height: 20),
        const Label('Dominant hand'),
        Choice(
          options: const {'right': 'Right', 'left': 'Left'},
          value: p.hand,
          onChanged: (v) => setState(() => p = p.copyWith(hand: v)),
        ),
      ]);

  Widget _placement() => ListView(children: const [
        Heading('Set up your phone', 'Good placement makes the feedback accurate.'),
        SizedBox(height: 20),
        Tip(Icons.accessibility_new, 'Whole body in view', 'Head to feet, with a little space around you.'),
        Tip(Icons.straighten, 'About 2–3 m away', 'Lean the phone on something steady at waist height.'),
        Tip(Icons.screen_rotation, 'Any orientation', 'Portrait or landscape, front or back camera all work.'),
        Tip(Icons.wb_sunny_outlined, 'Good light', 'Face the light; avoid a bright window behind you.'),
        Tip(Icons.lock_outline, 'Stays on your phone', 'Video is never uploaded. Everything runs on the device.'),
      ]);
}
