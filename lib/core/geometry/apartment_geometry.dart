import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../../models.dart';
import 'polygon_utils.dart';

/// One wall segment shared by two rooms: room A's edge [edgeA] faces room B's
/// edge [edgeB] across a gap of [thickness] cm, over [s0]..[s1] measured along
/// A's edge from its start (ARCHITECTURE_PROPOSAL §4.3).
class SharedWall {
  final int roomA, edgeA, roomB, edgeB;
  final double s0, s1; // along A's edge
  final double b0, b1; // the same interval along B's edge
  final double thickness;
  const SharedWall(this.roomA, this.edgeA, this.roomB, this.edgeB, this.s0, this.s1,
      this.b0, this.b1, this.thickness);
}

enum IssueKind { overlap, gap, openRoom, misclosure }

class GeomIssue {
  final IssueKind kind;
  final List<int> rooms;
  final Offset at; // where to show a marker (model cm)
  final String simple; // plain wording (Simple mode)
  final String pro; // technical wording
  const GeomIssue(this.kind, this.rooms, this.at, this.simple, this.pro);
}

/// A shared interval seen from one room's edge.
class EdgeShare {
  final double s0, s1, thickness;
  final int otherRoom, otherEdge;
  final bool otherIsA;
  const EdgeShare(this.s0, this.s1, this.thickness, this.otherRoom, this.otherEdge, this.otherIsA);
}

/// Apartment-level geometry built from the per-room RoomGeom results.
/// Room polygons, areas and perimeters are never changed here: shared walls
/// are topology + rendering only.
class ApartmentGeometry {
  static const angleTolDeg = 1.0;
  static const thicknessTol = 3.0; // cm
  static const minOverlap = 20.0; // cm
  static const maxGap = 60.0; // cm: farther apart is "not neighbours"

  final List<RoomGeom> rooms;
  final List<SharedWall> shared;
  final List<GeomIssue> issues;

  /// room index -> edge index -> shared intervals on that edge.
  final Map<int, Map<int, List<EdgeShare>>> byEdge;

  ApartmentGeometry._(this.rooms, this.shared, this.issues, this.byEdge);

  List<EdgeShare> sharesOf(int room, int edge) => byEdge[room]?[edge] ?? const [];

  double get netArea => rooms.fold(0.0, (s, g) => s + g.area);

  static double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;

