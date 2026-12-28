import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../../models.dart';
import 'polygon_utils.dart';

/// One wall segment shared by two rooms: room A's edge [edgeA] faces room B's
/// edge [edgeB] across a gap of [thickness] cm, over [s0]..[s1] measured along
/// A's edge from its start (ARCHITECTURE_PROPOSAL §4.3).
/// How a facing pair was classified (V2 D5).
enum ShareState {
  auto, // gap equals the wall thickness (±0.5 cm): one wall, no question needed
  confirmed, // the user joined them (SharedWallLink)
  suggested, // within tolerance but not exact: shown as a suggestion only
}

class SharedWall {
  final int roomA, edgeA, roomB, edgeB;
  final double s0, s1; // along A's edge
  final double b0, b1; // the same interval along B's edge
  final double thickness; // the measured gap between the inner faces
  final ShareState state;
  final SharedWallLink? link;
  const SharedWall(this.roomA, this.edgeA, this.roomB, this.edgeB, this.s0, this.s1,
      this.b0, this.b1, this.thickness,
      {this.state = ShareState.auto, this.link});

  /// Drawn as one physical wall (suggestions are not).
  bool get joined => state != ShareState.suggested;
}

enum IssueKind { overlap, gap, openRoom, misclosure, invalidShape, brokenLink, thicknessMismatch }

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
  final List<SharedWall> shared; // joined (auto + confirmed)
  final List<SharedWall> suggestions; // waiting for the user
  final List<GeomIssue> issues;

  /// room index -> edge index -> shared intervals on that edge.
  final Map<int, Map<int, List<EdgeShare>>> byEdge;

  ApartmentGeometry._(this.rooms, this.shared, this.suggestions, this.issues, this.byEdge);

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
      for (final pi in g.issues) {
        issues.add(GeomIssue(IssueKind.invalidShape, [i], g.inner[pi.index.clamp(0, g.inner.length - 1)],
            '"${g.room.name}": ${pi.message}', '${g.room.name}: ${pi.kind} at ${pi.index + 1}.'));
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
            final wa = ga.room.walls[i].id, wb = gb.room.walls[j].id;
            final link = p.links
                .where((l) => l.matches(ga.room.id, wa, gb.room.id, wb))
                .firstOrNull;
            if (link?.status == LinkStatus.rejected) continue;
            if (d <= t + thicknessTol || link?.status == LinkStatus.confirmed && d <= maxGap) {
              // the same interval measured along B's edge
              final pa = a0 + ua * s0, pb = a0 + ua * s1;
              final q0 = _dot(pa - b0, ub), q1 = _dot(pb - b0, ub);
              final state = link != null
                  ? ShareState.confirmed
                  : ((d - ga.thick[i]).abs() <= 0.5 || (d - gb.thick[j]).abs() <= 0.5)
                      ? ShareState.auto
                      : ShareState.suggested;
              shared.add(SharedWall(a, i, b, j, s0, s1, math.min(q0, q1), math.max(q0, q1), d,
                  state: state, link: link));
              if (state != ShareState.suggested && (ga.thick[i] - gb.thick[j]).abs() > 0.5) {
                issues.add(GeomIssue(IssueKind.thicknessMismatch, [a, b], a0 + ua * ((s0 + s1) / 2),
                    '"${ga.room.name}" and "${gb.room.name}" give their shared wall different thicknesses.',
                    'Thickness mismatch on shared wall ${ga.room.name} W${i + 1} '
                        '(${ga.thick[i].toStringAsFixed(0)}) / ${gb.room.name} W${j + 1} '
                        '(${gb.thick[j].toStringAsFixed(0)}); gap ${d.toStringAsFixed(1)} cm.'));
              }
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

    // confirmed links whose walls no longer face each other
    for (final l in p.links.where((l) => l.status == LinkStatus.confirmed)) {
      final found = shared.any((s) => s.link == l);
      if (found) continue;
      final ra = p.rooms.indexWhere((r) => r.id == l.roomA);
      final rb = p.rooms.indexWhere((r) => r.id == l.roomB);
      if (ra < 0 || rb < 0) continue;
      issues.add(GeomIssue(IssueKind.brokenLink, [ra, rb], (gs[ra].centroid + gs[rb].centroid) / 2,
          '"${p.rooms[ra].name}" and "${p.rooms[rb].name}" were joined but their walls no longer meet.',
          'Broken shared-wall link ${p.rooms[ra].name} / ${p.rooms[rb].name}.'));
    }

    final suggestions = shared.where((s) => !s.joined).toList();
    shared.removeWhere((s) => !s.joined);

    final byEdge = <int, Map<int, List<EdgeShare>>>{};
    void add(int r, int e, EdgeShare s) =>
        byEdge.putIfAbsent(r, () => {}).putIfAbsent(e, () => []).add(s);
    for (final s in shared) {
      add(s.roomA, s.edgeA, EdgeShare(s.s0, s.s1, s.thickness, s.roomB, s.edgeB, false));
      add(s.roomB, s.edgeB, EdgeShare(s.b0, s.b1, s.thickness, s.roomA, s.edgeA, true));
    }
    return ApartmentGeometry._(gs, shared, suggestions, issues, byEdge);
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
