import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';

import '../data/session_record.dart';
import '../engine/analyzers/registry.dart';
import 'services.dart';
import 'summary_screen.dart';
import 'theme.dart';
import 'widgets.dart';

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
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'No sessions yet. Finished sessions are saved here, on this phone.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: PC.haze),
                ),
              ),
            )
          : Readable(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: list.length,
                itemBuilder: (_, i) => SessionTile(
                  services: widget.services,
                  record: list[i],
                  onChanged: _load,
                ),
              ),
            ),
    );
  }
}

class SessionTile extends StatelessWidget {
  final AppServices services;
  final SessionRecord record;
  final VoidCallback onChanged;
  const SessionTile({
    super.key,
    required this.services,
    required this.record,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final s = record.result.overallScore;
    final when = record.startedAt;
    final date =
        '${when.day}/${when.month}/${when.year} ${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}';
    return Semantics(
      // TalkBack can't swipe-to-dismiss, so delete is also a named action.
      customSemanticsActions: {
        CustomSemanticsAction(label: 'Delete session'): () => _delete(context),
      },
      child: Dismissible(
        key: ValueKey(record.id),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          decoration: BoxDecoration(
            color: PC.bad,
            borderRadius: BorderRadius.circular(22),
          ),
          margin: const EdgeInsets.only(bottom: 10),
          child: const Icon(Icons.delete_outline_rounded, color: PC.ink),
        ),
        onDismissed: (_) => _delete(context),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      SummaryScreen(services: services, record: record),
                ),
              );
              onChanged();
            },
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      width: 60,
                      height: 60,
                      child: Photo(sportInfo(record.sport).photo),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          record.skill,
                          style: const TextStyle(
                            fontSize: TS.bodyLarge,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${sportInfo(record.sport).name} · $date',
                          style: const TextStyle(
                            color: PC.mist,
                            fontSize: TS.caption,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      s == null ? '–' : s.round().toString(),
                      style: numerals(TS.statXS, color: scoreColor(s)),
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

  /// Deletes now, with an Undo that puts the session back.
  Future<void> _delete(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await services.history.delete(record.id);
    onChanged();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted ${record.skill}'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              await services.history.save(record);
              onChanged();
            },
          ),
        ),
      );
  }
}
