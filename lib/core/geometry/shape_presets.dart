import '../../models.dart';

/// Room shape presets (PRD FR-02 method A). Each preset produces ordinary
/// walls walked clockwise from the top-left corner, so everything downstream
/// (RoomGeom, drawing, exports) works unchanged.
enum ShapeType { rectangle, square, lShape, uShape }

class ShapeParam {
  final String key; // letter shown on the diagram
  final String label;
  final double initial; // cm
  const ShapeParam(this.key, this.label, this.initial);
}

class ShapePreset {
  final ShapeType type;
  final String name;
  final String hint;
  final List<ShapeParam> params;
  const ShapePreset(this.type, this.name, this.hint, this.params);

  static const all = [
    ShapePreset(ShapeType.rectangle, 'Rectangle', 'Most rooms', [
      ShapeParam('A', 'Length', 400),
      ShapeParam('B', 'Width', 300),
    ]),
    ShapePreset(ShapeType.square, 'Square', 'Equal sides', [
      ShapeParam('A', 'Side', 300),
    ]),
    ShapePreset(ShapeType.lShape, 'L-shape', 'One corner cut out', [
      ShapeParam('A', 'Total length', 600),
      ShapeParam('B', 'Total width', 400),
      ShapeParam('C', 'Cut-out length', 200),
      ShapeParam('D', 'Cut-out width', 150),
    ]),
    ShapePreset(ShapeType.uShape, 'U-shape', 'A recess in one side', [
      ShapeParam('A', 'Total length', 600),
      ShapeParam('B', 'Total width', 400),
      ShapeParam('C', 'Recess position (from left)', 200),
      ShapeParam('D', 'Recess length', 200),
      ShapeParam('E', 'Recess depth', 120),
    ]),
  ];

  static ShapePreset of(ShapeType t) => all.firstWhere((p) => p.type == t);
}

/// Returns null when the values are valid, otherwise a plain-language problem.
String? validateShape(ShapeType t, Map<String, double> v) {
  double g(String k) => v[k] ?? 0;
  for (final e in v.entries) {
    if (!(e.value > 0)) return 'Every measurement must be more than 0.';
  }
  switch (t) {
    case ShapeType.rectangle:
    case ShapeType.square:
      return null;
    case ShapeType.lShape:
      if (g('C') >= g('A')) return 'The cut-out (C) must be shorter than the total length (A).';
      if (g('D') >= g('B')) return 'The cut-out (D) must be narrower than the total width (B).';
      return null;
    case ShapeType.uShape:
      if (g('C') + g('D') >= g('A')) {
        return 'The recess (C + D) must end before the right side (A).';
      }
      if (g('E') >= g('B')) return 'The recess depth (E) must be less than the width (B).';
      return null;
  }
}

/// Walls for a preset. Turns: +90 = right (clockwise), -90 = left.
List<Wall> shapeWalls(ShapeType t, Map<String, double> v) {
  double g(String k) => v[k] ?? 0;
  Wall w(double len, double turn) => Wall(length: len, turn: turn);
  switch (t) {
    case ShapeType.rectangle:
      return [w(g('A'), 90), w(g('B'), 90), w(g('A'), 90), w(g('B'), 90)];
    case ShapeType.square:
      return [w(g('A'), 90), w(g('A'), 90), w(g('A'), 90), w(g('A'), 90)];
    case ShapeType.lShape:
      // top-right corner cut out
      final a = g('A'), b = g('B'), c = g('C'), d = g('D');
      return [w(a - c, 90), w(d, -90), w(c, 90), w(b - d, 90), w(a, 90), w(b, 90)];
    case ShapeType.uShape:
      // recess in the top side, C from the left
      final a = g('A'), b = g('B'), c = g('C'), d = g('D'), e = g('E');
      return [
        w(c, 90), w(e, -90), w(d, -90), w(e, 90),
        w(a - c - d, 90), w(b, 90), w(a, 90), w(b, 90),
      ];
  }
}

/// Expected net area in m² (for tests and the preview).
double shapeArea(ShapeType t, Map<String, double> v) {
  double g(String k) => v[k] ?? 0;
  return switch (t) {
    ShapeType.rectangle => g('A') * g('B') / 10000,
    ShapeType.square => g('A') * g('A') / 10000,
    ShapeType.lShape => (g('A') * g('B') - g('C') * g('D')) / 10000,
    ShapeType.uShape => (g('A') * g('B') - g('D') * g('E')) / 10000,
  };
}
