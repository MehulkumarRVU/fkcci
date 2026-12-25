import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'session_record.dart';

/// Session history: one JSON file per session in [dir], newest first, latest [cap] kept.
class HistoryStore {
  final Directory dir;
  final int cap;
  HistoryStore(this.dir, {this.cap = 500});

  File _file(String id) => File('${dir.path}/$id.json');

  /// Sessions read once, then kept in memory and updated on save and delete, so opening Home
  /// or History doesn't re-read and re-decode up to [cap] files on the UI isolate each time.
  List<SessionRecord>? _cache;

  /// Counts changes, so a first read that ran alongside one isn't kept as the truth.
  int _changes = 0;

  /// Saves, updates and deletes run one after another, so an update can't put back a file
  /// that a delete is removing.
  Future<void> _last = Future.value();
  Future<T> _serial<T>(Future<T> Function() change) {
    final next = _last.then((_) => change());
    _last = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> save(SessionRecord r) => _serial(() => _save(r));

  /// Saves [r] only if it is still in history. False when it was deleted.
  Future<bool> updateIfExists(SessionRecord r) => _serial(() async {
    if (!await _file(r.id).exists()) return false;
    await _save(r);
    return true;
  });

  Future<void> _save(SessionRecord r) async {
    await dir.create(recursive: true);
    final tmp = File('${dir.path}/.${r.id}.tmp');
    await tmp.writeAsString(jsonEncode(r.toJson()));
    await tmp.rename(_file(r.id).path); // atomic: a crash never leaves half a file
    _changes++;
    final c = _cache;
    if (c != null) {
      c
        ..removeWhere((x) => x.id == r.id)
        ..add(r)
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    }
    await _trim();
  }

  /// All readable sessions, newest first. Unreadable or old-format files are skipped.
  Future<List<SessionRecord>> list() async {
    while (_cache == null) {
      final before = _changes;
      final dir = this.dir; // the isolate must not capture the store itself
      final read = await Isolate.run<List<SessionRecord>>(() => _readAll(dir));
      if (_changes == before) _cache ??= read;
    }
    return List.of(_cache!);
  }

  static Future<List<SessionRecord>> _readAll(Directory dir) async {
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
      await _delete(r.id);
    }
  }

  Future<void> delete(String id) => _serial(() => _delete(id));

  Future<void> _delete(String id) async {
    final f = _file(id);
    if (await f.exists()) await f.delete();
    _changes++;
    _cache?.removeWhere((x) => x.id == id);
  }

  Future<void> deleteAll() => _serial(() async {
    if (await dir.exists()) {
      await for (final f in dir.list()) {
        if (f is File) await f.delete();
      }
    }
    _changes++;
    _cache = [];
  });
}
