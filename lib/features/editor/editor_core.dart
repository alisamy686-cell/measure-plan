import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../../core/geometry/apartment_geometry.dart';
import '../../core/geometry/polygon_utils.dart';
import '../../models.dart';

/// What a touch landed on, in the V2 priority order:
/// corner > dimension label > opening > shared-wall suggestion > wall >
/// column > manual dimension > room > note (handled by the screen).
enum HitKind { corner, wallLabel, plus, opening, suggestion, wall, column, dimension, room }

class Hit {
  final HitKind kind;
  final Room? room;
  final int index; // corner / wall index
  final Opening? opening;
  final StructColumn? column;
  final DimensionNote? dimension;
  final SharedWall? suggestion;
  const Hit(this.kind,
      {this.room, this.index = -1, this.opening, this.column, this.dimension, this.suggestion});
}

/// Current selection on the plan. Exactly one primary thing, plus an
/// optional set of rooms for multi-select.
class EditorSelection {
  Room? room;
  int? wall;
  int? corner;
  Opening? opening;
  StructColumn? column;
  DimensionNote? dimension;
  final Set<Room> multi = {};

  bool get isEmpty =>
      room == null && column == null && dimension == null && multi.isEmpty;

  void clear() {
    room = null;
    wall = null;
    corner = null;
    opening = null;
    column = null;
    dimension = null;
    multi.clear();
  }

  void selectRoom(Room? r) {
    clear();
    room = r;
  }

  /// Drops references to objects that no longer exist (after undo, delete).
  void prune(Project p) {
    if (room != null && !p.rooms.contains(room)) clear();
    final r = room;
    if (r != null) {
      if (wall != null && wall! >= r.walls.length) wall = null;
      if (corner != null && corner! >= r.walls.length) corner = null;
      if (opening != null && !r.openings.contains(opening)) opening = null;
    }
    if (column != null && !p.columns.contains(column)) column = null;
    if (dimension != null && !p.dimensions.contains(dimension)) dimension = null;
    multi.removeWhere((x) => !p.rooms.contains(x));
  }
}

double segDist(Offset p, Offset a, Offset b) => (p - nearestOnSegment(p, a, b).$1).distance;

/// Where a wall's length label sits (same rule as [buildDrawing]).
Offset wallLabelAt(RoomGeom g, int i) {
  final a = g.inner[i], b = g.inner[(i + 1) % g.inner.length];
  return (a + b) / 2 + g.nIn(i) * 20;
}

/// The "+" handle of a selected wall: outside the wall band, a fixed
/// screen distance away so it never covers the length label.
Offset plusHandleAt(RoomGeom g, int i, double scale) {
  final a = g.inner[i], b = g.inner[(i + 1) % g.inner.length];
  return (a + b) / 2 - g.nIn(i) * (g.thick[i] + 26 / scale);
}

/// Corners of an opening's wall band (inner face p0,p1 then outer face).
List<Offset> openingQuad(RoomGeom g, Opening o) {
  final i = o.wall;
  final a = g.inner[i], b = g.inner[(i + 1) % g.inner.length];
  final d = b - a, l = d.distance == 0 ? 1.0 : d.distance;
  final u = d / l, nOut = -g.nIn(i);
  final p0 = a + u * o.offset, p1 = a + u * (o.offset + o.width);
  final t = g.thick[i];
  return [p0, p1, p1 + nOut * t, p0 + nOut * t];
}

/// Label position of a manual dimension.
Offset dimensionLabelAt(DimensionNote d) {
  final ab = d.b - d.a;
  final l = ab.distance == 0 ? 1.0 : ab.distance;
  final n = Offset(-ab.dy, ab.dx) / l;
  return (d.a + d.b) / 2 + n * (d.offset - 15);
}

