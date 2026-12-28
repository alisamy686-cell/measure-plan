import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/geometry/apartment_geometry.dart';
import 'package:measure_plan/core/geometry/polygon_edit.dart';
import 'package:measure_plan/core/geometry/shape_presets.dart';
import 'package:measure_plan/drawing.dart';
import 'package:measure_plan/export/dxf_export.dart';
import 'package:measure_plan/features/editor/editor_core.dart';
import 'package:measure_plan/models.dart';

Room rect(double l, double w, {double x = 0, double y = 0}) =>
    Room(walls: shapeWalls(ShapeType.rectangle, {'A': l, 'B': w}), x: x, y: y);

void main() {
  group('Hit testing', () {
    late Room r;
    late Project p;
    late EditorSelection sel;
    setUp(() {
      r = rect(400, 300)..openings.add(Opening(wall: 0, offset: 100, width: 90));
      p = Project(rooms: [r]);
      sel = EditorSelection();
    });
    Hit? hit(Offset w, {double tol = 12}) => hitTest(p, ApartmentGeometry.of(p), w, tol, 1, sel);

    test('corners only for the selected room, and they win', () {
      expect(hit(const Offset(2, 2))?.kind, isNot(HitKind.corner));
      sel.selectRoom(r);
      final h = hit(const Offset(2, 2));
      expect(h?.kind, HitKind.corner);
      expect(h?.index, 0);
    });

    test('length label beats wall and room', () {
      final g = RoomGeom.of(r, p);
      expect(hit(wallLabelAt(g, 1))?.kind, HitKind.wallLabel);
      expect(hit(wallLabelAt(g, 1))?.index, 1);
    });

    test('zoomed out: the nearer of a label and a wall wins', () {
      final g = RoomGeom.of(r, p);
      // tol 60 cm as at the fit-to-screen zoom
      final onWall = hitTest(p, ApartmentGeometry.of(p), const Offset(406, 150), 60, 0.4, sel);
      expect(onWall?.kind, HitKind.wall);
      final onLabel = hitTest(p, ApartmentGeometry.of(p), wallLabelAt(g, 1), 60, 0.4, sel);
      expect(onLabel?.kind, HitKind.wallLabel);
    });

    test('opening, wall, room', () {
      expect(hit(const Offset(140, -6))?.kind, HitKind.opening); // in the band of W1
      expect(hit(const Offset(300, -6))?.kind, HitKind.wall);
      expect(hit(const Offset(200, 150))?.kind, HitKind.room);
      expect(hit(const Offset(900, 900)), isNull);
    });

    test('+ handle on the selected wall', () {
      sel
        ..selectRoom(r)
        ..wall = 2;
      final g = RoomGeom.of(r, p);
      final h = hit(plusHandleAt(g, 2, 1));
      expect(h?.kind, HitKind.plus);
      expect(h?.index, 2);
    });

    test('columns and manual dimensions', () {
      p.columns.add(StructColumn(x: 200, y: 150, width: 40, depth: 40));
      p.dimensions.add(DimensionNote(a: const Offset(0, 500), b: const Offset(400, 500)));
      expect(hit(const Offset(205, 150))?.kind, HitKind.column);
      expect(hit(dimensionLabelAt(p.dimensions.first))?.kind, HitKind.dimension);
    });

    test('selection prunes deleted things', () {
      sel
        ..selectRoom(r)
        ..wall = 3
        ..opening = r.openings.first;
      r.openings.clear();
      sel.prune(p);
      expect(sel.opening, isNull);
      expect(sel.wall, 3);
      p.rooms.clear();
      sel.prune(p);
      expect(sel.room, isNull);
    });
  });

  group('Snapping', () {
    test('endpoint, then midpoint, then alignment, then angle, then grid', () {
      const e = [Offset(0, 0), Offset(400, 0)];
      const m = [Offset(200, 0)];
      expect(snapPoint(const Offset(5, 4), endpoints: e, midpoints: m).kind, SnapKind.endpoint);
      expect(snapPoint(const Offset(204, 3), endpoints: e, midpoints: m).kind, SnapKind.midpoint);
      final al = snapPoint(const Offset(398, 250), endpoints: e, midpoints: m);
      expect(al.kind, SnapKind.alignX);
      expect(al.p.dx, 400);
      // straight below the previous point counts as aligned
      expect(snapPoint(const Offset(103, 260), endpoints: const [], midpoints: const [],
              previous: const Offset(100, 60)).kind,
          SnapKind.alignX);
      final an = snapPoint(const Offset(152, 256), endpoints: const [], midpoints: const [],
          previous: const Offset(100, 60));
      expect(an.kind, SnapKind.angle);
      final v = an.p - const Offset(100, 60);
      expect(math.atan2(v.dy, v.dx) * 180 / math.pi, closeTo(75, 1e-6));
      final gr = snapPoint(const Offset(57.4, 33.6), endpoints: const [], midpoints: const []);
      expect(gr.kind, SnapKind.grid);
      expect(gr.p, const Offset(57, 34));
    });

    test('two alignments give the intersection', () {
      final s = snapPoint(const Offset(396, 297),
          endpoints: const [Offset(400, 0), Offset(0, 300)], midpoints: const []);
      expect(s.kind, SnapKind.alignXY);
      expect(s.p, const Offset(400, 300));
      expect(s.guides.length, 2);
    });
  });

  test('length input: cm, m, unit suffix, Arabic digits, comma', () {
    expect(parseLength('450', metres: false), 450);
    expect(parseLength('4.5', metres: true), 450);
    expect(parseLength('4,5 m', metres: false), 450);
    expect(parseLength('320cm', metres: true), 320);
    expect(parseLength('٣٢٠', metres: false), 320);
    expect(parseLength('', metres: false), isNull);
    expect(parseLength('-3', metres: false), isNull);
    expect(parseLength('abc', metres: false), isNull);
  });

  group('Drawing', () {
    test('a drawn room, a column and a dimension reach the drawing and the DXF', () {
      final r = roomFromWorldPoints(const [Offset(0, 0), Offset(500, 0), Offset(500, 300), Offset(0, 300)],
          source: MeasureSource.derived);
      final p = Project(rooms: [r])
        ..columns.add(StructColumn(x: 250, y: 150, width: 40, depth: 40))
        ..dimensions.add(DimensionNote(a: const Offset(0, 400), b: const Offset(500, 400), offset: 20));
      final d = buildDrawing(p);
      expect(d.prims.whereType<PPoly>().where((x) => x.layer == Layer.columns).length, 1);
      expect(d.prims.whereType<PLine>().where((x) => x.layer == Layer.centerline).length, 4);
      expect(d.prims.whereType<PText>().where((t) => t.layer == Layer.dims && t.text == p.fmtLen(500)), isNotEmpty);
      final dxf = buildDxf(p);
      expect(dxf, contains('S-COLS'));
      expect(dxf, contains('A-WALL-CNTR'));
    });

    test('overlapping manual dimensions are stacked, stored offsets unchanged', () {
      final p = Project(rooms: [rect(400, 300)])
        ..dimensions.add(DimensionNote(a: const Offset(0, 500), b: const Offset(400, 500)))
        ..dimensions.add(DimensionNote(a: const Offset(100, 500), b: const Offset(300, 500)));
      final labels = buildDrawing(p).prims.whereType<PText>().where((t) => t.layer == Layer.dims && t.p.dy > 400).toList();
      expect(labels.length, 2);
      expect((labels[0].p.dy - labels[1].p.dy).abs(), closeTo(25, 1e-6));
      expect(p.dimensions[1].offset, p.dimensions[0].offset); // stored value untouched
    });

    test('a shared wall gets one centre line', () {
      final a = rect(400, 300), b = rect(300, 300, x: 412);
      final p = Project(rooms: [a, b], wallThickness: 12);
      final lines = buildDrawing(p).prims.whereType<PLine>().where((x) => x.layer == Layer.centerline);
      expect(lines.length, 7);
    });
  });
}
