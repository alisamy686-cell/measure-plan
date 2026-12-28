import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'core/geometry/apartment_geometry.dart';
import 'models.dart';

/// Renderer-agnostic drawing primitives in model space (cm, y-down).
/// The same list feeds the on-screen painter, the PDF and the DXF exporter.

enum Layer {
  roomFill, // light fill of the room interior (screen/PDF)
  wallFill, // solid wall band (screen/PDF)
  mask, // white patch that cuts openings into the wall band (screen/PDF)
  walls, // wall outlines split at openings (DXF)
  sketch, // walls of a room that is not closed yet
  doors,
  windows,
  dims,
  text,
  annot, // freehand strokes and notes drawn by the user
  columns, // structural columns: fill (screen/PDF) + outline (DXF S-COLS)
  centerline, // wall centre lines (DXF A-WALL-CNTR only)
}

enum TextSize { small, medium, large }

abstract class Prim {
  final Layer layer;
  const Prim(this.layer);
}

class PPoly extends Prim {
  final List<List<Offset>> rings; // even-odd fill
  const PPoly(super.layer, this.rings);
}

class PLine extends Prim {
  final Offset a, b;
  const PLine(super.layer, this.a, this.b);
}

class PArc extends Prim {
  final Offset c;
  final double r, start, sweep; // radians, y-down
  const PArc(super.layer, this.c, this.r, this.start, this.sweep);
}

class PText extends Prim {
  final Offset p; // centre of the text
  final String text;
  final double angle; // radians, already kept upright
  final TextSize size;
  final bool bold;
  const PText(super.layer, this.p, this.text, this.angle, this.size,
      {this.bold = false});
}

class PStroke extends Prim {
  final List<Offset> pts;
  final int color;
  final double width; // cm
  const PStroke(this.pts, this.color, this.width) : super(Layer.annot);
}

class PNote extends Prim {
  final Offset p; // top-left
  final String text;
  final int color;
  final double size; // cm
  const PNote(this.p, this.text, this.color, this.size) : super(Layer.annot);
}

class Drawing {
  final List<Prim> prims;
  final Rect bounds;
  Drawing(this.prims, this.bounds);
}

double upright(double a) {
  while (a > math.pi / 2) {
    a -= math.pi;
  }
  while (a <= -math.pi / 2) {
    a += math.pi;
  }
  return a;
}

/// What a drawing shows (ARCHITECTURE_PROPOSAL §5 render profiles).
/// survey: every measured wall length + chained and overall dimensions.
/// architectural: clean plan, chained and overall dimensions only.
enum DrawingProfile { survey, architectural }

