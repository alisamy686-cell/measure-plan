import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../../models.dart';

/// Snap result: the correction to apply to the moved room, plus what it
/// snapped to (for on-screen feedback).
class SnapResult {
  final Offset delta;
  final bool snappedX, snappedY;
  const SnapResult(this.delta, this.snappedX, this.snappedY);
  bool get snapped => snappedX || snappedY;
}

/// Room-to-room snapping (moved out of PlanScreen._snapRoom, TECHNICAL_AUDIT G3).
/// For axis-aligned edges it tries: in line (gap 0) with any parallel edge,
/// and wall-to-wall (gap = the other room's wall thickness) only with edges
/// whose ranges overlap, so a room does not jump to a far-away neighbour.
SnapResult snapRoom(Room room, Project p, {double tol = 25}) {
  final g = RoomGeom.of(room, p);
  if (!g.closed) return const SnapResult(Offset.zero, false, false);
  double? bestX, bestY;

  bool overlap(double a0, double a1, double b0, double b1) =>
      math.min(math.max(a0, a1), math.max(b0, b1)) - math.max(math.min(a0, a1), math.min(b0, b1)) > 10;

  void consider(double cand, bool x) {
    if (cand.abs() >= tol) return;
    if (x) {
      if (bestX == null || cand.abs() < bestX!.abs()) bestX = cand;
    } else {
      if (bestY == null || cand.abs() < bestY!.abs()) bestY = cand;
    }
  }

  for (final o in p.rooms) {
    if (identical(o, room)) continue;
    final og = RoomGeom.of(o, p);
    if (!og.closed) continue;
    for (var i = 0; i < g.inner.length; i++) {
      final a = g.inner[i], b = g.inner[(i + 1) % g.inner.length];
      final vertical = (a.dx - b.dx).abs() < 1, horizontal = (a.dy - b.dy).abs() < 1;
      if (!vertical && !horizontal) continue;
      for (var j = 0; j < og.inner.length; j++) {
        final c = og.inner[j], e = og.inner[(j + 1) % og.inner.length];
        final t = og.thick[j];
        if (vertical && (c.dx - e.dx).abs() < 1) {
          consider(c.dx - a.dx, true);
          if (overlap(a.dy, b.dy, c.dy, e.dy)) {
            consider(c.dx + t - a.dx, true);
            consider(c.dx - t - a.dx, true);
          }
        }
        if (horizontal && (c.dy - e.dy).abs() < 1) {
          consider(c.dy - a.dy, false);
          if (overlap(a.dx, b.dx, c.dx, e.dx)) {
            consider(c.dy + t - a.dy, false);
            consider(c.dy - t - a.dy, false);
          }
        }
      }
    }
  }
  return SnapResult(Offset(bestX ?? 0, bestY ?? 0), bestX != null, bestY != null);
}
