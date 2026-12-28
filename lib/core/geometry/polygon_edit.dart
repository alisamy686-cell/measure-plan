import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../../models.dart';
import 'polygon_utils.dart';

/// Pure geometry edits on one room (local cm, y-down). Every function works
/// on the room in place but validates a trial first: an invalid result is
/// refused with a reason and the room is left unchanged (V2 rule 2).
/// Callers record undo steps (see core/commands/project_commands.dart).

enum LengthPolicy {
  /// Corners from the edited wall's end up to the opposite parallel wall move
  /// together; that wall stretches. Rectangles stay rectangles.
  keepAngles,

  /// Only the end corner moves; the next wall changes length and angle.
  moveCorner,
}

class EditResult {
  final bool ok;
  final String? reason;
  const EditResult.ok()
      : ok = true,
        reason = null;
  const EditResult.fail(this.reason) : ok = false;
}

/// Converts a walk room into a polygon room (one-way, explicit). The walk is
/// kept in [Room.walkSource]; each wall's measured length is recorded.
void convertToPolygon(Room r) {
  if (r.isPolygon) return;
  final poly = RoomGeom.localPolygon(r);
  if (poly.length < 3) return;
  r.walkSource = [for (final w in r.walls) Wall.fromJson(w.toJson())];
  for (final w in r.walls) {
    if (w.measured == null && w.length > 0) {
      w.measured = Measurement(w.length, w.sketched ? MeasureSource.derived : MeasureSource.manuallyEntered,
          DateTime.now());
    }
  }
  r
    ..vertices = [for (final p in poly) Vertex(x: p.dx, y: p.dy)]
    ..geometryMode = 'polygon'
    ..syncWallsFromVertices();
}

List<Offset> _pts(Room r) => [for (final v in r.vertices) v.p];

/// The vertices [keepAngles] would move for wall [i], or null if there is
/// no opposite parallel wall.
List<int>? keepAnglesChain(Room r, int i) {
  final v = _pts(r);
  final n = v.length;
  if (n < 3) return null;
  final u = _dir(v[i], v[(i + 1) % n]);
  final chain = <int>[];
  var k = (i + 1) % n;
  for (var step = 0; step < n - 1; step++) {
    if (k == i) return null; // came back to the anchor
    chain.add(k);
    final e = _dir(v[k], v[(k + 1) % n]);
    if (u.dx * e.dx + u.dy * e.dy < -0.9995) return chain; // edge k is antiparallel
    k = (k + 1) % n;
  }
  return null;
}

/// Which policies make sense for wall [i]; when only one, the UI hides the choice.
List<LengthPolicy> lengthPolicies(Room r, int i) {
  final chain = keepAnglesChain(r, i);
  if (chain == null || chain.length <= 1) return [LengthPolicy.moveCorner];
  return [LengthPolicy.keepAngles, LengthPolicy.moveCorner];
}

/// Sets wall [i] to [cm]; its start corner stays fixed.
EditResult setWallLength(Room r, int i, double cm, LengthPolicy policy,
    {MeasureSource source = MeasureSource.manuallyCorrected}) {
  if (!r.isPolygon) convertToPolygon(r);
  final v = _pts(r);
  final n = v.length;
  if (i < 0 || i >= n) return const EditResult.fail('No such wall.');
  if (!(cm > 0.5)) return const EditResult.fail('The length must be more than 0.');
  final a = v[i], b = v[(i + 1) % n];
  final len = (b - a).distance;
  if (len < 1e-9) return const EditResult.fail('This wall has no direction to stretch.');
  final delta = (b - a) / len * (cm - len);
  final moved = policy == LengthPolicy.keepAngles ? keepAnglesChain(r, i) : null;
  final ids = moved ?? [(i + 1) % n];
  final trial = [...v];
  for (final k in ids) {
    trial[k] = trial[k] + delta;
  }
  final issues = polygonIssues(trial);
  if (issues.isNotEmpty) return EditResult.fail(issues.first.message);
  for (final k in ids) {
    r.vertices[k].p = trial[k];
  }
  r.syncWallsFromVertices();
  r.walls[i].recordMeasurement(cm, source);
  r.walls[i].sketched = false;
  clampOpenings(r);
  return const EditResult.ok();
}