/// Hit test in world cm. [tol] is the touch tolerance in cm (24 dp / scale).
Hit? hitTest(Project p, ApartmentGeometry apt, Offset w, double tol, double scale,
    EditorSelection sel) {
  final selRoom = sel.room;
  // 1. corners of the selected room
  if (selRoom != null && p.rooms.contains(selRoom)) {
    final g = RoomGeom.of(selRoom, p);
    if (g.closed) {
      var best = -1;
      var bestD = tol;
      for (var k = 0; k < g.inner.length; k++) {
        final d = (g.inner[k] - w).distance;
        if (d <= bestD) {
          best = k;
          bestD = d;
        }
      }
      if (best >= 0) return Hit(HitKind.corner, room: selRoom, index: best);
      // "+" on the selected wall
      final sw = sel.wall;
      if (sw != null && sw < g.inner.length &&
          (plusHandleAt(g, sw, scale) - w).distance <= tol) {
        return Hit(HitKind.plus, room: selRoom, index: sw);
      }
    }
  }
  // 2. wall length labels (all rooms). A label wins over an opening,
  // suggestion or wall only when it is nearer to the touch: zoomed out, a
  // label and its wall are within one finger of each other.
  final labelTol = math.max(16.0, tol * 0.5);
  Hit? label;
  var dLabel = double.infinity;
  for (final g in apt.rooms.reversed) {
    if (!g.closed) continue;
    for (var i = 0; i < g.inner.length; i++) {
      final d = (wallLabelAt(g, i) - w).distance;
      if (d <= labelTol && d < dLabel) {
        dLabel = d;
        label = Hit(HitKind.wallLabel, room: g.room, index: i);
      }
    }
  }
  // 3. openings (distance 0 inside the band)
  for (final g in apt.rooms.reversed) {
    if (!g.closed) continue;
    for (final o in g.room.openings) {
      if (o.wall < 0 || o.wall >= g.inner.length) continue;
      final q = openingQuad(g, o);
      final d = pointInPolygon(q, w) ? 0.0 : math.min(segDist(w, q[0], q[1]), segDist(w, q[2], q[3]));
      if (d <= tol / 2 && d < dLabel) {
        return Hit(HitKind.opening, room: g.room, index: o.wall, opening: o);
      }
    }
  }
  // 4. shared-wall suggestions
  for (final s in apt.suggestions) {
    final (a, b) = suggestionSegment(apt, s);
    final d = segDist(w, a, b);
    if (d <= tol && d < dLabel) return Hit(HitKind.suggestion, suggestion: s);
  }
  // 5. walls (distance from the band, 0 inside it)
  Hit? wall;
  var dWall = double.infinity;
  for (final g in apt.rooms.reversed) {
    if (!g.closed) continue;
    for (var i = 0; i < g.inner.length; i++) {
      final a = g.inner[i], b = g.inner[(i + 1) % g.inner.length];
      final mid = -g.nIn(i) * (g.thick[i] / 2);
      final d = math.max(0.0, segDist(w, a + mid, b + mid) - g.thick[i] / 2);
      if (d <= tol / 3 && d < dWall) {
        dWall = d;
        wall = Hit(HitKind.wall, room: g.room, index: i);
      }
    }
  }
  if (wall != null && dWall < dLabel) return wall;
  if (label != null) return label;
  // 6. columns
  for (final c in p.columns.reversed) {
    final o = c.outline();
    if (pointInPolygon(o, w)) return Hit(HitKind.column, column: c);
    for (var i = 0; i < o.length; i++) {
      if (segDist(w, o[i], o[(i + 1) % o.length]) <= tol / 2) return Hit(HitKind.column, column: c);
    }
  }
  // 7. manual dimensions
  for (final d in p.dimensions.reversed) {
    if ((dimensionLabelAt(d) - w).distance <= tol) return Hit(HitKind.dimension, dimension: d);
  }
  // 8. rooms
  for (final g in apt.rooms.reversed) {
    if (g.contains(w)) return Hit(HitKind.room, room: g.room);
  }
  return null;
}

/// The middle line of the gap of a suggested shared wall (world cm).
(Offset, Offset) suggestionSegment(ApartmentGeometry apt, SharedWall s) {
  final g = apt.rooms[s.roomA];
  final a = g.inner[s.edgeA], b = g.inner[(s.edgeA + 1) % g.inner.length];
  final d = b - a, l = d.distance == 0 ? 1.0 : d.distance;
  final u = d / l, off = -g.nIn(s.edgeA) * (s.thickness / 2);
  return (a + u * s.s0 + off, a + u * s.s1 + off);
}

// --------------------------------------------------------------- snapping

enum SnapKind { none, grid, endpoint, midpoint, alignX, alignY, alignXY, angle }

class PointSnap {
  final Offset p;
  final SnapKind kind;
  final List<(Offset, Offset)> guides; // dashed guide lines (world)
  const PointSnap(this.p, this.kind, [this.guides = const []]);

  String get label => switch (kind) {
        SnapKind.endpoint => 'corner',
        SnapKind.midpoint => 'middle',
        SnapKind.alignX || SnapKind.alignY || SnapKind.alignXY => 'aligned',
        SnapKind.angle => 'angle',
        SnapKind.grid => 'grid',
        SnapKind.none => '',
      };
}

