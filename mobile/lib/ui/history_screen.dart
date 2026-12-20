import 'package:material_ui/material_ui.dart';

import '../data/session_record.dart';
import '../engine/analyzers/registry.dart';
import 'services.dart';
import 'summary_screen.dart';
import 'theme.dart';

class HistoryScreen extends StatefulWidget {
  final AppServices services;
  const HistoryScreen({super.key, required this.services});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<SessionRecord>? items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await widget.services.history.list();
    if (mounted) setState(() => items = all);
  }

  @override
  Widget build(BuildContext context) {
    final list = items;
    return Scaffold(
      appBar: AppBar(title: const Text('History')),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : list.isEmpty
              ? const Center(child: Text('No sessions yet.', style: TextStyle(color: PC.muted)))
              : ListView(padding: const EdgeInsets.all(16), children: [
                  for (final r in list) SessionTile(services: widget.services, record: r, onChanged: _load),
                ]),
    );
  }
}

class SessionTile extends StatelessWidget {
  final AppServices services;
  final SessionRecord record;
  final VoidCallback onChanged;
  const SessionTile({super.key, required this.services, required this.record, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final s = record.result.overallScore;
    final when = record.startedAt;
    final date = '${when.day}/${when.month}/${when.year} ${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}';
    return Dismissible(
      key: ValueKey(record.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: PC.bad,
        child: const Icon(Icons.delete_outline),
      ),
      onDismissed: (_) async {
        await services.history.delete(record.id);
        onChanged();
      },
      child: Card(
        child: ListTile(
          leading: Text(sportInfo(record.sport).icon, style: const TextStyle(fontSize: 26)),
          title: Text(record.skill),
          subtitle: Text(date, style: const TextStyle(color: PC.muted)),
          trailing: Text(s == null ? '–' : s.round().toString(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => SummaryScreen(services: services, record: record)),
            );
            onChanged();
          },
        ),
      ),
    );
  }
}
