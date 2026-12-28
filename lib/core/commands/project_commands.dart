import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import '../../models.dart';
import '../geometry/apartment_geometry.dart';
import '../geometry/polygon_edit.dart';
import '../geometry/polygon_edit.dart' as pe;
import '../geometry/polygon_utils.dart';
import '../history.dart';

/// Validated geometry commands (V2 rule 4, ARCHITECTURE D3). Each public
/// method validates, applies, keeps relationships (openings, confirmed shared
/// walls), and records exactly one undo step through [History]. On failure it
/// returns a plain-language reason and changes nothing.
class ProjectCommands {
  final Project p;
  ProjectCommands(this.p);

  History get _h => History.of(p);

  /// Runs [change] as one undo step; restores the previous state if it fails.
  String? _run(String label, String? Function() change) {
    _h.checkpoint('Edit'); // never fold unrecorded changes into this step
    final before = Project.fromJson(p.toJson());
    _h.begin(label);
    String? err;
    try {
      err = change();
    } catch (e) {
      err = 'Could not apply: $e';
    }
    if (err != null) {
      History.restoreInto(p, before);
      _h.cancel();
      return err;
    }
    _h.commit();
    return null;
  }

  Room _room(String id) => p.rooms.firstWhere((r) => r.id == id);

  // ------------------------------------------------------------ room geometry

  String? setWallLength(String roomId, int wall, double cm, LengthPolicy policy,
          {MeasureSource source = MeasureSource.manuallyCorrected, String? quality}) =>
      _run('Wall ${wall + 1} = ${cm.toStringAsFixed(1)} cm', () {
        final r = _room(roomId);
        final res = pe.setWallLength(r, wall, cm, policy, source: source);
        if (res.ok && quality != null) {
          final w = r.walls[wall];
          final last = w.corrections.isNotEmpty ? w.corrections.removeLast() : null;
          if (last != null) w.corrections.add(Measurement(last.value, last.source, last.at, quality: quality));
        }
        if (!res.ok) return res.reason;
        return _propagate(r);
      });

  String? moveVertex(String roomId, int k, Offset world) => _run('Move corner', () {
        final r = _room(roomId);
        final res = pe.moveVertex(r, k, RoomGeom.toLocal(r, world));
        if (!res.ok) return res.reason;
        return _propagate(r);
      });

  /// Ends a live drag that changed [r] directly (corner, opening): keeps
  /// joined walls connected and records one undo step.
  void finishLive(Room r, String label) {
    _propagate(r);
    _h.checkpoint(label);
  }

  String? addVertex(String roomId, int edge, double t) => _run('Add corner', () {
        final res = insertVertex(_room(roomId), edge, t);
        return res.ok ? null : res.reason;
      });

  String? deleteVertex(String roomId, int k) => _run('Delete corner', () {
        final r = _room(roomId);
        final res = pe.deleteVertex(r, k);
        if (!res.ok) return res.reason;
        return _propagate(r);
      });

  String? setWallThickness(String roomId, int wall, double? cm) => _run('Wall thickness', () {
        if (cm != null && (cm < 1 || cm > 100)) return 'Thickness must be between 1 and 100 cm.';
        final r = _room(roomId);
        r.walls[wall].thickness = cm;
        // a joined wall has one thickness: move the partner's face
        final apt = ApartmentGeometry.of(p);
        final ri = p.rooms.indexOf(r);
        for (final sh in apt.sharesOf(ri, wall)) {
          final partner = p.rooms[sh.otherRoom];
          partner.walls[sh.otherEdge].thickness = cm;
          final t = cm ?? p.wallThickness;
          _moveFace(partner, sh.otherEdge, r, wall, t);
          _setLinkThickness(r, wall, partner, sh.otherEdge, t);
        }
        return null;
      });

  /// Polygon rooms keep their connections: after an edit of [r], each
  /// confirmed/auto shared wall moves the partner's face so the wall keeps
  /// its thickness (V2 D5, "update both connected rooms").
  String? _propagate(Room r) {
    final ri = p.rooms.indexOf(r);
    if (ri < 0) return null;
    // the relationships before the edit are re-detected on the current
    // geometry; links store the intended thickness
    for (final l in p.links.where((l) => l.status == LinkStatus.confirmed)) {
      String? otherRoom, otherWall, myWall;
      if (l.roomA == r.id) {
        otherRoom = l.roomB;
        otherWall = l.wallB;
        myWall = l.wallA;
      } else if (l.roomB == r.id) {
        otherRoom = l.roomA;
        otherWall = l.wallA;
        myWall = l.wallB;
      } else {
        continue;
      }
      final partner = p.rooms.where((x) => x.id == otherRoom).firstOrNull;
      if (partner == null) continue;
      final mi = r.walls.indexWhere((w) => w.id == myWall);
      final oi = partner.walls.indexWhere((w) => w.id == otherWall);
      if (mi < 0 || oi < 0) continue;
      _moveFace(partner, oi, r, mi, l.thickness ?? (r.walls[mi].thickness ?? p.wallThickness));
    }
    return null;
  }

