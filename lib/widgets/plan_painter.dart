import 'dart:math' as math;
import 'dart:ui' show FontVariation;

import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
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
  final bool thumbnail; // project cards: no dimensions, simple strokes
  final List<Offset> markers; // issue markers (screen only)
  final bool grid; // 10 cm / 1 m drafting grid (screen only)

  PlanPainter({
    required this.drawing,
    required this.view,
    this.selected,
    this.openPath,
    this.showWallNumbers = false,
    this.numbered,
    this.highlightWall,
    this.liveStroke,
    this.thumbnail = false,
    this.markers = const [],
    this.grid = false,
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
    if (grid) _grid(canvas, size, scale);

    final roomFill = Paint()..color = AppColors.roomFill;
    final wallFill = Paint()..color = AppColors.wallFill;
    final mask = Paint()..color = AppColors.canvas;
    final line = Paint()
      ..color = AppColors.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = hair;
    final door = Paint()
      ..color = AppColors.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = hair;
    final sketch = Paint()
      ..color = AppColors.warnCanvas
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
          if (thumbnail && layer == Layer.dims) break;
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
          if (thumbnail) break;
          _text(canvas, p, text, angle, textCm(size), bold,
              layer == Layer.dims ? AppColors.inkSecondary : AppColors.ink);
      }
    }

    if (liveStroke != null) {
      _stroke(canvas, liveStroke!.pts, liveStroke!.color, liveStroke!.width);
    }

    if (openPath != null && openPath!.length > 1) {
      canvas.drawCircle(openPath!.first, 7 / scale,
          Paint()..color = AppColors.okCanvas); // start = green
      canvas.drawCircle(openPath!.last, 7 / scale,
          Paint()..color = AppColors.issue); // end = red
    }

    for (final m in markers) {
      canvas.drawCircle(m, 12 / scale, Paint()..color = AppColors.issue);
      canvas.drawCircle(
          m,
          12 / scale,
          Paint()
            ..color = AppColors.paper
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 / scale);
      _text(canvas, m, '!', 0, 15 / scale, true, AppColors.paper);
    }

    if (selected != null) {
      final halo = Paint()
        ..color = AppColors.gold.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9 / scale
        ..strokeJoin = StrokeJoin.round;
      final sel = Paint()
        ..color = AppColors.selection
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 / scale
        ..strokeJoin = StrokeJoin.round;
      final pts = selected!.closed ? selected!.outer : selected!.path;
      if (pts.length > 1) {
        canvas.drawPath(_poly(pts), halo);
        canvas.drawPath(_poly(pts), sel);
      }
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
                ..color = AppColors.gold.withValues(alpha: 0.55)
                ..strokeWidth = 10 / scale
                ..strokeCap = StrokeCap.round);
        }
        final c = mid + nOut * ((g.closed ? g.thick[i] : 0) + 24 / scale);
        canvas.drawCircle(
            c, 11 / scale, Paint()..color = highlightWall == i ? AppColors.gold : AppColors.goldDark);
        _text(canvas, c, 'W${i + 1}', 0, 9 / scale, true,
            highlightWall == i ? AppColors.black : AppColors.paper);
      }
    }
    canvas.restore();
  }

  void _grid(Canvas canvas, Size size, double scale) {
    final inv = Matrix4.tryInvert(view);
    if (inv == null) return;
    Offset w(Offset s) => MatrixUtils.transformPoint(inv, s);
    final a = w(Offset.zero), b = w(Offset(size.width, size.height));
    final x0 = math.min(a.dx, b.dx), x1 = math.max(a.dx, b.dx);
    final y0 = math.min(a.dy, b.dy), y1 = math.max(a.dy, b.dy);
    void lines(double step, Color color) {
      if (step * scale < 6) return; // too dense to be useful
      final p = Paint()
        ..color = color
        ..strokeWidth = 1 / scale;
      for (var x = (x0 / step).floorToDouble() * step; x <= x1; x += step) {
        canvas.drawLine(Offset(x, y0), Offset(x, y1), p);
      }
      for (var y = (y0 / step).floorToDouble() * step; y <= y1; y += step) {
        canvas.drawLine(Offset(x0, y), Offset(x1, y), p);
      }
    }

    lines(10, AppColors.gridMinor);
    lines(100, AppColors.gridMajor);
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

  /// Laid-out text, reused across frames (TECHNICAL_AUDIT R2/R3).
  static final Map<String, TextPainter> _cache = {};

  static TextPainter _layout(String text, double size, FontWeight weight, Color color) {
    final key = '$text|$size|${weight.value}|${color.toARGB32()}';
    final hit = _cache.remove(key);
    if (hit != null) return _cache[key] = hit; // move to newest
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: AppFonts.ui,
          fontFamilyFallback: AppFonts.fallback,
          fontSize: size,
          color: color,
          fontWeight: weight,
          fontVariations: [FontVariation('wght', weight.value.toDouble())],
        ),
      ),
      textDirection: isRtl(text) ? TextDirection.rtl : TextDirection.ltr,
    )..layout();
    if (_cache.length >= 600) _cache.remove(_cache.keys.first);
    return _cache[key] = tp;
  }

  void paintNote(Canvas canvas, PNote n, double scale) {
    _layout(n.text, n.size, FontWeight.w600, Color(n.color)).paint(canvas, n.p);
  }

  /// Size of a note on screen, in model cm (for hit testing).
  static Size noteSize(Note n) => _layout(n.text, n.size, FontWeight.w600, Color(n.color)).size;

  void _text(Canvas canvas, Offset p, String s, double angle, double h,
      bool bold, Color color) {
    final tp = _layout(s, h, bold ? FontWeight.w700 : FontWeight.w400, color);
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
    ..translateByDouble(tx, ty, 0, 1)
    ..scaleByDouble(s, s, 1, 1);
}
