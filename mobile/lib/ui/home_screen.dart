import 'package:material_ui/material_ui.dart';

import '../data/session_record.dart';
import '../engine/analyzers/registry.dart';
import 'history_screen.dart';
import 'services.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'training_screen.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  final AppServices services;
  const HomeScreen({super.key, required this.services});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String? skill;
  List<SessionRecord> recent = [];

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    final all = await s.history.list();
    if (mounted) setState(() => recent = all.take(3).toList());
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    await _loadRecent();
  }

  @override
  Widget build(BuildContext context) {
    final profile = s.profile.value;
    final sport = sportInfo(profile.sport);
    final skills = analyzerFor(profile.sport).skills;
    final chosen = skills.contains(skill) ? skill! : skills.first;
    return Scaffold(
      appBar: AppBar(
        title: const Text('PocketCoach', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(tooltip: 'History', icon: const Icon(Icons.history), onPressed: () => _open(HistoryScreen(services: s))),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => _open(SettingsScreen(services: s)),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Row(children: [
            Text(sport.icon, style: const TextStyle(fontSize: 40)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(sport.name, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                Text('${_cap(profile.level)} · ${_cap(profile.hand)}-handed', style: const TextStyle(color: PC.muted)),
              ]),
            ),
          ]),
          const SizedBox(height: 24),
          const Label('Choose a skill'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in skills)
              ChoiceChip(
                label: Text(k),
                selected: k == chosen,
                onSelected: (_) => setState(() => skill = k),
                selectedColor: PC.signal.withValues(alpha: 0.25),
              ),
          ]),
          const SizedBox(height: 24),
          FilledButton.icon(
            icon: const Icon(Icons.videocam),
            label: const Text('Start training'),
            onPressed: () => _open(TrainingScreen(
              services: s,
              sport: profile.sport,
              skill: chosen,
              level: profile.level,
              hand: profile.hand,
            )),
          ),
          const SizedBox(height: 28),
          if (recent.isNotEmpty) ...[
            const Label('Recent sessions'),
            for (final r in recent) SessionTile(services: s, record: r, onChanged: _loadRecent),
          ],
        ]),
      ),
    );
  }
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
