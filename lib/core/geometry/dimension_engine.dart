import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import '../../drawing.dart';
import '../../models.dart';
import 'apartment_geometry.dart';

/// Dimension engine (V2 §4.A): wall length labels, facade chains and the
/// overall dimension (moved here unchanged from drawing.dart), and manual
/// dimension annotations with offset stacking. Screen-only label hiding is
/// done by the painter.

/// The measured length of wall [i], inside the room.
PText wallLabel(Project proj, RoomGeom g, Room room, int i) {
  final a = g.inner[i], b = g.inner[(i + 1) % g.inner.length];
  final u = g.dir(i);
  final mid = (a + b) / 2 + g.nIn(i) * 20;
  final ang = upright(math.atan2(u.dy, u.dx));
  final w = room.walls[i];
  // polygon rooms show the real edge; walk rooms the typed length
  final measured = room.isPolygon ? g.edgeLen(i) : w.length;
  final approx = w.sketched ? '~' : '';
  return PText(Layer.dims, mid, '$approx${proj.fmtLen(measured)}', ang, TextSize.small);
}

/// Chained dimensions (every wall corner along each side) and the overall
/// dimension outside them (TECHNICAL_AUDIT E4). Only corners on the top
/// facade feed the top chain (and the left facade the left chain); both
/// wall faces, so it reads wall / room / wall / room.
void facadeChains(List<Prim> dims, Project proj, ApartmentGeometry apt, Rect b) {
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

/// Manual dimensions. A dimension that would lie on top of an earlier
/// parallel one is pushed out by 25 cm steps (drawing only; the stored
/// offset does not change).
void manualDimensions(List<Prim> dims, Project proj, void Function(Offset) grow) {
  final placed = <(Offset, Offset, Offset)>[]; // a2, b2, unit
  for (final d in proj.dimensions) {
    final ab = d.b - d.a;
    final l = ab.distance;
    if (l < 1) continue;
    final u = ab / l, n = Offset(-u.dy, u.dx);
    var off = d.offset;
    for (var k = 0; k < 6; k++) {
      final a2 = d.a + n * off, b2 = d.b + n * off;
      final clash = placed.any((q) {
        final cross = q.$3.dx * u.dy - q.$3.dy * u.dx;
        if (cross.abs() > 0.02) return false;
        final sep = ((a2 - q.$1).dx * n.dx + (a2 - q.$1).dy * n.dy).abs();
        if (sep > 18) return false;
        double t(Offset p) => (p - q.$1).dx * q.$3.dx + (p - q.$1).dy * q.$3.dy;
        final qLen = (q.$2 - q.$1).distance;
        final t0 = math.min(t(a2), t(b2)), t1 = math.max(t(a2), t(b2));
        return t1 > 0 && t0 < qLen;
      });
      if (!clash) break;
      off += off >= 0 ? 25 : -25;
    }
    final a2 = d.a + n * off, b2 = d.b + n * off;
    placed.add((a2, b2, u));
    dims.add(PLine(Layer.dims, a2, b2));
    if (off.abs() > 2) {
      dims.add(PLine(Layer.dims, d.a + n * (off.sign * 4), a2 + n * (off.sign * 6)));
      dims.add(PLine(Layer.dims, d.b + n * (off.sign * 4), b2 + n * (off.sign * 6)));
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