  factory ApartmentGeometry.of(Project p) {
    final gs = [for (final r in p.rooms) RoomGeom.of(r, p)];
    final shared = <SharedWall>[];
    final issues = <GeomIssue>[];
    final cosTol = math.cos(angleTolDeg * math.pi / 180);

    for (var i = 0; i < gs.length; i++) {
      final g = gs[i];
      if (!g.closed) {
        if (g.room.walls.isNotEmpty) {
          issues.add(GeomIssue(IssueKind.openRoom, [i], g.centroid,
              '"${g.room.name}" is not finished – its walls do not close yet.',
              '${g.room.name}: open polygon (${g.room.walls.length} walls).'));
        }
        continue;
      }
      if (g.misclosure > 5) {
        issues.add(GeomIssue(IssueKind.misclosure, [i], g.centroid,
            '"${g.room.name}" does not close by ${g.misclosure.toStringAsFixed(1)} cm – re-measure its walls.',
            '${g.room.name}: misclosure ${g.misclosure.toStringAsFixed(1)} cm.'));
      }
    }

    for (var a = 0; a < gs.length; a++) {
      final ga = gs[a];
      if (!ga.closed) continue;
      for (var b = a + 1; b < gs.length; b++) {
        final gb = gs[b];
        if (!gb.closed) continue;

        // ---- overlap: any proper edge crossing, or interior points inside the other
        if (_overlaps(ga, gb)) {
          issues.add(GeomIssue(IssueKind.overlap, [a, b], (ga.centroid + gb.centroid) / 2,
              '"${ga.room.name}" and "${gb.room.name}" overlap. Move one of them.',
              'Overlap: ${ga.room.name} / ${gb.room.name}.'));
          continue;
        }

        // ---- facing edges: shared walls and suspicious gaps
        for (var i = 0; i < ga.inner.length; i++) {
          final la = ga.edgeLen(i);
          if (la < 1) continue;
          final a0 = ga.inner[i];
          final ua = ga.dir(i);
          final nOutA = -ga.nIn(i);
          for (var j = 0; j < gb.inner.length; j++) {
            final lb = gb.edgeLen(j);
            if (lb < 1) continue;
            final ub = gb.dir(j);
            if (_dot(ua, ub) > -cosTol) continue; // not antiparallel
            final b0 = gb.inner[j], b1 = gb.inner[(j + 1) % gb.inner.length];
            final d = _dot(b0 - a0, nOutA); // gap between the inner faces
            if (d <= 0.5 || d > maxGap) continue;
            // B must face A (its outward normal points back at A)
            if (_dot(-gb.nIn(j), nOutA) > -cosTol) continue;
            final sb0 = _dot(b0 - a0, ua), sb1 = _dot(b1 - a0, ua);
            final s0 = math.max(0.0, math.min(sb0, sb1));
            final s1 = math.min(la, math.max(sb0, sb1));
            if (s1 - s0 < minOverlap) continue;
            final t = math.max(ga.thick[i], gb.thick[j]);
            if (d <= t + thicknessTol) {
              // the same interval measured along B's edge
              final pa = a0 + ua * s0, pb = a0 + ua * s1;
              final q0 = _dot(pa - b0, ub), q1 = _dot(pb - b0, ub);
              shared.add(SharedWall(a, i, b, j, s0, s1, math.min(q0, q1), math.max(q0, q1), d));
            } else if (d <= 2 * t + 20) {
              issues.add(GeomIssue(IssueKind.gap, [a, b], a0 + ua * ((s0 + s1) / 2) + nOutA * (d / 2),
                  'There is a ${d.toStringAsFixed(0)} cm gap between "${ga.room.name}" and "${gb.room.name}". '
                      'If they share a wall, drag one closer (snap will join them).',
                  'Gap ${d.toStringAsFixed(1)} cm between ${ga.room.name} W${i + 1} and ${gb.room.name} W${j + 1} '
                      '(wall thickness ${t.toStringAsFixed(0)} cm).'));
            }
          }
        }
      }
    }

    final byEdge = <int, Map<int, List<EdgeShare>>>{};
    void add(int r, int e, EdgeShare s) =>
        byEdge.putIfAbsent(r, () => {}).putIfAbsent(e, () => []).add(s);
    for (final s in shared) {
      add(s.roomA, s.edgeA, EdgeShare(s.s0, s.s1, s.thickness, s.roomB, s.edgeB, false));
      add(s.roomB, s.edgeB, EdgeShare(s.b0, s.b1, s.thickness, s.roomA, s.edgeA, true));
    }
    return ApartmentGeometry._(gs, shared, issues, byEdge);
  }

  static bool _overlaps(RoomGeom ga, RoomGeom gb) {
    final a = ga.inner, b = gb.inner;
    for (var i = 0; i < a.length; i++) {
      final p1 = a[i], p2 = a[(i + 1) % a.length];
      for (var j = 0; j < b.length; j++) {
        if (_cross(p1, p2, b[j], b[(j + 1) % b.length])) return true;
      }
    }
    // Rooms can overlap without any proper crossing (edges lying on each
    // other's lines), so also test points just inside each room.
    bool inside(List<Offset> poly, Offset q) {
      if (!pointInPolygon(poly, q)) return false;
      for (var k = 0; k < poly.length; k++) {
        if (_segDist(q, poly[k], poly[(k + 1) % poly.length]) < 0.5) return false;
      }
      return true;
    }

    Iterable<Offset> probes(RoomGeom g) sync* {
      for (var i = 0; i < g.inner.length; i++) {
        final p0 = g.inner[i], p1 = g.inner[(i + 1) % g.inner.length];
        final n = g.nIn(i) * 1.5;
        for (final f in const [0.05, 0.5, 0.95]) {
          yield Offset.lerp(p0, p1, f)! + n;
        }
      }
      yield g.centroid;
    }

    return probes(gb).any((q) => inside(a, q)) || probes(ga).any((q) => inside(b, q));
  }

  /// Proper crossing of two segments (touching / collinear do not count).
  static bool _cross(Offset p1, Offset p2, Offset p3, Offset p4) {
    double o(Offset a, Offset b, Offset c) =>
        (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
    const eps = 1e-6;
    final d1 = o(p3, p4, p1), d2 = o(p3, p4, p2), d3 = o(p1, p2, p3), d4 = o(p1, p2, p4);
    return ((d1 > eps && d2 < -eps) || (d1 < -eps && d2 > eps)) &&
        ((d3 > eps && d4 < -eps) || (d3 < -eps && d4 > eps));
  }

  static double _segDist(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final l2 = _dot(ab, ab);
    if (l2 == 0) return (p - a).distance;
    final t = (_dot(p - a, ab) / l2).clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }
}
