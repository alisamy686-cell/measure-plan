import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../drawing.dart';
import '../models.dart';

/// Text for R12: non-ASCII characters as \U+XXXX (AutoCAD reads these).
String _dxfText(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r == 0xB2) {
      b.write('2');
    } else if (r < 128) {
      b.writeCharCode(r);
    } else {
      b.write('\\U+${r.toRadixString(16).toUpperCase().padLeft(4, '0')}');
    }
  }
  return b.toString();
}

int _aci(int argb) => switch (argb & 0xFFFFFF) {
      0xE53935 => 1, // red
      0xFB8C00 => 30, // orange
      0x43A047 => 3, // green
      0x1E88E5 || 0x1565C0 => 5, // blue
      _ => 7,
    };

/// Minimal AutoCAD R12 (AC1009) DXF. Units: centimetres, Y up.
String buildDxf(Project p) {
  final d = buildDrawing(p);
  final sb = StringBuffer();
  void g(int code, Object v) => sb
    ..writeln(code)
    ..writeln(v);
  String n(double v) => v.toStringAsFixed(3);

  const layers = {
    Layer.walls: ('A-WALL', 7),
    Layer.sketch: ('A-WALL-SKETCH', 30),
    Layer.doors: ('A-DOOR', 4),
    Layer.windows: ('A-GLAZ', 5),
    Layer.dims: ('A-ANNO-DIMS', 8),
    Layer.text: ('A-AREA-IDEN', 2),
    Layer.annot: ('A-ANNO-MARKUP', 1),
    Layer.columns: ('S-COLS', 6),
    Layer.centerline: ('A-WALL-CNTR', 9),
  };

  // header
  g(0, 'SECTION');
  g(2, 'HEADER');
  g(9, r'$ACADVER');
  g(1, 'AC1009');
  g(9, r'$EXTMIN');
  g(10, n(d.bounds.left));
  g(20, n(-d.bounds.bottom));
  g(9, r'$EXTMAX');
  g(10, n(d.bounds.right));
  g(20, n(-d.bounds.top));
  g(0, 'ENDSEC');

  // layers
  g(0, 'SECTION');
  g(2, 'TABLES');
  g(0, 'TABLE');
  g(2, 'LAYER');
  g(70, layers.length);
  for (final l in layers.values) {
    g(0, 'LAYER');
    g(2, l.$1);
    g(70, 0);
    g(62, l.$2);
    g(6, 'CONTINUOUS');
  }
  g(0, 'ENDTAB');
  g(0, 'ENDSEC');

  g(0, 'SECTION');
  g(2, 'ENTITIES');
  Offset f(Offset o) => Offset(o.dx, -o.dy); // flip to Y-up
  for (final prim in d.prims) {
    final layer = layers[prim.layer]?.$1;
    if (layer == null) continue; // fills & masks are screen/PDF only
    if (prim is PLine) {
      final a = f(prim.a), b = f(prim.b);
      g(0, 'LINE');
      g(8, layer);
      g(10, n(a.dx));
      g(20, n(a.dy));
      g(30, 0);
      g(11, n(b.dx));
      g(21, n(b.dy));
      g(31, 0);
    } else if (prim is PArc) {
      // y-flip mirrors angles; DXF arcs run counter-clockwise
      var s = -(prim.start + prim.sweep), e = -prim.start;
      if (prim.sweep < 0) {
        s = -prim.start;
        e = -(prim.start + prim.sweep);
      }
      final c = f(prim.c);
      double deg(double r) => ((r * 180 / math.pi) % 360 + 360) % 360;
      g(0, 'ARC');
      g(8, layer);
      g(10, n(c.dx));
      g(20, n(c.dy));
      g(30, 0);
      g(40, n(prim.r));
      g(50, n(deg(s)));
      g(51, n(deg(e)));
    } else if (prim is PStroke) {
      for (var i = 0; i + 1 < prim.pts.length; i++) {
        final a = f(prim.pts[i]), b = f(prim.pts[i + 1]);
        g(0, 'LINE');
        g(8, layer);
        g(62, _aci(prim.color));
        g(10, n(a.dx));
        g(20, n(a.dy));
        g(30, 0);
        g(11, n(b.dx));
        g(21, n(b.dy));
        g(31, 0);
      }
    } else if (prim is PNote) {
      final lines = prim.text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final base = f(prim.p + Offset(0, prim.size * (1.3 * i + 1)));
        g(0, 'TEXT');
        g(8, layer);
        g(62, _aci(prim.color));
        g(10, n(base.dx));
        g(20, n(base.dy));
        g(30, 0);
        g(40, n(prim.size * 0.8));
        g(1, _dxfText(lines[i]));
      }
    } else if (prim is PText) {
      final h = switch (prim.size) {
        TextSize.small => 12.0,
        TextSize.medium => 16.0,
        TextSize.large => 20.0,
      };
      final c = f(prim.p);
      final txt = _dxfText(prim.text);
      g(0, 'TEXT');
      g(8, layer);
      g(10, n(c.dx));
      g(20, n(c.dy));
      g(30, 0);
      g(40, n(h));
      g(1, txt);
      g(50, n(-prim.angle * 180 / math.pi));
      g(72, 1); // centre
      g(73, 2); // middle
      g(11, n(c.dx));
      g(21, n(c.dy));
      g(31, 0);
    }
  }
  g(0, 'ENDSEC');
  g(0, 'EOF');
  return sb.toString();
}
