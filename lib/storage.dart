import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Offline storage: one JSON file per project in the app's documents folder.
class Storage {
  static Future<Directory> _dir() async {
    final base = await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}/projects');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  static Future<List<Project>> loadAll() async {
    final d = await _dir();
    final out = <Project>[];
    await for (final f in d.list()) {
      if (f is File && f.path.endsWith('.json')) {
        try {
          out.add(Project.fromJson(
              Map<String, dynamic>.from(jsonDecode(await f.readAsString()))));
        } catch (_) {}
      }
    }
    out.sort((a, b) => b.updated.compareTo(a.updated));
    return out;
  }

  static Future<void> save(Project p) async {
    p.updated = DateTime.now();
    final d = await _dir();
    final f = File('${d.path}/${p.id}.json');
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(p.toJson()));
    await tmp.rename(f.path);
  }

  static Future<void> delete(Project p) async {
    final d = await _dir();
    final f = File('${d.path}/${p.id}.json');
    if (await f.exists()) await f.delete();
  }
}
