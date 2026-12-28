import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/commands/project_commands.dart';
import 'package:measure_plan/core/geometry/apartment_geometry.dart';
import 'package:measure_plan/core/geometry/polygon_edit.dart';
import 'package:measure_plan/core/geometry/polygon_utils.dart';
import 'package:measure_plan/core/geometry/shape_presets.dart';
import 'package:measure_plan/core/history.dart';
import 'package:measure_plan/models.dart';
import 'package:measure_plan/storage.dart';

Room poly(List<Offset> pts, {double x = 0, double y = 0}) {
  final r = roomFromWorldPoints(pts);
  return r
    ..x = x
    ..y = y;
}

Room rectWalk(double l, double w, {double x = 0, double y = 0}) =>
    Room(walls: shapeWalls(ShapeType.rectangle, {'A': l, 'B': w}), x: x, y: y);

String snap(Project p) => jsonEncode(p.toJson()..remove('updated'));

void main() {
  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mp_v2');
    Storage.baseDir = () async => tmp;
    Storage.tempDir = () async => tmp;
  });
  tearDown(() async {
    await Storage.flushAll();
    await tmp.delete(recursive: true);
  });

  group('Polygon rooms', () {
    test('triangle, irregular and concave areas/perimeters', () {
      final tri = poly(const [Offset(0, 0), Offset(400, 0), Offset(0, 300)]);
      final g = RoomGeom.of(tri, Project(rooms: [tri]));
      expect(g.area, closeTo(6.0, 1e-9));
      expect(g.perimeter, closeTo(1200, 1e-9));
      expect(g.issues, isEmpty);
      final l = poly(const [
        Offset(0, 0), Offset(600, 0), Offset(600, 200), Offset(300, 200), Offset(300, 400), Offset(0, 400)
      ]);
      expect(RoomGeom.of(l, Project()).area, closeTo(18.0, 1e-9));
      final odd = poly(const [Offset(0, 0), Offset(500, 40), Offset(430, 380), Offset(60, 300)]);
      expect(RoomGeom.of(odd, Project()).issues, isEmpty);
    });

    test('polygon mode gives the same geometry as the walk for the same shape', () {
      final walk = rectWalk(400, 300, x: 100, y: 50);
      final p = Project(rooms: [walk]);
      final g1 = RoomGeom.of(walk, p);
      final conv = Room.fromJson(walk.toJson());
      convertToPolygon(conv);
      final g2 = RoomGeom.of(conv, p);
      expect(conv.isPolygon, isTrue);
      expect(conv.walkSource!.length, 4);
      for (var i = 0; i < 4; i++) {
        expect((g1.inner[i] - g2.inner[i]).distance, lessThan(1e-6));
        expect((g1.outer[i] - g2.outer[i]).distance, lessThan(1e-6));
        expect(conv.walls[i].length, closeTo(walk.walls[i].length, 1e-6));
        expect(conv.walls[i].id, walk.walls[i].id);
      }
      expect(g2.area, closeTo(g1.area, 1e-9));
      expect(conv.walls[0].measured!.value, 400);
    });

    test('validation: self-intersection, zero edge, duplicates, too few', () {
      expect(polygonIssues(const [Offset(0, 0), Offset(100, 100), Offset(100, 0), Offset(0, 100)])
          .map((i) => i.kind), contains('selfIntersection'));
      expect(polygonIssues(const [Offset(0, 0), Offset(0, 0), Offset(100, 0), Offset(0, 100)])
          .map((i) => i.kind), contains('zeroEdge'));
      expect(polygonIssues(const [Offset(0, 0), Offset(100, 0), Offset(0, 0)]).first.kind, 'tooFew');
      expect(polygonIssues(const [Offset(0, 0), Offset(100, 0), Offset(200, 0)]).map((i) => i.kind),
          contains('zeroArea'));
    });
  });

  group('Edits', () {
    test('keep angles: rectangle stays a rectangle, start corner fixed', () {
      final r = poly(const [Offset(0, 0), Offset(420, 0), Offset(420, 300), Offset(0, 300)]);
      expect(lengthPolicies(r, 0), [LengthPolicy.keepAngles, LengthPolicy.moveCorner]);
      expect(setWallLength(r, 0, 450, LengthPolicy.keepAngles).ok, isTrue);
      expect(r.vertices[0].p, const Offset(0, 0));
      expect(r.walls[0].length, closeTo(450, 1e-9));
      expect(r.walls[1].length, closeTo(300, 1e-9));
      expect(r.walls[2].length, closeTo(450, 1e-9));
      expect(r.walls.every((w) => (w.turn.abs() - 90).abs() < 1e-6), isTrue);
      expect(r.walls[0].measured!.value, 420); // original kept
      expect(r.walls[0].corrections.last.value, 450);
    });

    test('move corner: only the end corner moves', () {
      final r = poly(const [Offset(0, 0), Offset(420, 0), Offset(420, 300), Offset(0, 300)]);
      expect(setWallLength(r, 0, 450, LengthPolicy.moveCorner).ok, isTrue);
      expect(r.vertices[1].p, const Offset(450, 0));
      expect(r.vertices[2].p, const Offset(420, 300));
      expect(r.walls[1].length, closeTo(301.4963, 1e-3)); // sqrt(30² + 300²)
    });

    test('an edit that would self-intersect is refused and changes nothing', () {
      final r = poly(const [Offset(0, 0), Offset(400, 0), Offset(400, 300), Offset(0, 300)]);
      final before = jsonEncode(r.toJson());
      final res = moveVertex(r, 2, const Offset(200, -100)); // crosses the top wall
      expect(res.ok, isFalse);
      expect(res.reason, isNotEmpty);
      expect(jsonEncode(r.toJson()), before);
    });

    test('add / delete corners keep openings on the right walls', () {
      final r = poly(const [Offset(0, 0), Offset(400, 0), Offset(400, 300), Offset(0, 300)])
        ..openings.addAll([Opening(wall: 0, offset: 300, width: 80), Opening(wall: 2, offset: 50, width: 80)]);
      final far = r.openings[1];
      expect(insertVertex(r, 0, 0.5).ok, isTrue); // split top at 200
      expect(r.vertices.length, 5);
      expect(r.openings[0].wall, 1);
      expect(r.openings[0].offset, closeTo(100, 1e-9));
      expect(far.wall, 3);
      expect(deleteVertex(r, 1).ok, isTrue);
      expect(r.openings[0].wall, 0);
      expect(r.openings[0].offset, closeTo(300, 1e-9));
      expect(far.wall, 2);
      expect(deleteVertex(poly(const [Offset(0, 0), Offset(1, 0), Offset(0, 1)]), 0).ok, isFalse);
    });

    test('openings are clamped when their wall shrinks', () {
      final r = poly(const [Offset(0, 0), Offset(400, 0), Offset(400, 300), Offset(0, 300)])
        ..openings.add(Opening(wall: 0, offset: 300, width: 90));
      setWallLength(r, 0, 350, LengthPolicy.keepAngles);
      expect(r.openings.first.offset + r.openings.first.width, lessThanOrEqualTo(350 + 1e-9));
    });
  });

  group('Commands', () {
    test('one undo step per command; failed command changes nothing', () {
      final r = rectWalk(420, 300);
      final p = Project(rooms: [r]);
      final h = History.of(p);
      final s0 = snap(p);
      final c = ProjectCommands(p);
      expect(c.setWallLength(r.id, 0, 450, LengthPolicy.keepAngles), isNull);
      expect(r.isPolygon, isTrue); // converted by the edit
      expect(c.moveVertex(r.id, 2, const Offset(200, -100)), isNotNull); // invalid
      h.undo();
      expect(snap(p), s0);
      expect(r.isPolygon, isFalse);
      h.redo();
      expect(r.walls[0].length, closeTo(450, 1e-9));
    });

    test('shared wall: confirmed link moves the partner when a wall moves', () {
      final a = poly(const [Offset(0, 0), Offset(400, 0), Offset(400, 300), Offset(0, 300)]);
      final b = poly(const [Offset(0, 0), Offset(350, 0), Offset(350, 300), Offset(0, 300)], x: 412);
      final p = Project(rooms: [a, b], wallThickness: 12);
      final apt = ApartmentGeometry.of(p);
      expect(apt.shared.single.state, ShareState.auto);
      final c = ProjectCommands(p);
      expect(c.joinWalls(apt.shared.single), isNull);
      expect(c.setWallLength(a.id, 0, 450, LengthPolicy.keepAngles), isNull);
      final apt2 = ApartmentGeometry.of(p);
      expect(apt2.shared.length, 1);
      expect(apt2.shared.single.thickness, closeTo(12, 1e-6));
      // B's left face followed A's right face
      expect(RoomGeom.of(b, p).inner[0].dx, closeTo(462, 1e-6));
    });

    test('near match is only a suggestion; reject hides it for good', () {
      final a = rectWalk(400, 300);
      final b = rectWalk(350, 300, x: 413.5); // gap 13.5 vs 12
      final p = Project(rooms: [a, b]);
      var apt = ApartmentGeometry.of(p);
      expect(apt.shared, isEmpty);
      expect(apt.suggestions.length, 1);
      ProjectCommands(p).rejectWalls(apt.suggestions.single);
      apt = ApartmentGeometry.of(p);
      expect(apt.suggestions, isEmpty);
      expect(apt.shared, isEmpty);
    });

    test('openings validated: inside wall, no overlap', () {
      final r = rectWalk(400, 300);
      final p = Project(rooms: [r]);
      final c = ProjectCommands(p);
      expect(c.addOpening(r.id, Opening(wall: 0, offset: 10, width: 90)), isNull);
      expect(c.addOpening(r.id, Opening(wall: 0, offset: 50, width: 90)), isNotNull);
      expect(c.addOpening(r.id, Opening(wall: 0, offset: 350, width: 90)), isNotNull);
    });

    test('align rooms and columns', () {
      final a = rectWalk(400, 300), b = rectWalk(300, 300, x: 600, y: 90);
      final p = Project(rooms: [a, b]);
      final c = ProjectCommands(p);
      expect(c.alignRooms([a.id, b.id], 'top'), isNull);
      expect(b.y, closeTo(0, 1e-9));
      expect(c.addColumn(StructColumn(x: 100, y: 100)), isNull);
      expect(c.addColumn(StructColumn(width: 0)), isNotNull);
      expect(p.columns.length, 1);
    });
  });

  group('Schema 3', () {
    test('legacy file still loads in walk mode; v3 fields round-trip', () {
      final raw = File('test/fixtures/legacy_build1.json').readAsStringSync();
      final p = Project.fromJson(jsonDecode(raw));
      expect(p.rooms.every((r) => !r.isPolygon), isTrue);
      expect(p.rooms[0].type, RoomType.bedroom);
      expect(p.rooms[1].type, RoomType.bedroom); // "غرفة نوم"
      final r = poly(const [Offset(0, 0), Offset(400, 0), Offset(0, 300)])
        ..survey = {'version': 1, 'points': []}
        ..type = RoomType.kitchen;
      r.walls[0].recordMeasurement(401, MeasureSource.arMeasured, quality: 'high');
      p
        ..rooms.add(r)
        ..columns.add(StructColumn(shape: ColumnShape.circle, width: 40))
        ..dimensions.add(DimensionNote(a: Offset.zero, b: const Offset(100, 0)))
        ..links.add(SharedWallLink(roomA: 'a', wallA: 'x', roomB: 'b', wallB: 'y', thickness: 12));
      final j = jsonEncode(p.toJson());
      final back = Project.fromJson(jsonDecode(j));
      expect(jsonEncode(back.toJson()), j);
      expect(back.toJson()['schemaVersion'], 3);
      final br = back.rooms.last;
      expect(br.isPolygon, isTrue);
      expect(br.vertices.length, 3);
      expect(br.walls[0].measured!.value, 400); // first record from creation
      expect(br.walls[0].corrections.single.source, MeasureSource.arMeasured);
      expect(br.survey!['version'], 1);
    });

    test('schema-2 file gets a one-time backup before it is rewritten', () async {
      final p = Project(rooms: [rectWalk(400, 300)]);
      final j = p.toJson()..['schemaVersion'] = 2;
      await Directory('${tmp.path}/projects').create(recursive: true);
      await File('${tmp.path}/projects/${p.id}.json').writeAsString(jsonEncode(j));
      final list = await Storage.loadAll();
      expect(list.single.loadedSchema, 2);
      expect(File('${tmp.path}/projects/_backup/${p.id}.v2.json').existsSync(), isTrue);
    });
  });
}