  /// Moves edge [pe] of [partner] parallel to itself so that it lies [t] cm
  /// outside edge [me] of [me_].
  void _moveFace(Room partner, int pe, Room meRoom, int me, double t) {
    final gm = RoomGeom.of(meRoom, p), gp = RoomGeom.of(partner, p);
    if (!gm.closed || !gp.closed) return;
    final nOut = -gm.nIn(me);
    final a0 = gm.inner[me];
    final cur = (gp.inner[pe] - a0).dx * nOut.dx + (gp.inner[pe] - a0).dy * nOut.dy;
    final delta = t - cur;
    if (delta.abs() < 0.01) return;
    if (!partner.isPolygon) convertToPolygon(partner);
    final n = partner.vertices.length;
    final worldShift = nOut * delta;
    final localShift = RoomGeom.toLocal(partner, Offset(partner.x, partner.y) + worldShift);
    for (final k in [pe, (pe + 1) % n]) {
      partner.vertices[k].p = partner.vertices[k].p + localShift;
    }
    partner.syncWallsFromVertices();
    clampOpenings(partner);
  }

  void _setLinkThickness(Room a, int wa, Room b, int wb, double t) {
    final l = p.links.where((l) => l.matches(a.id, a.walls[wa].id, b.id, b.walls[wb].id)).firstOrNull;
    if (l != null) l.thickness = t;
  }

  // ------------------------------------------------------------ rooms

  String? addRoom(Room r) => _run('Add room', () {
        if (r.isPolygon) {
          final issues = polygonIssues([for (final v in r.vertices) v.p]);
          if (issues.isNotEmpty) return issues.first.message;
        }
        p.rooms.add(r);
        return null;
      });

  String? deleteRoom(String id) => _run('Delete room', () {
        p.rooms.removeWhere((r) => r.id == id);
        p.links.removeWhere((l) => l.roomA == id || l.roomB == id);
        return null;
      });

  String? moveRoom(String id, Offset to) => _run('Move room', () {
        final r = _room(id);
        if (r.locked) return 'This room is locked.';
        r
          ..x = to.dx
          ..y = to.dy;
        return null;
      });

  String? rotateRoom(String id, double deg) => _run('Rotate room', () {
        final r = _room(id);
        if (r.locked) return 'This room is locked.';
        r.rotation = ((deg % 360) + 360) % 360;
        return null;
      });

  String? setRoomType(String id, RoomType t, {String? custom}) => _run('Room type', () {
        _room(id)
          ..type = t
          ..customType = t == RoomType.other ? custom : null;
        return null;
      });

  /// Aligns the outer boxes of [ids] to the first room's box side.
  String? alignRooms(List<String> ids, String side) => _run('Align rooms', () {
        if (ids.length < 2) return 'Select two or more rooms.';
        Rect box(Room r) {
          final g = RoomGeom.of(r, p);
          final pts = g.closed ? g.outer : g.path;
          var b = Rect.fromLTWH(pts.first.dx, pts.first.dy, 0, 0);
          for (final q in pts) {
            b = b.expandToInclude(Rect.fromLTWH(q.dx, q.dy, 0, 0));
          }
          return b;
        }

        final ref = box(_room(ids.first));
        for (final id in ids.skip(1)) {
          final r = _room(id);
          if (r.locked) continue;
          final b = box(r);
          switch (side) {
            case 'left':
              r.x += ref.left - b.left;
            case 'right':
              r.x += ref.right - b.right;
            case 'top':
              r.y += ref.top - b.top;
            case 'bottom':
              r.y += ref.bottom - b.bottom;
            case 'centerX':
              r.x += ref.center.dx - b.center.dx;
            case 'centerY':
              r.y += ref.center.dy - b.center.dy;
          }
        }
        return null;
      });

  // ------------------------------------------------------------ shared walls

  String? joinWalls(SharedWall s) => _run('Join walls', () {
        final a = p.rooms[s.roomA], b = p.rooms[s.roomB];
        p.links.removeWhere(
            (l) => l.matches(a.id, a.walls[s.edgeA].id, b.id, b.walls[s.edgeB].id));
        p.links.add(SharedWallLink(
          roomA: a.id,
          wallA: a.walls[s.edgeA].id,
          roomB: b.id,
          wallB: b.walls[s.edgeB].id,
          thickness: s.thickness,
        ));
        return null;
      });

