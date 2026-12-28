import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/geometry/shape_presets.dart';
import 'package:measure_plan/models.dart';

void main() {
  final cases = <ShapeType, Map<String, double>>{
    ShapeType.rectangle: {'A': 500, 'B': 400},
    ShapeType.square: {'A': 350},
    ShapeType.lShape: {'A': 600, 'B': 400, 'C': 200, 'D': 150},
    ShapeType.uShape: {'A': 600, 'B': 400, 'C': 200, 'D': 200, 'E': 120},
  };

  for (final e in cases.entries) {
    test('${e.key.name}: closes exactly and area matches', () {
      final r = Room(walls: shapeWalls(e.key, e.value));
      final g = RoomGeom.of(r, Project(rooms: [r]));
      expect(g.closed, isTrue);
      expect(g.misclosure, closeTo(0, 1e-9));
      expect(g.area, closeTo(shapeArea(e.key, e.value), 1e-9));
      expect(g.orient, 1.0); // clockwise
      expect(validateShape(e.key, e.value), isNull);
    });
  }

  test('rectangle preset equals hand-entered walls', () {
    final preset = shapeWalls(ShapeType.rectangle, {'A': 500, 'B': 400});
    final hand = [Wall(length: 500), Wall(length: 400), Wall(length: 500), Wall(length: 400)];
    Map<String, dynamic> noId(Wall w) => w.toJson()..remove('id');
    expect(preset.map(noId).toList(), hand.map(noId).toList());
  });

  test('autoClose adds the missing wall so the room closes', () {
    final r = Room(walls: [Wall(length: 400), Wall(length: 300), Wall(length: 400)]);
    final w = r.autoClose();
    expect(w, isNotNull);
    expect(w!.length, closeTo(300, 1e-9));
    final g = RoomGeom.of(r, Project(rooms: [r]));
    expect(g.misclosure, closeTo(0, 1e-6));
    expect(g.area, closeTo(12, 1e-6));
    expect(Room(walls: [Wall(length: 100)]).autoClose(), isNull);
  });

  test('invalid shapes are explained in plain words', () {
    expect(validateShape(ShapeType.lShape, {'A': 300, 'B': 400, 'C': 300, 'D': 100}), isNotNull);
    expect(validateShape(ShapeType.uShape, {'A': 600, 'B': 400, 'C': 300, 'D': 300, 'E': 100}), isNotNull);
    expect(validateShape(ShapeType.rectangle, {'A': 0, 'B': 400}), isNotNull);
  });
}
