import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../drawing.dart';
import '../models.dart';

/// Paints a [Drawing] on screen. [view] maps model cm -> screen px.
class PlanPainter extends CustomPainter {
  final Drawing drawing;
  final Matrix4 view;
  final RoomGeom? selected;
  final List<Offset>? openPath; // highlight for incomplete room (editor)
  final bool showWallNumbers;
  final RoomGeom? numbered;
  final int? highlightWall;
  final Stroke? liveStroke; // stroke being drawn right now

  PlanPainter({
    required this.drawing,
    required this.view,
    this.selected,
    this.openPath,
    this.showWallNumbers = false,
    this.numbered,
    this.highlightWall,
    this.liveStroke,
  });

  static double textCm(TextSize s) => switch (s) {
        TextSize.small => 13,
        TextSize.medium => 16,
        TextSize.large => 19,
      };

  Path _poly(List<Offset> pts) =>
      Path()..addPolygon(pts, true);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.transform(view.storage);
    final scale = view.getMaxScaleOnAxis();
    final hair = 1.2 / scale; // ~1.2 px regardless of zoom

    final roomFill = Paint()..color = const Color(0xFFF3F6FA);
    final wallFill = Paint()..color = const Color(0xFF263238);
    final mask = Paint()..color = Colors.white;
    final line = Paint()
      ..color = const Color(0xFF263238)
      ..style = PaintingStyle.stroke
      ..strokeWidth = hair;
    final door = Paint()
      ..color = const Color(0xFF1565C0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = hair;
    final sketch = Paint()
      ..color = const Color(0xFFE65100)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3 / scale
      ..strokeCap = StrokeCap.round;

    for (final p in drawing.prims) {
      switch (p) {
        case PPoly(:final layer, :final rings):
          final path = Path()..fillType = PathFillType.evenOdd;
          for (final r in rings) {
            path.addPolygon(r, true);
          }
          final paint = switch (layer) {
            Layer.roomFill => roomFill,
            Layer.wallFill => wallFill,
            Layer.mask => mask,
            _ => line,
          };
          canvas.drawPath(path, paint);
        case PLine(:final layer, :final a, :final b):
          if (layer == Layer.walls) break; // DXF only
          canvas.drawLine(a, b,
              layer == Layer.sketch ? sketch : (layer == Layer.doors ? door : line));
        case PArc(:final c, :final r, :final start, :final sweep):
          canvas.drawArc(Rect.fromCircle(center: c, radius: r), start, sweep,
              false, door);
        case PStroke(:final pts, :final color, :final width):
          _stroke(canvas, pts, color, width);
        case PNote n:
          paintNote(canvas, n, scale);
        case PText(:final p, :final text, :final angle, :final size, :final bold, :final layer):
          _text(canvas, p, text, angle, textCm(size), bold,
              layer == Layer.dims ? const Color(0xFF455A64) : Colors.black);
      }
    }

    if (liveStroke != null) {
      _stroke(canvas, liveStroke!.pts, liveStroke!.color, liveStroke!.width);
    }

    if (openPath != null && openPath!.length > 1) {
      canvas.drawCircle(openPath!.first, 7 / scale,
          Paint()..color = const Color(0xFF2E7D32)); // start = green
      canvas.drawCircle(openPath!.last, 7 / scale,
          Paint()..color = const Color(0xFFE53935)); // end = red
    }

    if (selected != null) {
      final sel = Paint()
        ..color = const Color(0xFF1E88E5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 / scale;
      final pts = selected!.closed ? selected!.outer : selected!.path;
      if (pts.length > 1) canvas.drawPath(_poly(pts), sel);
    }

    final g = numbered;
    if (showWallNumbers && g != null) {
      final pts = g.closed ? [...g.inner, g.inner.first] : g.path;
      for (var i = 0; i + 1 < pts.length; i++) {
        final a = pts[i], b = pts[i + 1];
        final mid = (a + b) / 2;
        Offset nOut;
        if (g.closed) {
          nOut = -g.nIn(i);
        } else {
          final d = b - a;
          final l = d.distance == 0 ? 1.0 : d.distance;
          nOut = Offset(d.dy, -d.dx) / l;
        }
        if (highlightWall == i) {
          canvas.drawLine(
              a,
              b,
              Paint()
                ..color = const Color(0xAAFFC107)
                ..strokeWidth = 10 / scale
                ..strokeCap = StrokeCap.round);
        }
        final c = mid + nOut * ((g.closed ? g.thick[i] : 0) + 24 / scale);
        canvas.drawCircle(
            c, 11 / scale, Paint()..color = const Color(0xFF1E88E5));
        _text(canvas, c, 'W${i + 1}', 0, 9 / scale, true, Colors.white);
      }
    }
    canvas.restore();
  }

  void _stroke(Canvas canvas, List<Offset> pts, int color, double width) {
    final paint = Paint()
      ..color = Color(color)
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (pts.length == 1) {
      canvas.drawCircle(pts.first, width / 2, paint..style = PaintingStyle.fill);
      return;
    }
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      path.lineTo(pts[i].dx, pts[i].dy);
    }
    canvas.drawPath(path, paint);
  }

  void paintNote(Canvas canvas, PNote n, double scale) {
    final rtl = isRtl(n.text);
    final tp = TextPainter(
      text: TextSpan(
          text: n.text,
          style: TextStyle(fontSize: n.size, color: Color(n.color), fontWeight: FontWeight.w600)),
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
    )..layout();
    tp.paint(canvas, n.p);
  }

  /// Size of a note on screen, in model cm (for hit testing).
  static Size noteSize(Note n) {
    final tp = TextPainter(
      text: TextSpan(text: n.text, style: TextStyle(fontSize: n.size, fontWeight: FontWeight.w600)),
      textDirection: isRtl(n.text) ? TextDirection.rtl : TextDirection.ltr,
    )..layout();
    return tp.size;
  }

  void _text(Canvas canvas, Offset p, String s, double angle, double h,
      bool bold, Color color) {
    final tp = TextPainter(
      text: TextSpan(
          text: s,
          style: TextStyle(
              fontSize: h,
              color: color,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.save();
    canvas.translate(p.dx, p.dy);
    if (angle != 0) canvas.rotate(angle);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PlanPainter old) => true;
}

/// Matrix that fits [r] (model cm) into a box of [size] px with padding.
Matrix4 fitMatrix(Rect r, Size size, {double pad = 24}) {
  final w = math.max(r.width, 1.0), h = math.max(r.height, 1.0);
  final s = math.min((size.width - 2 * pad) / w, (size.height - 2 * pad) / h);
  final tx = size.width / 2 - r.center.dx * s;
  final ty = size.height / 2 - r.center.dy * s;
  return Matrix4.identity()
    ..translate(tx, ty)
    ..scale(s, s);
}