Drawing buildDrawing(Project proj,
    {bool overallDims = true, DrawingProfile profile = DrawingProfile.survey}) {
  final bands = <Prim>[], fills = <Prim>[], walls = <Prim>[], masks = <Prim>[], lines = <Prim>[];
  final dims = <Prim>[], texts = <Prim>[];
  Rect? box;
  void grow(Offset p) {
    final r = Rect.fromLTWH(p.dx, p.dy, 0, 0);
    box = box == null ? r : box!.expandToInclude(r);
  }

  final apt = ApartmentGeometry.of(proj);
  for (var ri = 0; ri < proj.rooms.length; ri++) {
    final room = proj.rooms[ri];
    final g = apt.rooms[ri];
    if (!g.closed) {
      for (var i = 0; i + 1 < g.path.length; i++) {
        lines.add(PLine(Layer.sketch, g.path[i], g.path[i + 1]));
        grow(g.path[i]);
        grow(g.path[i + 1]);
      }
      continue;
    }
    final n = g.inner.length;
    fills.add(PPoly(Layer.roomFill, [g.inner]));
    bands.add(PPoly(Layer.wallFill, [g.outer, g.inner]));
    for (final p in g.outer) {
      grow(p);
    }

    // openings grouped per wall
    final byWall = <int, List<Opening>>{};
    for (final o in room.openings) {
      if (o.wall < 0 || o.wall >= n) continue;
      byWall.putIfAbsent(o.wall, () => []).add(o);
    }

    for (var i = 0; i < n; i++) {
      final a = g.inner[i], b = g.inner[(i + 1) % n];
      final u = g.dir(i);
      final nIn = g.nIn(i);
      final nOut = -nIn;
      final t = g.thick[i];
      final len = g.edgeLen(i);
      final oa = g.outer[i], ob = g.outer[(i + 1) % n];
      final ops = (byWall[i] ?? [])..sort((x, y) => x.offset.compareTo(y.offset));
      double sOf(Offset p) => (p - a).dx * u.dx + (p - a).dy * u.dy;

      // Shared stretches of this wall (ApartmentGeometry): the neighbour's
      // inner face is the other face of the same physical wall.
      final shares = apt.sharesOf(ri, i);
      double tAt(double s0, double s1) {
        for (final sh in shares) {
          if (s1 > sh.s0 + 0.5 && s0 < sh.s1 - 0.5) return sh.thickness;
        }
        return t;
      }

      // Openings of the neighbour in a shared stretch also cut this face.
      final partnerGaps = <(double, double)>[];
      for (final sh in shares) {
        final og = apt.rooms[sh.otherRoom];
        final ob0 = og.inner[sh.otherEdge];
        final ou = og.dir(sh.otherEdge);
        for (final o in proj.rooms[sh.otherRoom].openings) {
          if (o.wall != sh.otherEdge) continue;
          final x0 = sOf(ob0 + ou * o.offset), x1 = sOf(ob0 + ou * (o.offset + o.width));
          final lo = math.max(math.min(x0, x1), sh.s0), hi = math.min(math.max(x0, x1), sh.s1);
          if (hi - lo > 1) partnerGaps.add((lo, hi));
        }
      }

      // wall outlines split at gaps (DXF)
      void split(Offset base, double s0, double s1, List<(double, double)> gaps) {
        gaps.sort((x, y) => x.$1.compareTo(y.$1));
        var cur = s0;
        for (final gp in gaps) {
          final g0 = gp.$1.clamp(s0, s1).toDouble();
          final g1 = gp.$2.clamp(s0, s1).toDouble();
          if (g0 > cur) walls.add(PLine(Layer.walls, base + u * cur, base + u * g0));
          cur = math.max(cur, g1);
        }
        if (s1 > cur) walls.add(PLine(Layer.walls, base + u * cur, base + u * s1));
      }

      final openGaps = [for (final o in ops) (o.offset, o.offset + o.width)];
      split(a, 0, len, [...openGaps, ...partnerGaps]);
      // The outer face is not drawn where the wall is shared (no duplicates);
      // a share that reaches an end of the wall also hides the corner stub.
      split(a + nOut * t, sOf(oa), sOf(ob), [
        ...openGaps,
        for (final sh in shares)
          (sh.s0 <= 0.5 ? double.negativeInfinity : sh.s0, sh.s1 >= len - 0.5 ? double.infinity : sh.s1),
      ]);

      for (final o in ops) {
        final s0 = o.offset.clamp(0, len).toDouble();
        final s1 = (o.offset + o.width).clamp(0, len).toDouble();
        if (s1 - s0 < 1) continue;
        final te = tAt(s0, s1);
        final p0 = a + u * s0, p1 = a + u * s1;
        final q0 = p0 + nOut * te, q1 = p1 + nOut * te;
        masks.add(PPoly(Layer.mask, [
          [p0 - nOut * 0.8, p1 - nOut * 0.8, q1 + nOut * 0.8, q0 + nOut * 0.8]
        ]));
        walls.add(PLine(Layer.walls, p0, q0));
        walls.add(PLine(Layer.walls, p1, q1));
        final w = s1 - s0;
        switch (o.type) {
          case OpeningType.window:
            lines.add(PLine(Layer.windows, p0, p1));
            lines.add(PLine(Layer.windows, q0, q1));
            lines.add(PLine(Layer.windows, (p0 + q0) / 2, (p1 + q1) / 2));
            lines.add(PLine(Layer.windows, p0, q0));
            lines.add(PLine(Layer.windows, p1, q1));
            break;
          case OpeningType.door:
            final hingeInner = o.hingeAtStart ? p0 : p1;
            final h = o.swingIn ? hingeInner : hingeInner + nOut * te;
            final nSwing = o.swingIn ? nIn : nOut;
            final closedDir = o.hingeAtStart ? u : -u;
            lines.add(PLine(Layer.doors, h, h + nSwing * w));
            final st = math.atan2(nSwing.dy, nSwing.dx);
            final en = math.atan2(closedDir.dy, closedDir.dx);
            var sw = en - st;
            while (sw > math.pi) {
              sw -= 2 * math.pi;
            }
            while (sw < -math.pi) {
              sw += 2 * math.pi;
            }
            lines.add(PArc(Layer.doors, h, w, st, sw));
            break;
          case OpeningType.opening:
            break;
        }
      }

      // centre line (DXF reference); a shared wall is written once
      final cShares = apt.sharesOf(ri, i);
      if (cShares.every((s) => ri < s.otherRoom)) {
        final cOff = nOut * (g.thick[i] / 2);
        walls.add(PLine(Layer.centerline, a + cOff, b + cOff));
      }

      // wall length label (measured value), inside the room
      if (profile == DrawingProfile.architectural) continue;
      final mid = (a + b) / 2 + nIn * 20;
      final ang = upright(math.atan2(u.dy, u.dx));
      final measured = room.walls[i].length;
      final approx = room.walls[i].sketched ? '~' : '';
      texts.add(PText(Layer.dims, mid, '$approx${proj.fmtLen(measured)}', ang, TextSize.small));
    }

    final c = g.centroid;
    texts.add(PText(Layer.text, c - const Offset(0, 14), room.name, 0,
        TextSize.large,
        bold: true));
    texts.add(PText(Layer.text, c + const Offset(0, 16),
        '${g.area.toStringAsFixed(2)} m²', 0, TextSize.medium));
  }

  // structural columns
  final cols = <Prim>[];
  for (final c in proj.columns) {
    final o = c.outline();
    cols.add(PPoly(Layer.columns, [o]));
    for (var i = 0; i < o.length; i++) {
      cols.add(PLine(Layer.columns, o[i], o[(i + 1) % o.length]));
      grow(o[i]);
    }
  }

  // manual dimensions
  for (final d in proj.dimensions) {
    final ab = d.b - d.a;
    final l = ab.distance;
    if (l < 1) continue;
    final u = ab / l, n = Offset(-u.dy, u.dx);
    final a2 = d.a + n * d.offset, b2 = d.b + n * d.offset;
    dims.add(PLine(Layer.dims, a2, b2));
    if (d.offset.abs() > 2) {
      dims.add(PLine(Layer.dims, d.a + n * (d.offset.sign * 4), a2 + n * (d.offset.sign * 6)));
      dims.add(PLine(Layer.dims, d.b + n * (d.offset.sign * 4), b2 + n * (d.offset.sign * 6)));
    }
    const tick = 8.0;
    final tk = (u + n) * (tick / math.sqrt2);
    dims.add(PLine(Layer.dims, a2 - tk, a2 + tk));
    dims.add(PLine(Layer.dims, b2 - tk, b2 + tk));
    dims.add(PText(Layer.dims, (a2 + b2) / 2 + n * -15, proj.fmtLen(l),
        upright(math.atan2(u.dy, u.dx)), TextSize.small));
    grow(a2);
    grow(b2);
  }

  final b = box ?? const Rect.fromLTWH(0, 0, 500, 400);

  if (overallDims && box != null) {
    // Chained dimensions (every wall corner along each side) and the overall
    // dimension outside them (TECHNICAL_AUDIT E4).
    // Only corners on the top facade feed the top chain (and the left facade
    // the left chain); both wall faces, so it reads wall / room / wall / room.
    final xs = <double>{}, ys = <double>{};
    var tMax = 0.0;
    for (final g in apt.rooms) {
      for (final t in g.thick) {
        tMax = math.max(tMax, t);
      }
    }
    for (final g in apt.rooms) {
      if (!g.closed) continue;
      for (final q in [...g.outer, ...g.inner]) {
        if (q.dy <= b.top + tMax + 0.5) xs.add((q.dx * 2).roundToDouble() / 2);
        if (q.dx <= b.left + tMax + 0.5) ys.add((q.dy * 2).roundToDouble() / 2);
      }
    }
    _chain(dims, proj, xs.toList()..sort(), b.top - 38, horizontal: true, from: b.top);
    _chain(dims, proj, [b.left, b.right], b.top - 76, horizontal: true, from: b.top, big: true);
    _chain(dims, proj, ys.toList()..sort(), b.left - 38, horizontal: false, from: b.left);
    _chain(dims, proj, [b.top, b.bottom], b.left - 76, horizontal: false, from: b.left, big: true);
  }

  final annots = <Prim>[];
  Rect? abox;
  void agrow(Offset p) {
    final r = Rect.fromLTWH(p.dx, p.dy, 0, 0);
    abox = abox == null ? r : abox!.expandToInclude(r);
  }

  for (final s in proj.strokes) {
    if (s.pts.isEmpty) continue;
    annots.add(PStroke(s.pts, s.color, s.width));
    for (final q in s.pts) {
      agrow(q);
    }
  }
  for (final n in proj.notes) {
    if (n.text.trim().isEmpty) continue;
    annots.add(PNote(n.p, n.text, n.color, n.size));
    final lines = n.text.split('\n');
    final w = lines.fold<int>(0, (a, l) => math.max(a, l.length)) * n.size * 0.55;
    agrow(n.p);
    agrow(n.p + Offset(w, lines.length * n.size * 1.3));
  }

  var full = overallDims ? b.inflate(110) : b.inflate(30);
  if (abox != null) full = full.expandToInclude(abox!.inflate(20));
  // Wall bands first, then room floors: a thicker wall can never paint over
  // the neighbouring room (shared walls, ARCHITECTURE_PROPOSAL §4.3).
  return Drawing(
      [...bands, ...fills, ...walls, ...masks, ...cols, ...lines, ...dims, ...texts, ...annots], full);
}

