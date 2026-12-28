import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../../models.dart';
import 'polygon_utils.dart';

/// Turns a freehand outline into room walls (PRD FR-02 method B).
/// The result is a geometric starting point only: every wall is marked
/// `sketched` until the user confirms its real length.
class SketchResult {
  final List<Offset> corners; // input space (px), simplified + squared
  final List<Wall> walls;
  const SketchResult(this.corners, this.walls);
}

class SketchRecognizer {
  /// Simplification tolerance and closing distance, in input units (px).
  final double epsilon, closeDistance;
  final double snapDeg; // turns within this of ±90° become exactly ±90°
  final double mergeDeg; // nearly straight corners are removed
  const SketchRecognizer({
    this.epsilon = 14,
    this.closeDistance = 60,
    this.snapDeg = 15,
    this.mergeDeg = 20,
  });

  /// [cmPerUnit] converts input units to centimetres. Lengths are rounded
  /// to [roundCm]. Returns null when no room shape can be read.
  SketchResult? recognize(List<Offset> stroke, {required double cmPerUnit, double roundCm = 5}) {
    if (stroke.length < 8) return null;
    final closed = (stroke.first - stroke.last).distance <= closeDistance;
    if (!closed) return null;
    var pts = _rdp([...stroke, stroke.first], epsilon);
    if (pts.length > 1 && (pts.first - pts.last).distance < 1e-6) pts.removeLast();
    pts = _mergeStraight(pts);
    if (pts.length < 3) return null;
    pts = _square(pts);
    pts = _mergeStraight(pts);
    if (pts.length < 3) return null;
    if (polygonPerimeter(pts) * cmPerUnit < 200) return null; // too small to be a room

    // walk the polygon clockwise on screen (y-down) for predictable walls
    if (signedArea2(pts) < 0) pts = pts.reversed.toList();
    // start at the top-left corner, like the shape presets
    var start = 0;
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i], b = pts[start];
      if (a.dy + a.dx < b.dy + b.dx) start = i;
    }
    pts = [...pts.sublist(start), ...pts.sublist(0, start)];

    final walls = <Wall>[];
    for (var i = 0; i < pts.length; i++) {
      final a = pts[i], b = pts[(i + 1) % pts.length], c = pts[(i + 2) % pts.length];
      final len = (b - a).distance * cmPerUnit;
      final h1 = math.atan2(b.dy - a.dy, b.dx - a.dx), h2 = math.atan2(c.dy - b.dy, c.dx - b.dx);
      var turn = (h2 - h1) * 180 / math.pi;
      while (turn > 180) {
        turn -= 360;
      }
      while (turn <= -180) {
        turn += 360;
      }
      walls.add(Wall(
        length: math.max(roundCm, (len / roundCm).roundToDouble() * roundCm),
        turn: (turn * 10).roundToDouble() / 10,
        sketched: true,
      ));
    }
    return SketchResult(pts, walls);
  }

  // Ramer–Douglas–Peucker
  static List<Offset> _rdp(List<Offset> p, double eps) {
    if (p.length < 3) return [...p];
    var maxD = 0.0;
    var idx = 0;
    for (var i = 1; i < p.length - 1; i++) {
      final d = _segDist(p[i], p.first, p.last);
      if (d > maxD) {
        maxD = d;
        idx = i;
      }
    }
    if (maxD <= eps) return [p.first, p.last];
    final left = _rdp(p.sublist(0, idx + 1), eps);
    final right = _rdp(p.sublist(idx), eps);
    return [...left.sublist(0, left.length - 1), ...right];
  }

  static double _segDist(Offset q, Offset a, Offset b) {
    final ab = b - a;
    final l2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (l2 == 0) return (q - a).distance;
    final t = (((q - a).dx * ab.dx + (q - a).dy * ab.dy) / l2).clamp(0.0, 1.0);
    return (q - (a + ab * t)).distance;
  }

  List<Offset> _mergeStraight(List<Offset> p) {
    var pts = [...p];
    var changed = true;
    while (changed && pts.length > 3) {
      changed = false;
      for (var i = 0; i < pts.length; i++) {
        final a = pts[(i - 1 + pts.length) % pts.length], b = pts[i], c = pts[(i + 1) % pts.length];
        final h1 = math.atan2(b.dy - a.dy, b.dx - a.dx), h2 = math.atan2(c.dy - b.dy, c.dx - b.dx);
        var d = ((h2 - h1) * 180 / math.pi).abs() % 360;
        if (d > 180) d = 360 - d;
        if (d < mergeDeg || (b - a).distance < epsilon || (c - b).distance < epsilon) {
          pts.removeAt(i);
          changed = true;
          break;
        }
      }
    }
    return pts;
  }

  /// Makes near-horizontal / near-vertical edges exact by moving corners to
  /// the intersection of the squared lines.
  List<Offset> _square(List<Offset> p) {
    final n = p.length;
    // each edge as a line through its midpoint with a (possibly snapped) direction
    final mids = <Offset>[], dirs = <Offset>[];
    for (var i = 0; i < n; i++) {
      final a = p[i], b = p[(i + 1) % n];
      var ang = math.atan2(b.dy - a.dy, b.dx - a.dx) * 180 / math.pi;
      final nearest = (ang / 90).roundToDouble() * 90;
      if ((ang - nearest).abs() <= snapDeg) ang = nearest;
      final r = ang * math.pi / 180;
      mids.add((a + b) / 2);
      dirs.add(Offset(math.cos(r), math.sin(r)));
    }
    final out = <Offset>[];
    for (var i = 0; i < n; i++) {
      final j = (i - 1 + n) % n; // previous edge
      final q = _intersect(mids[j], dirs[j], mids[i], dirs[i]);
      out.add(q ?? p[i]);
    }
    return out;
  }

  static Offset? _intersect(Offset p, Offset r, Offset q, Offset s) {
    final den = r.dx * s.dy - r.dy * s.dx;
    if (den.abs() < 1e-9) return null;
    final t = ((q.dx - p.dx) * s.dy - (q.dy - p.dy) * s.dx) / den;
    return p + r * t;
  }
}
