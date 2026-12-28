import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/history.dart';
import 'package:measure_plan/models.dart';
import 'package:measure_plan/storage.dart';

Project legacy() => Project.fromJson(
    jsonDecode(File('test/fixtures/legacy_build1.json').readAsStringSync()));

String j(Project p) => jsonEncode(p.toJson()..remove('updated'));

void main() {
  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mp_s3');
    Storage.baseDir = () async => tmp;
    Storage.tempDir = () async => tmp;
  });
  tearDown(() async {
    await Storage.flushAll();
    await tmp.delete(recursive: true);
  });

  group('Schema v2 migration', () {
    test('legacy file loads as schema 1 and geometry is identical', () {
      final p = legacy();
      expect(p.loadedSchema, 1);
      expect(p.totalArea, closeTo(22.5, 1e-9));
      for (final r in p.rooms) {
        for (final w in r.walls) {
          expect(w.id, isNotEmpty);
        }
      }
      final out = p.toJson();
      expect(out['schemaVersion'], 3);
      final room = (out['rooms'] as List).first as Map<String, dynamic>;
      final op = (room['openings'] as List)[1] as Map<String, dynamic>;
      expect(op['wallId'], (room['walls'] as List)[2]['id']);
    });

    test('wallId wins over a stale index', () {
      final p = legacy();
      final json = p.toJson();
      final room = (json['rooms'] as List).first as Map<String, dynamic>;
      ((room['openings'] as List)[1] as Map<String, dynamic>)['wall'] = 0; // stale
      final back = Project.fromJson(jsonDecode(jsonEncode(json)));
      expect(back.rooms.first.openings[1].wall, 2);
    });

    test('unknown keys are preserved (forward compatibility)', () {
      final json = legacy().toJson()
        ..['futureFeature'] = {'a': 1};
      ((json['rooms'] as List).first as Map<String, dynamic>)['roomFuture'] = 'x';
      final back = Project.fromJson(jsonDecode(jsonEncode(json))).toJson();
      expect(back['futureFeature'], {'a': 1});
      expect(((back['rooms'] as List).first as Map)['roomFuture'], 'x');
    });

    test('loading a schema-1 file keeps a one-time backup of the original', () async {
      await Directory('${tmp.path}/projects').create(recursive: true);
      final src = File('test/fixtures/legacy_build1.json').readAsStringSync();
      await File('${tmp.path}/projects/legacy001.json').writeAsString(src);
      await Storage.loadAll();
      final b = File('${tmp.path}/projects/_backup/legacy001.v1.json');
      expect(await b.exists(), isTrue);
      expect(await b.readAsString(), src);
    });
  });

  group('History (undo/redo)', () {
    test('every kind of edit can be undone and redone', () {
      final p = legacy();
      final h = History.of(p);
      final s0 = j(p);
      p.rooms.first.x += 50;
      h.checkpoint('Move room');
      final s1 = j(p);
      p.rooms.first.walls.first.length = 410;
      h.checkpoint('Edit wall');
      p.rooms.first.openings.removeAt(0);
      h.checkpoint('Delete door');
      p.notes.add(Note(text: 'hi'));
      h.checkpoint('Add note');
      p.rooms.removeLast();
      h.checkpoint('Delete room');
      final s5 = j(p);
      for (var i = 0; i < 5; i++) {
        h.undo();
      }
      expect(j(p), s0);
      h.redo();
      expect(j(p), s1);
      for (var i = 0; i < 4; i++) {
        h.redo();
      }
      expect(j(p), s5);
      expect(h.canRedo, isFalse);
    });

    test('typing in one field within the merge window is one step', () {
      final p = legacy();
      final h = History.of(p);
      final s0 = j(p);
      for (final v in [4, 41, 410]) {
        p.rooms.first.walls.first.length = v.toDouble();
        h.checkpoint('Edit', mergeKey: 'wall');
      }
      h.undo();
      expect(j(p), s0);
      expect(h.canUndo, isFalse);
    });

    test('undo keeps object identity (screens hold live objects)', () {
      final p = legacy();
      final h = History.of(p);
      final room = p.rooms.first;
      final wall = room.walls.first;
      wall.length = 999;
      h.checkpoint('Edit');
      h.undo();
      expect(identical(p.rooms.first, room), isTrue);
      expect(identical(p.rooms.first.walls.first, wall), isTrue);
      expect(wall.length, 400);
    });

    test('a new change clears redo', () {
      final p = legacy();
      final h = History.of(p);
      p.rooms.first.x = 10;
      h.checkpoint('a');
      h.undo();
      expect(h.canRedo, isTrue);
      p.rooms.first.y = 10;
      h.checkpoint('b');
      expect(h.canRedo, isFalse);
    });

    test('random edit/undo fuzz returns to the start', () {
      final p = legacy();
      final h = History.of(p);
      final start = j(p);
      final rnd = math.Random(7);
      var steps = 0;
      for (var i = 0; i < History.maxSteps - 10; i++) {
        final r = p.rooms[rnd.nextInt(p.rooms.length)];
        switch (rnd.nextInt(4)) {
          case 0:
            r.x += rnd.nextInt(100) - 50;
          case 1:
            r.walls[rnd.nextInt(r.walls.length)].length += 1 + rnd.nextInt(5);
          case 2:
            p.notes.add(Note(text: 'n$i'));
          case 3:
            r.rotation = (r.rotation + 90) % 360;
        }
        h.checkpoint('op$i');
        steps++;
      }
      for (var i = 0; i < steps; i++) {
        h.undo();
      }
      expect(j(p), start);
    });

    test('history keeps at most maxSteps', () {
      final p = legacy();
      final h = History.of(p);
      for (var i = 0; i < History.maxSteps + 20; i++) {
        p.rooms.first.x = i + 1.0;
        h.checkpoint('op$i');
      }
      var n = 0;
      while (h.canUndo) {
        h.undo();
        n++;
      }
      expect(n, History.maxSteps);
    });
  });
}