/// One dimension chain: [at] is the line's y (horizontal) or x (vertical),
/// [from] the drawing edge the extension lines start near.
void _chain(List<Prim> out, Project proj, List<double> stops, double at,
    {required bool horizontal, required double from, bool big = false}) {
  // drop stops closer than 1 cm to the previous one
  final s = <double>[];
  for (final v in stops) {
    if (s.isEmpty || v - s.last >= 1) s.add(v);
  }
  if (s.length < 2) return;
  const tick = 10.0;
  Offset p(double along, double across) =>
      horizontal ? Offset(along, across) : Offset(across, along);
  out.add(PLine(Layer.dims, p(s.first, at), p(s.last, at)));
  for (final v in s) {
    final dir = at < from ? 1.0 : -1.0;
    out.add(PLine(Layer.dims, p(v, from - dir * 8), p(v, at - dir * 8)));
    out.add(PLine(Layer.dims, p(v, at) + Offset(-tick, tick), p(v, at) + Offset(tick, -tick)));
  }
  for (var i = 0; i + 1 < s.length; i++) {
    final len = s[i + 1] - s[i];
    if (len < 35 && !big) continue; // too short to label
    final mid = (s[i] + s[i + 1]) / 2;
    out.add(PText(Layer.dims, p(mid, at - 15), proj.fmtLen(len), horizontal ? 0 : -math.pi / 2,
        big ? TextSize.medium : TextSize.small));
  }
}
