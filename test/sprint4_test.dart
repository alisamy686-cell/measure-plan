import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/geometry/apartment_geometry.dart';
import 'package:measure_plan/core/geometry/shape_presets.dart';
import 'package:measure_plan/core/geometry/snapping_engine.dart';
import 'package:measure_plan/drawing.dart';
import 'package:measure_plan/models.dart';

Room rect(double l, double w, {double x = 0, double y = 0, String name = 'R'}) =>
    Room(name: name, walls: shapeWalls(ShapeType.rectangle, {'A': l, 'B': w}), x: x, y: y);

void main() {
  group('Shared walls', () {
    test('two rooms one wall-thickness apart share one wall', () {
      final p = Project(rooms: [rect(400, 300), rect(350, 300, x: 412)], wallThickness: 12);
      final a = ApartmentGeometry.of(p);
      expect(a.shared.length, 1);
      final s = a.shared.single;
      expect(s.thickness, closeTo(12, 1e-9));
      expect(s.s1 - s.s0, closeTo(300, 1e-9));
      expect(a.issues, isEmpty);
    });

    test('room areas are unchanged by sharing', () {
      final p = Project(rooms: [rect(400, 300), rect(350, 300, x: 412)]);
      final before = p.rooms.map((r) => RoomGeom.of(r, p).area).toList();
      ApartmentGeometry.of(p);
      buildDrawing(p);
      expect(p.rooms.map((r) => RoomGeom.of(r, p).area).toList(), before);
    });

    test('partial overlap gives a shared interval of the overlap only', () {
      final p = Project(rooms: [rect(400, 300), rect(300, 200, x: 412, y: 150)]);
      final s = ApartmentGeometry.of(p).shared.single;
      expect(s.s1 - s.s0, closeTo(150, 1e-9));
    });

    test('a door in the shared wall cuts the neighbour face too (DXF)', () {
      final a = rect(400, 300)..openings.add(Opening(wall: 1, offset: 100, width: 90));
      final b = rect(350, 300, x: 412);
      final p = Project(rooms: [a, b]);
      final lines = buildDrawing(p).prims.whereType<PLine>().where((l) => l.layer == Layer.walls);
      // B's inner face lies on x = 412; the door spans y = 100..190
      final onB = lines.where((l) => (l.a.dx - 412).abs() < 1e-6 && (l.b.dx - 412).abs() < 1e-6);
      final crossesDoor = onB.any((l) {
        final y0 = l.a.dy < l.b.dy ? l.a.dy : l.b.dy, y1 = l.a.dy < l.b.dy ? l.b.dy : l.a.dy;
        return y0 < 140 && y1 > 150;
      });
      expect(crossesDoor, isFalse);
    });

    test('thicker wall on one side: band drawn before the floors', () {
      final a = rect(400, 300)..walls[1].thickness = 25;
      final p = Project(rooms: [a, rect(350, 300, x: 412)]);
      final prims = buildDrawing(p).prims;
      final lastBand = prims.lastIndexWhere((x) => x.layer == Layer.wallFill);
      final firstFill = prims.indexWhere((x) => x.layer == Layer.roomFill);
      expect(lastBand, lessThan(firstFill));
    });
  });

  group('Validation', () {
    test('overlapping rooms are reported', () {
      final p = Project(rooms: [rect(400, 300), rect(300, 300, x: 300)]);
      final i = ApartmentGeometry.of(p).issues;
      expect(i.any((x) => x.kind == IssueKind.overlap), isTrue);
    });

    test('a small gap between neighbours is reported', () {
      final p = Project(rooms: [rect(400, 300), rect(350, 300, x: 430)]); // 30 cm apart, t = 12
      final i = ApartmentGeometry.of(p).issues;
      expect(i.any((x) => x.kind == IssueKind.gap), isTrue);
      expect(ApartmentGeometry.of(p).shared, isEmpty);
    });

    test('touching corners only is not an overlap', () {
      final p = Project(rooms: [rect(400, 300), rect(300, 300, x: 412, y: 312)]);
      expect(ApartmentGeometry.of(p).issues.where((x) => x.kind == IssueKind.overlap), isEmpty);
    });

    test('unfinished room and large misclosure are reported', () {
      final open = Room(name: 'Open', walls: [Wall(length: 300), Wall(length: 200)], x: 2000);
      final bad = rect(400, 300, x: -2000)
        ..walls[2].length = 420
        ..adjustClosure = false;
      final kinds = ApartmentGeometry.of(Project(rooms: [open, bad])).issues.map((i) => i.kind);
      expect(kinds, containsAll([IssueKind.openRoom, IssueKind.misclosure]));
    });
  });

  group('Snapping', () {
    test('wall-to-wall snap closes a near gap to exactly the thickness', () {
      final a = rect(400, 300);
      final b = rect(350, 300, x: 420, y: 3);
      final p = Project(rooms: [a, b], wallThickness: 12);
      final r = snapRoom(b, p);
      expect(b.x + r.delta.dx, closeTo(412, 1e-9));
      expect(b.y + r.delta.dy, closeTo(0, 1e-9));
    });

    test('no wall-to-wall snap to a room whose range does not overlap', () {
      final a = rect(400, 300);
      final b = rect(350, 300, x: 420, y: 900); // far below
      final p = Project(rooms: [a, b]);
      final r = snapRoom(b, p);
      expect(r.delta.dx, isNot(closeTo(-8, 1e-6)));
    });
  });

  test('lock survives JSON and is undo-restorable field', () {
    final r = rect(400, 300)..locked = true;
    expect(Room.fromJson(r.toJson()).locked, isTrue);
    expect(Room.fromJson(rect(1, 1).toJson()).locked, isFalse);
    expect(rect(1, 1).toJson().containsKey('locked'), isFalse);
  });

  test('issue markers sit on the canvas', () {
    final p = Project(rooms: [rect(400, 300), rect(300, 300, x: 300)]);
    final at = ApartmentGeometry.of(p).issues.first.at;
    expect(at, isA<Offset>());
  });
}