EditResult moveVertex(Room r, int k, Offset local) {
  if (!r.isPolygon) convertToPolygon(r);
  final trial = _pts(r);
  if (k < 0 || k >= trial.length) return const EditResult.fail('No such corner.');
  trial[k] = local;
  final issues = polygonIssues(trial);
  if (issues.isNotEmpty) return EditResult.fail(issues.first.message);
  r.vertices[k]
    ..p = local
    ..source = MeasureSource.manuallyCorrected;
  r.syncWallsFromVertices();
  clampOpenings(r);
  return const EditResult.ok();
}

/// Adds a corner on wall [edge] at fraction [t] (0..1). Openings beyond the
/// new corner move to the new wall.
EditResult insertVertex(Room r, int edge, double t) {
  if (!r.isPolygon) convertToPolygon(r);
  final n = r.vertices.length;
  if (edge < 0 || edge >= n) return const EditResult.fail('No such wall.');
  final a = r.vertices[edge].p, b = r.vertices[(edge + 1) % n].p;
  final split = (b - a).distance * t;
  if (split < 1 || (b - a).distance - split < 1) {
    return const EditResult.fail('Too close to an existing corner.');
  }
  final old = r.walls[edge];
  r.vertices.insert(edge + 1, Vertex(x: a.dx + (b.dx - a.dx) * t, y: a.dy + (b.dy - a.dy) * t));
  r.walls.insert(edge + 1, Wall(thickness: old.thickness));
  for (final o in r.openings) {
    if (o.wall > edge) {
      o.wall++;
    } else if (o.wall == edge && o.offset >= split) {
      o
        ..wall = edge + 1
        ..offset = o.offset - split;
    }
  }
  r.syncWallsFromVertices();
  clampOpenings(r);
  return const EditResult.ok();
}

/// Removes corner [k] (needs 4+ corners): the two walls meeting there merge.
EditResult deleteVertex(Room r, int k) {
  if (!r.isPolygon) convertToPolygon(r);
  final n = r.vertices.length;
  if (n <= 3) return const EditResult.fail('A room needs at least 3 corners.');
  final trial = _pts(r)..removeAt(k);
  final issues = polygonIssues(trial);
  if (issues.isNotEmpty) return EditResult.fail(issues.first.message);
  final prev = (k - 1 + n) % n; // wall ending at k (kept, grows)
  final prevLen = r.walls[prev].length;
  for (final o in r.openings) {
    if (o.wall == k) {
      o
        ..wall = prev
        ..offset = o.offset + prevLen;
    }
  }
  r.vertices.removeAt(k);
  r.walls.removeAt(k);
  for (final o in r.openings) {
    if (o.wall > k) o.wall--;
  }
  r.syncWallsFromVertices();
  clampOpenings(r);
  return const EditResult.ok();
}

/// Keeps every opening inside its host wall after a geometry change. Returns
/// the openings that no longer fit (they are kept, at offset 0).
List<Opening> clampOpenings(Room r) {
  final g = RoomGeom.of(r, Project());
  final tooBig = <Opening>[];
  for (final o in r.openings) {
    if (o.wall < 0 || o.wall >= r.walls.length) continue;
    final len = g.closed ? g.edgeLen(o.wall) : r.walls[o.wall].length;
    if (o.width > len) {
      tooBig.add(o);
      o.offset = 0;
    } else {
      o.offset = o.offset.clamp(0, math.max(0, len - o.width)).toDouble();
    }
  }
  return tooBig;
}

/// Creates a polygon room from world points (drawn on the plan or captured
/// by AR). The room origin is the first point; the outline is kept as given.
Room roomFromWorldPoints(List<Offset> pts,
    {String name = 'Room', MeasureSource source = MeasureSource.manuallyEntered}) {
  final o = pts.first;
  final r = Room(name: name, x: o.dx, y: o.dy, geometryMode: 'polygon')
    ..vertices = [for (final p in pts) Vertex(x: p.dx - o.dx, y: p.dy - o.dy, source: source)];
  r.syncWallsFromVertices();
  for (final w in r.walls) {
    w.recordMeasurement(w.length, source);
  }
  return r;
}

Offset _dir(Offset a, Offset b) {
  final d = b - a;
  final l = d.distance;
  return l == 0 ? Offset.zero : d / l;
}
