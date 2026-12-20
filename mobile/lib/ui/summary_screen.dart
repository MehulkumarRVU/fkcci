import 'package:material_ui/material_ui.dart';

import '../coach/providers.dart';
import '../data/key_store.dart';
import '../data/session_record.dart';
import '../engine/analyzers/registry.dart';
import 'services.dart';
import 'theme.dart';
import 'widgets.dart';

class SummaryScreen extends StatefulWidget {
  final AppServices services;
  final SessionRecord record;
  const SummaryScreen({super.key, required this.services, required this.record});

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  SavedKey? key;
  bool loadingKey = true, asking = false;
  String? aiError;

  SessionRecord get r => widget.record;

  @override
  void initState() {
    super.initState();
    widget.services.keys.read().then((k) {
      if (mounted) setState(() { key = k; loadingKey = false; });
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
          content: Text(provider.needsKey
              ? 'This sends your session numbers (no video) to ${provider.label} using your key.'
              : 'This sends your session numbers (no video) to Ollama on your computer at ${k.address}.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue')),
          ],
        ),
      );
      if (ok != true) return;
      await settings.setAiConsentShown();
    }
    setState(() { asking = true; aiError = null; });
    final reply = await widget.services.coach.tips(r, provider, k.model, k.key, address: k.address);
    if (reply.error == null) {
      r.aiTips = reply.tips;
      await widget.services.history.save(r);
    }
    if (mounted) setState(() { asking = false; aiError = reply.error; });
  }

  @override
  Widget build(BuildContext context) {
    final res = r.result;
    final sport = sportInfo(r.sport);
    final issues = r.topIssues(3);
    final d = r.duration;
    return Scaffold(
      appBar: AppBar(title: const Text('Session summary')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Text('${sport.icon}  ${r.skill}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          Text('${d.inMinutes} min ${d.inSeconds % 60} s · ${res.frameCount} frames analysed',
              style: const TextStyle(color: PC.muted)),
          const SizedBox(height: 20),
          if (!res.isReliable)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('Not enough clear frames to score this session. Make sure your whole body is in view.'),
              ),
            )
          else
            Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              ScoreRing('Overall', res.overallScore),
              ScoreRing('Technique', res.techniqueAccuracy),
              ScoreRing('Balance', res.balanceScore),
            ]),
          if (res.counters.isNotEmpty) ...[
            const SizedBox(height: 16),
            for (final e in res.counters.entries)
              Text('${e.key == 'combination_count' ? 'Combinations' : 'Reps'}: ${e.value}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 24),
          const Label('What to work on'),
          if (issues.isEmpty) const Text('No recurring issues. Nice work.'),
          for (final e in issues)
            Card(
              child: ListTile(
                title: Text(e.key),
                trailing: Text('${e.value}×', style: TextStyle(color: cueColor(e.key), fontWeight: FontWeight.w700)),
              ),
            ),
          const SizedBox(height: 24),
          const Label('AI coach'),
          ..._coach(),
        ]),
      ),
    );
  }

  List<Widget> _coach() {
    if (r.aiTips != null) {
      return [for (final t in r.aiTips!) Tip(Icons.lightbulb_outline, t, '')];
    }
    if (loadingKey) return const [SizedBox.shrink()];
    if (key == null) {
      return const [
        Text('Turn on the AI coach in Settings (on this phone, or with a key) to get written tips for each session.', style: TextStyle(color: PC.muted)),
      ];
    }
    return [
      if (aiError != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(aiError!, style: const TextStyle(color: PC.bad))),
      FilledButton.icon(
        onPressed: asking ? null : _askCoach,
        icon: asking ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome),
        label: const Text('Get AI coaching tips'),
      ),
    ];
  }
}