/// Snaps a drawing point. Order: endpoint, midpoint, alignment (x and/or
/// y, which also gives intersections of two alignments), angle from the
/// previous point (15° steps), grid. [tol] in cm.
PointSnap snapPoint(Offset w, {
  required List<Offset> endpoints,
  required List<Offset> midpoints,
  Offset? previous,
  double tol = 12,
  double grid = 1,
}) {
  Offset? best;
  var bestD = tol;
  for (final q in endpoints) {
    final d = (q - w).distance;
    if (d <= bestD) {
      best = q;
      bestD = d;
    }
  }
  if (best != null) return PointSnap(best, SnapKind.endpoint);
  bestD = tol;
  for (final q in midpoints) {
    final d = (q - w).distance;
    if (d <= bestD) {
      best = q;
      bestD = d;
    }
  }
  if (best != null) return PointSnap(best, SnapKind.midpoint);

  // alignment with any known point
  final refs = [...endpoints, ...?(previous == null ? null : [previous])];
  Offset? ax, ay;
  var dx = tol, dy = tol;
  for (final q in refs) {
    if ((q.dx - w.dx).abs() <= dx) {
      dx = (q.dx - w.dx).abs();
      ax = q;
    }
    if ((q.dy - w.dy).abs() <= dy) {
      dy = (q.dy - w.dy).abs();
      ay = q;
    }
  }
  if (ax != null || ay != null) {
    final x = ax?.dx ?? _round(w.dx, grid), y = ay?.dy ?? _round(w.dy, grid);
    final p = Offset(x, y);
    return PointSnap(
        p,
        ax != null && ay != null
            ? SnapKind.alignXY
            : ax != null
                ? SnapKind.alignX
                : SnapKind.alignY,
        [if (ax != null) (ax, p), if (ay != null) (ay, p)]);
  }

  // angle from the previous point
  if (previous != null) {
    final v = w - previous;
    final len = v.distance;
    if (len > tol) {
      final ang = math.atan2(v.dy, v.dx);
      const step = math.pi / 12; // 15°
      final snapped = (ang / step).roundToDouble() * step;
      if ((ang - snapped).abs() * len <= tol) {
        final l = _round(len, grid);
        final p = previous + Offset(math.cos(snapped), math.sin(snapped)) * l;
        return PointSnap(p, SnapKind.angle, [(previous, p)]);
      }
    }
  }
  if (grid > 0) {
    return PointSnap(Offset(_round(w.dx, grid), _round(w.dy, grid)), SnapKind.grid);
  }
  return PointSnap(w, SnapKind.none);
}

double _round(double v, double step) => step <= 0 ? v : (v / step).roundToDouble() * step;

/// Snap targets from the rooms on the plan (world cm).
({List<Offset> endpoints, List<Offset> midpoints}) snapTargets(ApartmentGeometry apt,
    {Room? except}) {
  final e = <Offset>[], m = <Offset>[];
  for (final g in apt.rooms) {
    if (!g.closed || identical(g.room, except)) continue;
    for (final pts in [g.inner, g.outer]) {
      for (var i = 0; i < pts.length; i++) {
        e.add(pts[i]);
        m.add((pts[i] + pts[(i + 1) % pts.length]) / 2);
      }
    }
  }
  return (endpoints: e, midpoints: m);
}

// --------------------------------------------------------------- overlay

/// Screen-only editor graphics for [PlanPainter] (world cm, painted with
/// screen-constant sizes).
class EditorOverlay {
  final List<Offset> corners;
  final int? activeCorner;
  final (Offset, Offset)? wall;
  final Offset? plus;
  final List<Offset>? opening;
  final List<Offset>? column;
  final (Offset, Offset)? dimension;
  final List<List<Offset>> multi;
  final List<(Offset, Offset)> suggestions;
  final List<Offset> draft; // point-by-point room in progress
  final Offset? cursor;
  final List<(Offset, Offset)> guides;
  final bool closeHint;
  final String? cursorLabel;

  const EditorOverlay({
    this.corners = const [],
    this.activeCorner,
    this.wall,
    this.plus,
    this.opening,
    this.column,
    this.dimension,
    this.multi = const [],
    this.suggestions = const [],
    this.draft = const [],
    this.cursor,
    this.guides = const [],
    this.closeHint = false,
    this.cursorLabel,
  });
}

/// "4.5" with the metre unit → 450 cm; "450" cm → 450. Null if invalid.
double? parseLength(String text, {required bool metres}) {
  var t = text.trim().replaceAll(',', '.').replaceAll('٫', '.');
  const ar = '٠١٢٣٤٥٦٧٨٩';
  for (var i = 0; i < 10; i++) {
    t = t.replaceAll(ar[i], '$i');
  }
  var m = metres;
  if (t.endsWith('cm')) {
    t = t.substring(0, t.length - 2).trim();
    m = false;
  } else if (t.endsWith('m')) {
    t = t.substring(0, t.length - 1).trim();
    m = true;
  }
  final v = double.tryParse(t);
  if (v == null || !v.isFinite || v <= 0) return null;
  return m ? v * 100 : v;
}
