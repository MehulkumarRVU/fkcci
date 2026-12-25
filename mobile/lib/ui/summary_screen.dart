import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../coach/providers.dart';
import '../data/key_store.dart';
import '../data/session_record.dart';
import '../engine/analyzers/registry.dart';
import 'services.dart';
import 'theme.dart';
import 'training_screen.dart';
import 'widgets.dart';

class SummaryScreen extends StatefulWidget {
  final AppServices services;
  final SessionRecord record;

  /// A demo session's summary: real analyzer output for the recorded clip, never saved.
  final bool demo;
  const SummaryScreen({
    super.key,
    required this.services,
    required this.record,
    this.demo = false,
  });

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  SavedKey? key;
  bool loadingKey = true, asking = false, _scrolled = false;
  String? aiError;

  SessionRecord get r => widget.record;

  @override
  void initState() {
    super.initState();
    widget.services.keys.read().then((k) {
      if (mounted) {
        setState(() {
          key = k;
          loadingKey = false;
        });
      }
    });
  }

  Future<void> _askCoach() async {
    final k = key;
    if (k == null) return;
    final provider = Provider.byName(k.provider);
    final settings = widget.services.settings;
    // Nothing leaves the phone with the on-phone model, so there is nothing to consent to.
    if (!settings.aiConsentShown && provider != Provider.onDevice) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('AI coaching tips'),
          content: Text(
            provider.needsKey
                ? 'This sends your session numbers (no video) to ${provider.label} using your key.'
                : 'This sends your session numbers (no video) to Ollama on your computer at ${k.address}.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      await settings.setAiConsentShown();
      if (!mounted) return;
    }
    setState(() {
      asking = true;
      aiError = null;
    });
    final reply = await widget.services.coach.tips(
      r,
      provider,
      k.model,
      k.key,
      address: k.address,
    );
    String? saveError;
    if (reply.error == null) {
      r.aiTips = reply.tips;
      // The answer can take a while: a session deleted meanwhile must stay deleted.
      if (!widget.demo) {
        try {
          await widget.services.history.updateIfExists(r);
        } catch (_) {
          saveError = "These tips couldn't be saved to History. Check the free space on your phone.";
        }
      }
    }
    if (mounted) {
      setState(() {
        asking = false;
        aiError = reply.error ?? saveError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final res = r.result;
    final sport = sportInfo(r.sport);
    final issues = r.topIssues(3);
    final d = r.duration;
    return Scaffold(
      extendBodyBehindAppBar: true,
      // Transparent over the photo; an ink bar once content scrolls under it.
      appBar: AppBar(
        title: const Text('Session summary'),
        scrolledUnderElevation: 0,
        backgroundColor: _scrolled ? PC.bar : Colors.transparent,
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          final s = n.metrics.pixels > 200;
          if (s != _scrolled) setState(() => _scrolled = s);
          return false;
        },
        child: SafeArea(
          top: false,
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              SizedBox(
                height: _heroHeight(context),
                child: PhotoPanel(
                  asset: sport.photo,
                  radius: 0,
                  fadeFrom: 0.35,
                  photoAlignment: const Alignment(0, -0.4),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Already large: grows with the system text size up to 1.3x only.
                        MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.3,
                          child: FitText(
                            r.skill.toUpperCase(),
                            style: display(TS.displayM),
                            minSize: TS.displayS,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${widget.demo ? 'Demo, not saved · ' : ''}${sport.name} · ${d.inMinutes} min ${d.inSeconds % 60} s · ${res.frameCount} frames analysed',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: PC.frost,
                            fontSize: TS.caption,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Readable(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!res.isReliable)
                        const _Panel(
                          child: Row(
                            children: [
                              Icon(
                                Icons.visibility_off_rounded,
                                color: PC.warn,
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Not enough clear frames to score this session. Make sure your whole body is in view.',
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        _Panel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Wraps to a second line at large text sizes instead of overflowing.
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.end,
                                spacing: 16,
                                runSpacing: 12,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      // The one authored motion: the score counts up once (instant with Remove animations).
                                      Flexible(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.bottomLeft,
                                          child: TweenAnimationBuilder<double>(
                                            tween: Tween(
                                              begin: 0,
                                              end: res.overallScore ?? 0,
                                            ),
                                            duration: reduceMotion(context)
                                                ? Duration.zero
                                                : const Duration(
                                                    milliseconds: 900,
                                                  ),
                                            curve: Curves.easeOutExpo,
                                            builder: (_, v, _) => Text(
                                              res.overallScore == null
                                                  ? '–'
                                                  : v.round().toString(),
                                              semanticsLabel:
                                                  res.overallScore == null
                                                  ? 'Not scored'
                                                  : 'Overall ${res.overallScore!.round()}',
                                              style: numerals(
                                                TS.statXL,
                                                color: scoreColor(
                                                  res.overallScore,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      const Flexible(
                                        child: Padding(
                                          padding: EdgeInsets.only(bottom: 10),
                                          child: Text(
                                            'Overall\nout of 100',
                                            style: TextStyle(
                                              color: PC.haze,
                                              fontSize: TS.caption,
                                              height: 1.3,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  for (final e in res.counters.entries)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            '${e.value}',
                                            style: numerals(TS.statS),
                                          ),
                                          Text(
                                            e.key == 'combination_count'
                                                ? 'Combinations'
                                                : 'Reps',
                                            style: const TextStyle(
                                              color: PC.haze,
                                              fontSize: TS.label,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              MetricBar('Technique', res.techniqueAccuracy),
                              const SizedBox(height: 16),
                              MetricBar('Balance', res.balanceScore),
                            ],
                          ),
                        ),
                      const SectionTitle('What to work on'),
                      if (issues.isEmpty)
                        const _Panel(
                          child: Row(
                            children: [
                              Icon(Icons.check_circle_rounded, color: PC.good),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text('No recurring issues. Nice work.'),
                              ),
                            ],
                          ),
                        ),
                      for (final e in issues)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 16,
                                  backgroundColor: cueColor(e.key),
                                  child: Icon(
                                    cueIcon(e.key),
                                    size: 18,
                                    color: PC.ink,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    cueText(e.key),
                                    style: const TextStyle(
                                      fontSize: TS.bodyLarge,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${e.value}×',
                                  style: numerals(
                                    TS.statXXS,
                                    color: cueColor(e.key),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (widget.demo) ...[
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          icon: const Icon(Icons.videocam_rounded),
                          label: const Text('Try it with your camera'),
                          onPressed: () {
                            final p = widget.services.profile.value;
                            Navigator.of(context).pushReplacement(
                              MaterialPageRoute(
                                builder: (_) => TrainingScreen(
                                  services: widget.services,
                                  sport: r.sport,
                                  skill: r.skill,
                                  level: p.level,
                                  hand: p.hand,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                      const SectionTitle('AI coach'),
                      ..._coach(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Tall enough for the app bar, a two-line title and the caption at any text size;
  /// at least the photo's natural share of the screen.
  double _heroHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final top = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final content =
        2 * TS.displayM * 0.95 * math.min(scale, 1.3) +
        6 +
        3 * TS.caption * 1.45 * scale +
        18 +
        8;
    return math.max(
      math.min(300, MediaQuery.sizeOf(context).height * 0.5),
      top + content,
    );
  }

  List<Widget> _coach() {
    if (r.aiTips != null) {
      return [
        for (final t in r.aiTips!) Tip(Icons.lightbulb_outline_rounded, t, ''),
      ];
    }
    if (loadingKey) return const [SizedBox.shrink()];
    if (key == null) {
      return const [
        Text(
          'Turn on the AI coach in Settings (on this phone, or with a key) to get written tips for each session.',
          style: TextStyle(color: PC.haze),
        ),
      ];
    }
    return [
      if (aiError != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(aiError!, style: const TextStyle(color: PC.bad)),
        ),
      FilledButton.icon(
        onPressed: asking ? null : _askCoach,
        icon: asking
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.auto_awesome_rounded),
        label: const Text('Get AI coaching tips'),
      ),
    ];
  }
}

class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({required this.child});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: PC.panel,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: PC.hairline),
    ),
    child: child,
  );
}
