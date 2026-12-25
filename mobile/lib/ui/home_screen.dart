import 'package:material_ui/material_ui.dart';

import '../data/session_record.dart';
import '../engine/analyzers/registry.dart';
import 'history_screen.dart';
import 'onboarding_screen.dart' show SportCard;
import 'services.dart';
import 'theme.dart';
import 'training_screen.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  final AppServices services;
  final VoidCallback? onShowHistory;
  const HomeScreen({super.key, required this.services, this.onShowHistory});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String? skill;
  /// Null until history has loaded: show nothing rather than flash the empty state.
  List<SessionRecord>? recent;

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    final all = await s.history.list();
    if (mounted) setState(() => recent = all.take(7).toList());
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    await _loadRecent();
  }

  Future<void> _switchSport(String key) async {
    await s.updateProfile(s.profile.value.copyWith(sport: key));
    if (mounted) setState(() => skill = null);
  }

  Future<void> _pickSport() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (c) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (c, scroll) => GridView.count(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        crossAxisCount: MediaQuery.sizeOf(c).width > 560 ? 3 : 2,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.92,
        children: [
          for (final x in activeSports)
            SportCard(
              sport: x,
              selected: x.key == s.profile.value.sport,
              onTap: () {
                Navigator.pop(c);
                _switchSport(x.key);
              },
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final profile = s.profile.value;
    final sport = sportInfo(profile.sport);
    final skills = analyzerFor(profile.sport).skills;
    final chosen = skills.contains(skill) ? skill! : skills.first;
    final size = MediaQuery.sizeOf(context);
    // Portrait: a bit over half the screen. Landscape: most of the short side, so it never needs a scroll to reach Start.
    // Grows with the system text size so its content never clips.
    final grow =
        (MediaQuery.textScalerOf(context).scale(100) / 100 - 1).clamp(
          0.0,
          2.0,
        ) *
        220;
    final heroHeight =
        (size.width > size.height
            ? (size.height * 0.82).clamp(300.0, 480.0)
            : (size.height * 0.56).clamp(380.0, 560.0)) +
        grow;
    return Scaffold(
      appBar: AppBar(titleSpacing: 20, title: const Text('PocketCoach')),
      body: SafeArea(
        top: false,
        child: Readable(
          child: BackdropGroup(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                SizedBox(
                  height: heroHeight,
                  child: PhotoPanel(
                    asset: sport.photo,
                    fadeFrom: 0.3,
                    photoAlignment: const Alignment(0, -0.4),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          GlassPill(
                            onTap: _pickSport,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Flexible(
                                  child: Text(
                                    'Change sport',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(Icons.expand_more_rounded),
                              ],
                            ),
                          ),
                          const Spacer(),
                          FitText(sport.name.toUpperCase(), style: display(TS.displayL), minSize: TS.displayS),
                          const SizedBox(height: 6),
                          Text(
                            '${_cap(profile.level)} · ${_cap(profile.hand)}-handed',
                            style: const TextStyle(
                              color: PC.frost,
                              fontSize: TS.body,
                            ),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: 48,
                            // Bleeds to the card edge so pills scroll off it instead of clipping at the inset.
                            // Width from the real layout (the rail and Readable cap included): the card's
                            // inner width plus the 18 dp padding on each side.
                            child: LayoutBuilder(
                              builder: (context, c) => OverflowBox(
                                maxWidth: c.maxWidth + 36,
                                alignment: Alignment.centerLeft,
                                child: Transform.translate(
                                  offset: const Offset(-18, 0),
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                    ),
                                    itemCount: skills.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(width: 8),
                                    itemBuilder: (_, i) => GlassPill(
                                      selected: skills[i] == chosen,
                                      onTap: () =>
                                          setState(() => skill = skills[i]),
                                      child: Text(skills[i]),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              icon: const Icon(Icons.videocam_rounded),
                              label: const Text('Start training'),
                              onPressed: () => _open(
                                TrainingScreen(
                                  services: s,
                                  sport: profile.sport,
                                  skill: chosen,
                                  level: profile.level,
                                  hand: profile.hand,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (recent case final recent?) _ProgressCard(recent: recent) else const SizedBox(height: 88),
                if (recent?.isNotEmpty ?? false) ...[
                  SectionTitle(
                    'Recent sessions',
                    trailing: TextButton(
                      onPressed: widget.onShowHistory,
                      child: const Text('See all'),
                    ),
                  ),
                  for (final r in recent!.take(3))
                    SessionTile(services: s, record: r, onChanged: _loadRecent),
                ],
                const SectionTitle('Other sports'),
                SizedBox(
                  height: 176,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: activeSports.length - 1,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (_, i) {
                      final other = activeSports
                          .where((x) => x.key != profile.sport)
                          .elementAt(i);
                      return SizedBox(
                        width: 140,
                        child: SportCard(
                          sport: other,
                          selected: false,
                          nameSize: TS.displayXS,
                          onTap: () => _switchSport(other.key),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Last score in large tabular numerals, with the scores of up to seven recent sessions as bars.
class _ProgressCard extends StatelessWidget {
  final List<SessionRecord> recent;
  const _ProgressCard({required this.recent});
  @override
  Widget build(BuildContext context) {
    final scores = [for (final r in recent.reversed) r.result.overallScore];
    final last = recent.isEmpty ? null : recent.first.result.overallScore;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: PC.panel,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: PC.hairline),
      ),
      child: recent.isEmpty
          ? const Row(
              children: [
                Icon(Icons.insights_rounded, color: PC.ice),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Your scores show here after your first session.',
                    style: TextStyle(color: PC.haze),
                  ),
                ),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Last score',
                      style: TextStyle(
                        fontSize: TS.title,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${recent.length == 1 ? '1 session' : 'Last ${recent.length} sessions'} on this phone',
                      style: const TextStyle(
                        color: PC.mist,
                        fontSize: TS.label,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      last == null ? '–' : last.round().toString(),
                      style: numerals(TS.statL),
                    ),
                  ],
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: SizedBox(
                    height: 84,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // Always seven slots, so one session reads as one bar, not a slab.
                        for (var i = 0; i < 7; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                              ),
                              child: _bar(
                                i < 7 - scores.length
                                    ? null
                                    : scores[i - (7 - scores.length)],
                                filled: i >= 7 - scores.length,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

Widget _bar(double? v, {required bool filled}) => FractionallySizedBox(
  heightFactor: !filled || v == null ? 0.1 : (v / 100).clamp(0.1, 1.0),
  alignment: Alignment.bottomCenter,
  child: DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(8),
      color: filled ? null : PC.raised,
      gradient: filled
          ? const LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [PC.teal, PC.ice],
            )
          : null,
    ),
  ),
);

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
