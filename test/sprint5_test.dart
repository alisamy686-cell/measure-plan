import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/geometry/sketch_recognizer.dart';
import 'package:measure_plan/models.dart';

/// A wobbly hand-drawn polygon through [corners] (px), closing near the start.
List<Offset> wobble(List<Offset> corners, {int perEdge = 25, double noise = 4, int seed = 1}) {
  final rnd = math.Random(seed);
  final out = <Offset>[];
  for (var i = 0; i < corners.length; i++) {
    final a = corners[i], b = corners[(i + 1) % corners.length];
    for (var k = 0; k < perEdge; k++) {
      final p = Offset.lerp(a, b, k / perEdge)!;
      out.add(p + Offset((rnd.nextDouble() - .5) * noise, (rnd.nextDouble() - .5) * noise));
    }
  }
  out.add(corners.first + const Offset(6, 4)); // finishes near the start
  return out;
}

void main() {
  const rec = SketchRecognizer();
  const cmPerPx = 100 / 60; // 60 px = 1 m

  test('wobbly rectangle → 4 square walls, lengths close to the drawing', () {
    final s = wobble(const [Offset(60, 60), Offset(300, 64), Offset(296, 240), Offset(62, 236)]);
    final r = rec.recognize(s, cmPerUnit: cmPerPx)!;
    expect(r.walls.length, 4);
    for (final w in r.walls) {
      expect(w.turn.abs(), 90);
      expect(w.sketched, isTrue);
    }
    expect(r.walls[0].length, closeTo(240 * cmPerPx, 15));
    expect(r.walls[1].length, closeTo(176 * cmPerPx, 15));
    final room = Room(walls: r.walls);
    final g = RoomGeom.of(room, Project(rooms: [room]));
    expect(g.closed, isTrue);
    expect(g.misclosure, lessThan(15));
  });

  test('L-shape drawn counter-clockwise → 6 walls with one left turn', () {
    final s = wobble(const [
      Offset(60, 60), Offset(60, 300), Offset(360, 300), Offset(360, 180), Offset(200, 180), Offset(200, 60),
    ], seed: 3);
    final r = rec.recognize(s, cmPerUnit: cmPerPx)!;
    expect(r.walls.length, 6);
    expect(r.walls.where((w) => w.turn == -90).length, 1);
    expect(r.walls.where((w) => w.turn == 90).length, 5);
  });

  test('open stroke and tiny scribble are rejected', () {
    final open = [for (var i = 0; i < 50; i++) Offset(i * 6.0, (i % 2) * 3.0)];
    expect(rec.recognize(open, cmPerUnit: cmPerPx), isNull);
    final tiny = wobble(const [Offset(0, 0), Offset(20, 0), Offset(20, 20), Offset(0, 20)], noise: 1);
    expect(rec.recognize(tiny, cmPerUnit: cmPerPx), isNull);
  });

  test('sketched flag survives JSON and is dropped once measured', () {
    final w = Wall(length: 300, sketched: true);
    expect(Wall.fromJson(w.toJson()).sketched, isTrue);
    expect(Wall(length: 1).toJson().containsKey('sketched'), isFalse);
  });
}
