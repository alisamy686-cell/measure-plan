import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Pure polygon helpers used by RoomGeom (moved out unchanged, so results are
/// bit-identical; see test/baseline_test.dart). Model space: cm, y-down.

/// Twice the signed area (shoelace). Positive = clockwise on screen (y-down).
double signedArea2(List<Offset> v) {
  double s = 0;
  for (var i = 0; i < v.length; i++) {
    final a = v[i], b = v[(i + 1) % v.length];
    s += a.dx * b.dy - b.dx * a.dy;
  }
  return s;
}

double polygonPerimeter(List<Offset> v) {
  double per = 0;
  for (var i = 0; i < v.length; i++) {
    per += (v[(i + 1) % v.length] - v[i]).distance;
  }
  return per;
}

/// Offsets every edge outwards by its own thickness and intersects
/// neighbouring offset lines. [orient] is +1 / -1 from the signed area.
List<Offset> offsetPolygon(List<Offset> v, List<double> t, double orient) {
  final n = v.length;
  Offset nOut(int i) {
    final d = v[(i + 1) % n] - v[i];
    final l = d.distance == 0 ? 1.0 : d.distance;
    return Offset(d.dy, -d.dx) / l * orient;
  }

  final out = <Offset>[];
  for (var i = 0; i < n; i++) {
    final p = (i - 1 + n) % n;
    final a1 = v[p] + nOut(p) * t[p];
    final d1 = v[i] - v[p];
    final a2 = v[i] + nOut(i) * t[i];
    final d2 = v[(i + 1) % n] - v[i];
    final cross = d1.dx * d2.dy - d1.dy * d2.dx;
    Offset q;
    if (cross.abs() < 1e-6) {
      q = a2;
    } else {
      final w = a2 - a1;
      final s = (w.dx * d2.dy - w.dy * d2.dx) / cross;
      q = a1 + d1 * s;
      final maxT = math.max(t[p], t[i]);
      if ((q - v[i]).distance > maxT * 4) q = a2; // very sharp corner
    }
    out.add(q);
  }
  return out;
}

/// Area centroid of a simple polygon (falls back to the first vertex).
Offset polygonCentroid(List<Offset> v) {
  double a = 0, cx = 0, cy = 0;
  for (var i = 0; i < v.length; i++) {
    final p = v[i], q = v[(i + 1) % v.length];
    final c = p.dx * q.dy - q.dx * p.dy;
    a += c;
    cx += (p.dx + q.dx) * c;
    cy += (p.dy + q.dy) * c;
  }
  if (a.abs() < 1e-9) return v.first;
  return Offset(cx / (3 * a), cy / (3 * a));
}

/// Even-odd ray casting.
bool pointInPolygon(List<Offset> poly, Offset p) {
  if (poly.length < 3) return false;
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i], b = poly[j];
    if ((a.dy > p.dy) != (b.dy > p.dy) &&
        p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
      inside = !inside;
    }
  }
  return inside;
}

/// A problem in a room outline (V2 prompt §4 A). Index = vertex or edge.
class PolyIssue {
  final String kind; // tooFew | zeroEdge | duplicate | selfIntersection | zeroArea | invalid
  final int index;
  final String message;
  const PolyIssue(this.kind, this.index, this.message);
  @override
  String toString() => '$kind@$index';
}

/// Checks a closed outline: at least 3 unique corners, no zero-length or
/// duplicate edges, finite numbers, non-zero area and no self-intersection.
List<PolyIssue> polygonIssues(List<Offset> v, {double minEdge = 0.5}) {
  final out = <PolyIssue>[];
  final n = v.length;
  for (var i = 0; i < n; i++) {
    if (!v[i].dx.isFinite || !v[i].dy.isFinite) {
      out.add(PolyIssue('invalid', i, 'Corner ${i + 1} has an invalid position.'));
      return out;
    }
  }
  final unique = <String>{for (final p in v) '${p.dx.toStringAsFixed(1)},${p.dy.toStringAsFixed(1)}'};
  if (unique.length < 3) {
    out.add(const PolyIssue('tooFew', 0, 'A room needs at least 3 different corners.'));
    return out;
  }
  for (var i = 0; i < n; i++) {
    if ((v[(i + 1) % n] - v[i]).distance < minEdge) {
      out.add(PolyIssue('zeroEdge', i, 'Wall ${i + 1} has no length (two corners on top of each other).'));
    }
  }
  if (signedArea2(v).abs() / 2 < 1) {
    out.add(const PolyIssue('zeroArea', 0, 'The room has no area.'));
  }
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      // skip neighbouring edges (they share a corner)
      if (j == i + 1 || (i == 0 && j == n - 1)) continue;
      if (segmentsCross(v[i], v[(i + 1) % n], v[j], v[(j + 1) % n])) {
        out.add(PolyIssue('selfIntersection', i, 'Walls ${i + 1} and ${j + 1} cross each other.'));
      }
    }
  }
  return out;
}

/// True when the segments p1-p2 and p3-p4 intersect (including touching,
/// excluding parallel overlap handled as touching).
bool segmentsCross(Offset p1, Offset p2, Offset p3, Offset p4) {
  double o(Offset a, Offset b, Offset c) => (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
  bool on(Offset a, Offset b, Offset c) =>
      math.min(a.dx, b.dx) - 1e-9 <= c.dx && c.dx <= math.max(a.dx, b.dx) + 1e-9 &&
      math.min(a.dy, b.dy) - 1e-9 <= c.dy && c.dy <= math.max(a.dy, b.dy) + 1e-9;
  const eps = 1e-9;
  final d1 = o(p3, p4, p1), d2 = o(p3, p4, p2), d3 = o(p1, p2, p3), d4 = o(p1, p2, p4);
  if (((d1 > eps && d2 < -eps) || (d1 < -eps && d2 > eps)) &&
      ((d3 > eps && d4 < -eps) || (d3 < -eps && d4 > eps))) {
    return true;
  }
  if (d1.abs() <= eps && on(p3, p4, p1)) return true;
  if (d2.abs() <= eps && on(p3, p4, p2)) return true;
  if (d3.abs() <= eps && on(p1, p2, p3)) return true;
  if (d4.abs() <= eps && on(p1, p2, p4)) return true;
  return false;
}

/// Closest point on segment a-b to p, and its parameter t in [0, 1].
(Offset, double) nearestOnSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final l2 = ab.dx * ab.dx + ab.dy * ab.dy;
  if (l2 == 0) return (a, 0);
  final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / l2).clamp(0.0, 1.0);
  return (a + ab * t, t);
}
