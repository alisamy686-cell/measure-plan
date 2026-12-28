import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Offline storage: one JSON file per project in the app's documents folder.
///
/// Safety rules (TECHNICAL_AUDIT A1, A2, A6):
/// - writes for one project never overlap: a per-project queue keeps at most
///   one write running and one pending (the newest state wins);
/// - each write goes to a unique temp file (flushed), the previous file is
///   kept as `<id>.json.bak`, then the temp file is renamed into place;
/// - a file that cannot be read is replaced by its `.bak` if that is valid,
///   otherwise it is moved to `projects/_corrupt/` and reported;
/// - projects can be exported / imported as `.mplan` files.
class Storage {
  static const exportFormat = 'measureplan';
  static const backupFormat = 'measureplan-backup';

  /// Called when a save or load problem should be shown to the user.
  static void Function(String message)? onError;

  /// Names of files that could not be opened during the last [loadAll].
  static final List<String> quarantined = [];

  /// Names of projects restored from their `.bak` during the last [loadAll].
  static final List<String> recovered = [];

  static final Map<String, String> _pending = {}; // id -> newest JSON
  static final Map<String, Future<void>> _running = {}; // id -> writer loop

  /// Tests can point storage at a temporary folder.
  static Future<Directory> Function() baseDir = getApplicationDocumentsDirectory;
  static Future<Directory> Function() tempDir = getTemporaryDirectory;

  static Future<Directory> _dir([String? sub]) async {
    final base = await baseDir();
    final d = Directory('${base.path}/projects${sub == null ? '' : '/$sub'}');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  static Project? _tryParse(String text) {
    try {
      final j = jsonDecode(text);
      if (j is! Map) return null;
      final p = Project.fromJson(Map<String, dynamic>.from(j));
      return p;
    } catch (_) {
      return null;
    }
  }

  static Future<List<Project>> loadAll() async {
    await flushAll();
    quarantined.clear();
    recovered.clear();
    final d = await _dir();
    final out = <Project>[];
    await for (final f in d.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      Project? p;
      try {
        p = _tryParse(await f.readAsString());
      } catch (_) {}
      if (p == null) {
        final bak = File('${f.path}.bak');
        if (await bak.exists()) {
          try {
            p = _tryParse(await bak.readAsString());
          } catch (_) {}
        }
        final name = f.uri.pathSegments.last;
        final q = await _dir('_corrupt');
        final stamp = DateTime.now().millisecondsSinceEpoch;
        try {
          await f.rename('${q.path}/$name.$stamp');
        } catch (_) {}
        if (p != null) {
          recovered.add(p.name);
          await _write(p.id, jsonEncode(p.toJson()));
        } else {
          quarantined.add(name);
        }
      }
      if (p != null) {
        // Older schema: keep a one-time copy of the original file before the
        // next save rewrites it in the new format (ARCHITECTURE_PROPOSAL §3.3).
        if (p.loadedSchema < kSchemaVersion) {
          try {
            final b = await _dir('_backup');
            final copy = File('${b.path}/${p.id}.v${p.loadedSchema}.json');
            if (!await copy.exists() && await f.exists()) await f.copy(copy.path);
          } catch (_) {}
        }
        out.add(p);
      }
    }
    out.sort((a, b) => b.updated.compareTo(a.updated));
    return out;
  }

  /// Queues a save of [p]. Safe to call on every change: writes are serialised
  /// per project and coalesced (only the newest state is written).
  static Future<void> save(Project p) {
    p.updated = DateTime.now();
    _pending[p.id] = jsonEncode(p.toJson());
    return _running[p.id] ??= _drain(p.id);
  }

  static Future<void> _drain(String id) async {
    try {
      while (_pending.containsKey(id)) {
        final json = _pending.remove(id)!;
        try {
          await _write(id, json);
        } catch (e) {
          onError?.call('Could not save the project: $e');
        }
      }
    } finally {
      _running.remove(id);
    }
  }

  static Future<void> _write(String id, String json) async {
    final d = await _dir();
    final f = File('${d.path}/$id.json');
    final tmp = File('${f.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await tmp.writeAsString(json, flush: true);
    if (await f.exists()) {
      try {
        await f.copy('${f.path}.bak');
      } catch (_) {}
    }
    await tmp.rename(f.path);
  }

  /// Waits until every queued write has finished (call when the app pauses).
  static Future<void> flushAll() async {
    while (_running.isNotEmpty) {
      await Future.wait(_running.values.toList());
    }
  }

  static Future<void> delete(Project p) async {
    _pending.remove(p.id);
    await (_running[p.id] ?? Future.value());
    final d = await _dir();
    for (final path in ['${d.path}/${p.id}.json', '${d.path}/${p.id}.json.bak']) {
      final f = File(path);
      if (await f.exists()) await f.delete();
    }
  }

  // ------------------------------------------------------------ export/import

  static String safeName(String s) {
    final t = s.replaceAll(RegExp(r'[^A-Za-z0-9 _\-\u0600-\u06FF]'), '').trim();
    return t.isEmpty ? 'project' : t;
  }

  /// Writes one project as a `.mplan` file in the temp folder.
  static Future<File> exportProject(Project p) async {
    final dir = await tempDir();
    final f = File('${dir.path}/${safeName(p.name)}.mplan');
    await f.writeAsString(jsonEncode({
      'format': exportFormat,
      'exported': DateTime.now().toIso8601String(),
      'project': p.toJson(),
    }));
    return f;
  }

  /// Writes every project into one backup `.mplan` file.
  static Future<File> exportAll(List<Project> projects) async {
    final dir = await tempDir();
    final now = DateTime.now();
    final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final f = File('${dir.path}/MeasurePlan-backup-$stamp.mplan');
    await f.writeAsString(jsonEncode({
      'format': backupFormat,
      'exported': now.toIso8601String(),
      'projects': projects.map((p) => p.toJson()).toList(),
    }));
    return f;
  }

  /// Reads `.mplan` content (one project, a backup, or a raw project JSON).
  /// Throws [FormatException] when the content is not a project file.
  static List<Project> parseImport(String text) {
    final j = jsonDecode(text);
    if (j is! Map) throw const FormatException('Not a MeasurePlan file');
    final m = Map<String, dynamic>.from(j);
    List<dynamic> raw;
    if (m['format'] == backupFormat) {
      raw = (m['projects'] as List?) ?? [];
    } else if (m['format'] == exportFormat) {
      raw = [m['project']];
    } else if (m.containsKey('rooms')) {
      raw = [m];
    } else {
      throw const FormatException('Not a MeasurePlan file');
    }
    return raw.map((e) => Project.fromJson(Map<String, dynamic>.from(e as Map))).toList();
  }

  /// Saves imported projects. A project whose id already exists is imported
  /// as a copy with a new id, so nothing on the phone is overwritten.
  static Future<int> importProjects(List<Project> incoming, Set<String> existingIds) async {
    for (final p in incoming) {
      if (existingIds.contains(p.id)) {
        p
          ..id = newId()
          ..name = '${p.name} (imported)';
      }
      existingIds.add(p.id);
      await save(p);
    }
    await flushAll();
    return incoming.length;
  }
}
