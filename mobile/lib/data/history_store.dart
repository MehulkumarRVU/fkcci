import 'dart:convert';
import 'dart:io';

import 'session_record.dart';

/// Session history: one JSON file per session in [dir], newest first, latest [cap] kept.
class HistoryStore {
  final Directory dir;
  final int cap;
  HistoryStore(this.dir, {this.cap = 500});

  File _file(String id) => File('${dir.path}/$id.json');

  Future<void> save(SessionRecord r) async {
    await dir.create(recursive: true);
    final tmp = File('${dir.path}/.${r.id}.tmp');
    await tmp.writeAsString(jsonEncode(r.toJson()));
    await tmp.rename(_file(r.id).path); // atomic: a crash never leaves half a file
    await _trim();
  }

  /// All readable sessions, newest first. Unreadable or old-format files are skipped.
  Future<List<SessionRecord>> list() async {
    if (!await dir.exists()) return [];
    final out = <SessionRecord>[];
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        if (j['version'] != 1) continue;
        out.add(SessionRecord.fromJson(j));
      } catch (_) {
        continue;
      }
    }
    out.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return out;
  }

  Future<void> _trim() async {
    // Cheap count first; only read sessions when there are more than [cap] files.
    final files = await dir.list().where((f) => f is File && f.path.endsWith('.json')).length;
    if (files <= cap) return;
    final all = await list();
    for (final r in all.skip(cap)) {
      await delete(r.id);
    }
  }

  Future<void> delete(String id) async {
    final f = _file(id);
    if (await f.exists()) await f.delete();
  }

  Future<void> deleteAll() async {
    if (!await dir.exists()) return;
    await for (final f in dir.list()) {
      if (f is File) await f.delete();
    }
  }
}
