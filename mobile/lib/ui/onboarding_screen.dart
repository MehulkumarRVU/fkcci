import 'package:material_ui/material_ui.dart';

import '../data/profile.dart';
import '../engine/analyzers/registry.dart';
import 'athlete_3d.dart';
import 'services.dart';
import 'theme.dart';
import 'widgets.dart';

/// Three steps: sport, then level and hand, then where to put the phone.
/// A 3D athlete stands behind the first two steps and takes the pose of the chosen sport; the
/// last step shows a photo of a phone set up at home.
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
    final still = reduceMotion(context);
    final pages = [_sport(), _levelHand(), _placement()];
    // System Back steps back through onboarding instead of leaving the app.
    return PopScope(
      canPop: step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => step--);
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: still
                  ? Duration.zero
                  : const Duration(milliseconds: 420),
              child: step < 2
                  ? const AmbientBackdrop(key: ValueKey('light'), child: SizedBox.shrink())
                  : const _Backdrop(key: ValueKey('photo'), asset: 'assets/photos/placement.jpg'),
            ),
            if (step < 2) _athlete(still),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'PocketCoach',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: TS.titleLarge,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        _StepCount(step: step, of: 3),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: still
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        switchInCurve: Curves.easeOutCubic,
                        child: KeyedSubtree(
                          key: ValueKey(step),
                          child: pages[step],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Back on the leading edge, the primary action pinned to the trailing edge on
                    // every step. At very large text the two stack (primary on top) instead of shrinking.
                    OverflowBar(
                      alignment: MainAxisAlignment.spaceBetween,
                      overflowAlignment: OverflowBarAlignment.end,
                      overflowDirection: VerticalDirection.up,
                      overflowSpacing: 8,
                      children: [
                        if (step > 0)
                          TextButton(onPressed: () => setState(() => step--), child: const Text('Back'))
                        else
                          const SizedBox.shrink(),
                        FilledButton.icon(
                          onPressed: step < 2 ? () => setState(() => step++) : _finish,
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                          label: Text(step < 2 ? 'Next' : 'Start'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Small above the heading on step one, large above the choices on step two.
  Widget _athlete(bool still) => LayoutBuilder(
    builder: (context, c) {
      final tall = c.maxHeight > 560;
      final box = switch ((tall, step)) {
        (true, 0) => Rect.fromLTWH(c.maxWidth * .34, c.maxHeight * .05, c.maxWidth * .5, c.maxHeight * .185),
        (true, _) => Rect.fromLTWH(0, c.maxHeight * .1, c.maxWidth, c.maxHeight * .44),
        (false, _) => Rect.fromLTWH(c.maxWidth * .55, c.maxHeight * .1, c.maxWidth * .45, c.maxHeight * .8),
      };
      return Stack(
        children: [
          AnimatedPositioned.fromRect(
            duration: still ? Duration.zero : const Duration(milliseconds: 700),
            curve: Curves.easeInOutCubic,
            rect: box,
            child: IgnorePointer(
              child: ParticleAthlete(sport: p.sport, mirrored: p.hand == 'left'),
            ),
          ),
        ],
      );
    },
  );

  Future<void> _finish() =>
      widget.services.updateProfile(p.copyWith(onboarded: true));

  /// Content pinned to the bottom of the space, scrolling when the screen is short (landscape).
  Widget _bottom(List<Widget> children) => LayoutBuilder(
    builder: (context, c) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: c.maxHeight),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    ),
  );

  Widget _sport() => LayoutBuilder(
    builder: (context, c) {
      final columns = c.maxWidth > 900 ? 4 : (c.maxWidth > 560 ? 3 : 2);
      return CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(
                top: c.maxHeight > 560 ? c.maxHeight * .2 : 8,
                bottom: 18,
              ),
              child: const Heading(
                'Pick your sport',
                'Live technique feedback from your camera. You can change it any time.',
              ),
            ),
          ),
          SliverGrid.count(
            crossAxisCount: columns,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.1,
            children: [
              for (final s in activeSports)
                SportCard(
                  sport: s,
                  selected: p.sport == s.key,
                  onTap: () => setState(() => p = p.copyWith(sport: s.key)),
                ),
            ],
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 8)),
        ],
      );
    },
  );

  Widget _levelHand() => _bottom([
    const Heading(
      'About you',
      'This sets how strict the feedback is and which arm leads.',
    ),
    const SizedBox(height: 24),
    const Label('Level'),
    Choice(
      label: 'Level',
      options: const {
        'beginner': 'Beginner',
        'intermediate': 'Intermediate',
        'advanced': 'Advanced',
      },
      value: p.level,
      onChanged: (v) => setState(() => p = p.copyWith(level: v)),
    ),
    const SizedBox(height: 20),
    const Label('Dominant hand'),
    Choice(
      label: 'Dominant hand',
      options: const {'right': 'Right', 'left': 'Left'},
      value: p.hand,
      onChanged: (v) => setState(() => p = p.copyWith(hand: v)),
    ),
  ]);

  Widget _placement() => _bottom(const [
    Heading('Set up your phone', 'Good placement makes the feedback accurate.'),
    SizedBox(height: 22),
    Tip(
      Icons.accessibility_new_rounded,
      'Whole body in view',
      'Head to feet, with a little space around you.',
    ),
    Tip(
      Icons.straighten_rounded,
      'About 2–3 m away',
      'Lean the phone on something steady at waist height.',
    ),
    Tip(
      Icons.wb_sunny_rounded,
      'Good light',
      'Face the light; avoid a bright window behind you.',
    ),
    Tip(
      Icons.lock_outline_rounded,
      'Stays on your phone',
      'Video is never uploaded. Everything runs on the device.',
    ),
  ]);
}

