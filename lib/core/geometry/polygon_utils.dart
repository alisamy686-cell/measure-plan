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