  String? rejectWalls(SharedWall s) => _run('Keep walls separate', () {
        final a = p.rooms[s.roomA], b = p.rooms[s.roomB];
        p.links.removeWhere(
            (l) => l.matches(a.id, a.walls[s.edgeA].id, b.id, b.walls[s.edgeB].id));
        p.links.add(SharedWallLink(
          roomA: a.id,
          wallA: a.walls[s.edgeA].id,
          roomB: b.id,
          wallB: b.walls[s.edgeB].id,
          status: LinkStatus.rejected,
        ));
        return null;
      });

  String? detachLinks(String roomId) => _run('Detach walls', () {
        p.links.removeWhere(
            (l) => l.status == LinkStatus.confirmed && (l.roomA == roomId || l.roomB == roomId));
        return null;
      });

  // ------------------------------------------------------------ openings

  String? addOpening(String roomId, Opening o) => _run('Add ${o.label.toLowerCase()}', () {
        final r = _room(roomId);
        final err = _checkOpening(r, o);
        if (err != null) return err;
        r.openings.add(o);
        return null;
      });

  String? updateOpening(String roomId, String openingId, void Function(Opening o) change,
          {String label = 'Edit opening', String? mergeKey}) =>
      _run(label, () {
        final r = _room(roomId);
        final o = r.openings.firstWhere((x) => x.id == openingId);
        change(o);
        return _checkOpening(r, o);
      });

  String? deleteOpening(String roomId, String openingId) => _run('Delete opening', () {
        _room(roomId).openings.removeWhere((o) => o.id == openingId);
        return null;
      });

  String? _checkOpening(Room r, Opening o) {
    final g = RoomGeom.of(r, p);
    if (!g.closed) return 'Finish the room walls first.';
    if (o.wall < 0 || o.wall >= g.inner.length) return 'The opening is not on a wall.';
    final len = g.edgeLen(o.wall);
    if (!(o.width > 0) || !(o.height > 0)) return 'Width and height must be more than 0.';
    if (o.width > len) return 'The opening (${o.width.toStringAsFixed(0)} cm) is wider than the wall.';
    if (o.offset < -0.01 || o.offset + o.width > len + 0.01) return 'The opening must stay inside its wall.';
    for (final x in r.openings) {
      if (x.id == o.id || x.wall != o.wall) continue;
      if (o.offset < x.offset + x.width - 0.5 && x.offset < o.offset + o.width - 0.5) {
        return 'It overlaps another ${x.label.toLowerCase()} on this wall.';
      }
    }
    return null;
  }

  // ------------------------------------------------------------ columns & dimensions

  String? addColumn(StructColumn c) => _run('Add column', () {
        if (!(c.width > 0) || !(c.depth > 0)) return 'Column size must be more than 0.';
        p.columns.add(c);
        return null;
      });

  String? updateColumn(String id, void Function(StructColumn c) change, {String label = 'Edit column'}) =>
      _run(label, () {
        final c = p.columns.firstWhere((x) => x.id == id);
        change(c);
        if (!(c.width > 0) || !(c.depth > 0)) return 'Column size must be more than 0.';
        return null;
      });

  String? deleteColumn(String id) => _run('Delete column', () {
        p.columns.removeWhere((c) => c.id == id);
        return null;
      });

  String? addDimension(DimensionNote d) => _run('Add dimension', () {
        if (d.length < 1) return 'Pick two different points.';
        p.dimensions.add(d);
        return null;
      });

  String? updateDimension(String id, void Function(DimensionNote d) change) =>
      _run('Edit dimension', () {
        change(p.dimensions.firstWhere((x) => x.id == id));
        return null;
      });

  String? deleteDimension(String id) => _run('Delete dimension', () {
        p.dimensions.removeWhere((d) => d.id == id);
        return null;
      });

  static String sourceName(MeasureSource s) => switch (s) {
        MeasureSource.arMeasured => 'AR',
        MeasureSource.manuallyEntered => 'typed',
        MeasureSource.manuallyCorrected => 'corrected',
        MeasureSource.imported => 'imported',
        MeasureSource.derived => 'drawn',
      };

  /// Where a wall's current length came from, for the editor.
  static String sourceLabel(Wall w) {
    final last = w.corrections.isNotEmpty ? w.corrections.last : w.measured;
    if (last == null) return w.sketched ? 'estimated' : 'typed';
    final q = last.quality == null ? '' : ' (${last.quality})';
    final orig = w.measured;
    if (orig != null && w.corrections.isNotEmpty && (orig.value - w.length).abs() > 0.05) {
      return '${sourceName(last.source)}$q · was ${orig.value.toStringAsFixed(1)} ${sourceName(orig.source)}';
    }
    return '${sourceName(last.source)}$q';
  }

  static double clampAngle(double d) => math.max(-180, math.min(180, d));
}
