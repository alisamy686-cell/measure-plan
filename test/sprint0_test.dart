import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/models.dart';
import 'package:measure_plan/storage.dart';

Room rect() => Room(walls: [
      Wall(length: 400),
      Wall(length: 300),
      Wall(length: 400),
      Wall(length: 300),
    ]);

void main() {
  group('Room.removeEmptyWalls (audit A3)', () {
    test('empty wall before an opening keeps the opening on its wall', () {
      final r = rect()
        ..walls.insert(1, Wall(length: 0)) // empty wall becomes index 1
        ..openings.add(Opening(wall: 3, offset: 50)) // on the 2nd 400 wall
        ..openings.add(Opening(wall: 0, offset: 10));
      final target = r.walls[3];
      r.removeEmptyWalls();
      expect(r.walls.length, 4);
      expect(r.walls[r.openings[0].wall], same(target));
      expect(r.openings[1].wall, 0);
    });

    test('openings on a removed empty wall are dropped', () {
      final r = rect()
        ..walls.add(Wall(length: 0))
        ..openings.add(Opening(wall: 4));
      r.removeEmptyWalls();
      expect(r.openings, isEmpty);
    });

    test('removeWallAt shifts later openings', () {
      final r = rect()
        ..openings.addAll([Opening(wall: 1), Opening(wall: 2), Opening(wall: 3)]);
      r.removeWallAt(1);
      expect(r.openings.map((o) => o.wall).toList(), [1, 2]);
    });
  });

  group('Storage', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mp_test');
      Storage.baseDir = () async => tmp;
      Storage.tempDir = () async => tmp;
    });
    tearDown(() async => tmp.delete(recursive: true));

    test('50 rapid saves end with the newest state and a valid file (A1)', () async {
      final p = Project(name: 'Rapid')..rooms.add(rect());
      final futures = <Future<void>>[];
      for (var i = 0; i < 50; i++) {
        p.rooms.first.walls.first.length = 400.0 + i;
        futures.add(Storage.save(p));
      }
      await Future.wait(futures);
      await Storage.flushAll();
      final f = File('${tmp.path}/projects/${p.id}.json');
      final back = Project.fromJson(jsonDecode(await f.readAsString()));
      expect(back.rooms.first.walls.first.length, 449);
      final leftovers = tmp.listSync(recursive: true).where((e) => e.path.endsWith('.tmp'));
      expect(leftovers, isEmpty);
    });

    test('damaged file is restored from .bak (A2)', () async {
      final p = Project(name: 'Good')..rooms.add(rect());
      await Storage.save(p);
      await Storage.flushAll();
      p.name = 'Good v2';
      await Storage.save(p); // creates .bak with "Good"
      await Storage.flushAll();
      await File('${tmp.path}/projects/${p.id}.json').writeAsString('{broken');
      final list = await Storage.loadAll();
      expect(list.single.name, 'Good');
      expect(Storage.recovered, ['Good']);
      expect(Storage.quarantined, isEmpty);
    });

    test('damaged file without backup is quarantined, others still load', () async {
      final ok = Project(name: 'OK');
      await Storage.save(ok);
      await Storage.flushAll();
      await Directory('${tmp.path}/projects').create(recursive: true);
      await File('${tmp.path}/projects/bad.json').writeAsString('not json');
      final list = await Storage.loadAll();
      expect(list.map((p) => p.name), ['OK']);
      expect(Storage.quarantined, ['bad.json']);
      expect(Directory('${tmp.path}/projects/_corrupt').listSync(), isNotEmpty);
    });

    test('export -> import round trip (A6)', () async {
      final raw = File('test/fixtures/legacy_build1.json').readAsStringSync();
      final p = Project.fromJson(jsonDecode(raw));
      final f = await Storage.exportProject(p);
      final back = Storage.parseImport(await f.readAsString());
      expect(jsonEncode(back.single.toJson()), jsonEncode(p.toJson()));

      final all = await Storage.exportAll([p, Project(name: 'Second')]);
      expect(Storage.parseImport(await all.readAsString()).length, 2);
      // a raw 1.0 project JSON also imports
      expect(Storage.parseImport(raw).single.name, 'Legacy apartment');
    });

    test('import never overwrites: same id becomes a copy', () async {
      final p = Project(name: 'Villa');
      final copy = Project.fromJson(p.toJson());
      await Storage.importProjects([copy], {p.id});
      expect(copy.id, isNot(p.id));
      expect(copy.name, 'Villa (imported)');
    });

    test('non-project file is rejected', () {
      expect(() => Storage.parseImport('{"hello":1}'), throwsFormatException);
      expect(() => Storage.parseImport('[1,2]'), throwsFormatException);
    });
  });
}