/// Photo behind the last step, fading into ink where the tips are.
class _Backdrop extends StatelessWidget {
  final String asset;
  const _Backdrop({super.key, required this.asset});
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: PC.ink),
      Photo(asset, alignment: Alignment.topCenter),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.22, 0.42, 1],
            colors: [
              PC.ink.withValues(alpha: 0.55),
              PC.ink.withValues(alpha: 0.1),
              PC.ink.withValues(alpha: 0.92),
              PC.ink,
            ],
          ),
        ),
      ),
    ],
  );
}

class _StepCount extends StatelessWidget {
  final int step, of;
  const _StepCount({required this.step, required this.of});
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step ${step + 1} of $of',
    excludeSemantics: true,
    child: SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CircularProgressIndicator(
            value: (step + 1) / of,
            strokeWidth: 2.5,
            backgroundColor: PC.glassStroke,
            color: PC.ice,
          ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${step + 1}',
                  style: const TextStyle(
                    fontSize: TS.bodyLarge,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextSpan(
                  text: '/$of',
                  style: const TextStyle(fontSize: TS.label, color: PC.haze),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Photo card for a sport: the person doing it, the name on the dark end, a check when chosen.
class SportCard extends StatelessWidget {
  final SportInfo sport;
  final bool selected;
  final VoidCallback onTap;
  final double nameSize;
  const SportCard({
    super.key,
    required this.sport,
    required this.selected,
    required this.onTap,
    this.nameSize = TS.displayS,
  });
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: sport.name,
    excludeSemantics: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: AnimatedContainer(
          duration: reduceMotion(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: selected ? PC.ice : PC.hairline,
              width: selected ? 2 : 1,
            ),
          ),
          padding: const EdgeInsets.all(2),
          child: PhotoPanel(
            asset: sport.photo,
            radius: 21,
            fadeFrom: 0.45,
            child: Stack(
              children: [
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 12,
                  child: FitText(sport.name.toUpperCase(), style: display(nameSize), minSize: 12),
                ),
                if (selected)
                  const Positioned(
                    top: 10,
                    right: 10,
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: PC.ice,
                      child: Icon(Icons.check_rounded, size: 18, color: PC.ink),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
