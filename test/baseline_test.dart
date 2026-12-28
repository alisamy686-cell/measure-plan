// Baseline / characterization tests for MeasurePlan 1.0.0+1 (build-3).
// They pin CURRENT behaviour so later refactors can prove equivalence.
// Lines starting with "BASELINE:" are collected into TECHNICAL_AUDIT.md.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/drawing.dart';
import 'package:measure_plan/export/dxf_export.dart';
import 'package:measure_plan/export/pdf_export.dart';
import 'package:measure_plan/models.dart';

Room rect(double l, double w, {double turn = 90}) => Room(walls: [
      Wall(length: l, turn: turn),
      Wall(length: w, turn: turn),
      Wall(length: l, turn: turn),
      Wall(length: w, turn: turn),
    ]);

Project proj(List<Room> rooms) => Project(rooms: rooms, wallThickness: 12);

void log(String s) => print('BASELINE: $s'); // ignore: avoid_print

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RoomGeom', () {
    test('rectangle 400x300 clockwise', () {
      final r = rect(400, 300);
      final g = RoomGeom.of(r, proj([r]));
      expect(g.closed, isTrue);
      expect(g.area, closeTo(12.0, 1e-9));
      expect(g.perimeter, closeTo(1400, 1e-9));
      expect(g.misclosure, closeTo(0, 1e-9));
      expect(g.orient, 1.0);
      // outer face = inner offset by 12 cm on every side
      final xs = g.outer.map((p) => p.dx), ys = g.outer.map((p) => p.dy);
      expect(xs.reduce(math.min), closeTo(-12, 1e-6));
      expect(xs.reduce(math.max), closeTo(412, 1e-6));
      expect(ys.reduce(math.min), closeTo(-12, 1e-6));
      expect(ys.reduce(math.max), closeTo(312, 1e-6));
    });

    test('rectangle anticlockwise gives same area, opposite orientation', () {
      final r = rect(400, 300, turn: -90);
      final g = RoomGeom.of(r, proj([r]));
      expect(g.area, closeTo(12.0, 1e-9));
      expect(g.orient, -1.0);
      final xs = g.outer.map((p) => p.dx);
      expect(xs.reduce(math.max) - xs.reduce(math.min), closeTo(424, 1e-6));
    });

    test('L-shaped room (one left turn)', () {
      // 600 x 400 minus 200 x 200 corner = 20 m²
      final r = Room(walls: [
        Wall(length: 600, turn: 90),
        Wall(length: 200, turn: 90),
        Wall(length: 200, turn: -90),
        Wall(length: 200, turn: 90),
        Wall(length: 400, turn: 90),
        Wall(length: 400, turn: 90),
      ]);
      final g = RoomGeom.of(r, proj([r]));
      expect(g.misclosure, closeTo(0, 1e-9));
      expect(g.area, closeTo(20.0, 1e-9));
      expect(g.perimeter, closeTo(2000, 1e-9));
    });

    test('compass rule closes a 2 cm error and keeps area close', () {
      final r = rect(400, 300)..walls[2].length = 402;
      final g = RoomGeom.of(r, proj([r]));
      expect(g.misclosure, closeTo(2, 1e-9));
      final last = g.path.last, first = g.path.first;
      expect((last - first).distance, closeTo(0, 1e-9));
      log('compass rule 400/300/402/300 -> area ${g.area.toStringAsFixed(4)} m2');
      final r2 = rect(400, 300)
        ..walls[2].length = 402
        ..adjustClosure = false;
      final g2 = RoomGeom.of(r2, proj([r2]));
      expect(g2.misclosure, closeTo(2, 1e-9));
      log('no correction 400/300/402/300 -> last drawn edge '
          '${g2.edgeLen(3).toStringAsFixed(2)} cm vs measured 300 '
          '(label shows measured value)');
    });

    test('placement: rotation 90 + translation', () {
      final r = rect(400, 300)
        ..rotation = 90
        ..x = 1000
        ..y = 500;
      final g = RoomGeom.of(r, proj([r]));
      expect(g.inner[1].dx, closeTo(1000, 1e-9));
      expect(g.inner[1].dy, closeTo(900, 1e-9));
      expect(g.area, closeTo(12.0, 1e-9));
    });

    test('open room (2 walls) is not closed', () {
      final r = Room(walls: [Wall(length: 300), Wall(length: 200)]);
      final g = RoomGeom.of(r, proj([r]));
      expect(g.closed, isFalse);
      expect(g.path.length, 3);
      expect(g.area, 0);
    });

    test('per-wall thickness', () {
      final r = rect(400, 300)..walls[0].thickness = 25;
      final g = RoomGeom.of(r, proj([r]));
      final ys = g.outer.map((p) => p.dy);
      expect(ys.reduce(math.min), closeTo(-25, 1e-6));
    });
  });

  group('JSON', () {
    test('legacy build-1 project (no strokes/notes/adjustClosure) loads', () {
      final raw = File('test/fixtures/legacy_build1.json').readAsStringSync();
      final p = Project.fromJson(jsonDecode(raw));
      expect(p.rooms.length, 2);
      expect(p.strokes, isEmpty);
      expect(p.notes, isEmpty);
      expect(p.rooms[1].adjustClosure, isTrue); // default applied
      expect(p.rooms[0].openings[1].type, OpeningType.window);
      expect(p.totalArea, closeTo(12.0 + 10.5, 1e-9));
    });

    test('round trip is stable', () {
      final raw = File('test/fixtures/legacy_build1.json').readAsStringSync();
      final p = Project.fromJson(jsonDecode(raw))
        ..strokes.add(Stroke(pts: [const Offset(1.23, 4.56), const Offset(10, 20)]))
        ..notes.add(Note(p: const Offset(5, 5), text: 'رطوبة هنا'));
      final a = jsonEncode(p.toJson());
      final b = jsonEncode(Project.fromJson(jsonDecode(a)).toJson());
      expect(b, a);
      log('stroke points are rounded to 0.1 cm on save: '
          '${Project.fromJson(jsonDecode(a)).strokes.first.pts.first}');
    });

    test('schemaVersion is written (intended change in Sprint 3: was absent in 1.0)', () {
      final p = Project();
      expect(p.toJson()['schemaVersion'], 3); // V2: schema 3
    });

    test('Room.copy gives new ids', () {
      final r = rect(400, 300)..openings.add(Opening());
      final c = r.copy();
      expect(c.id, isNot(r.id));
      expect(c.openings.first.id, isNot(r.openings.first.id));
    });
  });

  group('Drawing', () {
    Project sample() {
      final raw = File('test/fixtures/legacy_build1.json').readAsStringSync();
      return Project.fromJson(jsonDecode(raw));
    }

    test('primitive counts per layer', () {
      final d = buildDrawing(sample());
      final counts = <String, int>{};
      for (final p in d.prims) {
        final k = '${p.layer.name}/${p.runtimeType}';
        counts[k] = (counts[k] ?? 0) + 1;
      }
      log('primitive counts (2 rooms, 1 door, 1 window): $counts');
      expect(d.prims.whereType<PArc>().length, 1);
      expect(d.prims.whereType<PPoly>().where((p) => p.layer == Layer.mask).length, 2);
    });

    test('shared wall: duplicate wall lines between adjacent rooms', () {
      final d = buildDrawing(sample());
      final lines = d.prims.whereType<PLine>().where((l) => l.layer == Layer.walls).toList();
      // room 1 outer face x=412 coincides with room 2 inner face x=412
      final onShared = lines.where((l) =>
          (l.a.dx - 412).abs() < 1e-6 && (l.b.dx - 412).abs() < 1e-6).length;
      log('wall lines on the shared face x=412: $onShared (1 = no duplicates)');
      // Sprint 4 (intended change): shared walls are drawn once (was 2 in 1.0).
      expect(onShared, 1);
    });

    test('bounds include annotations but overall dims do not', () {
      final p = sample()..notes.add(Note(p: const Offset(5000, 5000), text: 'far'));
      final d = buildDrawing(p);
      expect(d.bounds.right, greaterThan(5000));
      final dimTexts = d.prims.whereType<PText>().where((t) => t.layer == Layer.dims);
      log('overall width text: ${dimTexts.map((t) => t.text).toList()}');
    });

    test('buildDrawing timing for 12 rooms', () {
      final rooms = [for (var i = 0; i < 12; i++) rect(400, 300)..x = i * 412.0];
      final p = proj(rooms);
      final sw = Stopwatch()..start();
      for (var i = 0; i < 100; i++) {
        buildDrawing(p);
      }
      log('buildDrawing 12 rooms: ${(sw.elapsedMicroseconds / 100).toStringAsFixed(0)} us/call (test VM, not device)');
    });
  });

  group('Export', () {
    Project sample() {
      final raw = File('test/fixtures/legacy_build1.json').readAsStringSync();
      return Project.fromJson(jsonDecode(raw))
        ..notes.add(Note(p: const Offset(50, 50), text: 'ملاحظة عربية'))
        ..strokes.add(Stroke(pts: [const Offset(0, 0), const Offset(100, 100)]));
    }

    test('DXF structure', () {
      final s = buildDxf(sample());
      expect(s.contains('AC1009'), isTrue);
      expect(s.trim().endsWith('EOF'), isTrue);
      final ents = RegExp(r'^\s*0\n(LINE|ARC|TEXT)$', multiLine: true)
          .allMatches(s.replaceAll('\r', ''))
          .map((m) => m.group(1))
          .toList();
      final c = <String, int>{};
      for (final e in ents) {
        c[e!] = (c[e] ?? 0) + 1;
      }
      log('DXF entities: $c, bytes ${s.length}');
      expect(s.contains(r'\U+'), isTrue); // Arabic escaped
      expect(s.codeUnits.every((u) => u < 128), isTrue);
      expect(s.contains(r'$INSUNITS'), isFalse);
    });

    test('PDF builds with Arabic content', () async {
      final bytes = await buildPdf(sample());
      final head = String.fromCharCodes(bytes.take(5));
      expect(head, '%PDF-');
      final pages = RegExp(r'/Type\s*/Page[^s]').allMatches(latin1.decode(bytes)).length;
      log('PDF A4: ${bytes.length} bytes, $pages pages');
      expect(pages, greaterThanOrEqualTo(2));
    });
  });
}
