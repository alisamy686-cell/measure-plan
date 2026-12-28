import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/geometry/sketch_recognizer.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models.dart';

/// Freehand room outline → walls (PRD FR-02 method B). The grid gives the
/// scale (one square = 1 m); every length is an estimate until confirmed.
class SketchRoomScreen extends StatefulWidget {
  final String name;
  const SketchRoomScreen({super.key, required this.name});

  @override
  State<SketchRoomScreen> createState() => _SketchRoomScreenState();
}

class _SketchRoomScreenState extends State<SketchRoomScreen> {
  final List<Offset> _stroke = [];
  SketchResult? _result;
  String? _problem;
  double _pxPerM = 60; // set from the canvas width

  void _start(Offset p) => setState(() {
        _stroke
          ..clear()
          ..add(p);
        _result = null;
        _problem = null;
      });

  void _move(Offset p) {
    if ((p - _stroke.last).distance >= 3) setState(() => _stroke.add(p));
  }

  void _end() {
    final r = const SketchRecognizer().recognize(_stroke, cmPerUnit: 100 / _pxPerM);
    setState(() {
      _result = r;
      _problem = r == null
          ? 'Could not read a room. Draw one closed outline and finish near where you started.'
          : null;
    });
  }

  void _use() {
    final r = _result!;
    Navigator.pop(context, Room(name: widget.name, walls: r.walls));
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return Scaffold(
      appBar: AppBar(title: Text('Draw ${widget.name}')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Text(
            r == null
                ? 'Draw the outline of the room with one finger, in one go. Each large square is 1 m.'
                : 'Corners were straightened. Next you will confirm each length with a real measurement.',
            style: AppText.body.copyWith(color: AppColors.textSecondary),
          ),
        ),
        Expanded(
          child: LayoutBuilder(builder: (c, cons) {
            _pxPerM = math.max(36, cons.maxWidth / 9); // about 9 m across
            return GestureDetector(
              onPanStart: (d) => _start(d.localPosition),
              onPanUpdate: (d) => _move(d.localPosition),
              onPanEnd: (_) => _end(),
              child: ClipRect(
                child: CustomPaint(
                  size: cons.biggest,
                  painter: _SketchPainter(_stroke, r, _pxPerM),
                ),
              ),
            );
          }),
        ),
        Container(
          color: AppColors.surface1,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: SafeArea(
            top: false,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_problem!, style: AppText.body.copyWith(color: AppColors.warning)),
                ),
              if (r != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('${r.walls.length} walls found', style: AppText.caption),
                ),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _stroke.isEmpty ? null : () => setState(() {
                          _stroke.clear();
                          _result = null;
                          _problem = null;
                        }),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Redraw'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: r == null ? null : _use,
                    icon: const Icon(Icons.check),
                    label: const Text('Use this shape'),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _SketchPainter extends CustomPainter {
  final List<Offset> stroke;
  final SketchResult? result;
  final double pxPerM;
  _SketchPainter(this.stroke, this.result, this.pxPerM);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.canvas);
    final minor = Paint()
      ..color = AppColors.gridMinor
      ..strokeWidth = 1;
    final major = Paint()
      ..color = AppColors.boundary.withValues(alpha: 0.55)
      ..strokeWidth = 1.2;
    final half = pxPerM / 2;
    var k = 0;
    for (double x = 0; x <= size.width; x += half, k++) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), k.isEven ? major : minor);
    }
    k = 0;
    for (double y = 0; y <= size.height; y += half, k++) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), k.isEven ? major : minor);
    }

    if (stroke.length > 1) {
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (final p in stroke.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = result == null ? AppColors.infoCanvas : AppColors.infoCanvas.withValues(alpha: 0.25)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round);
    }

    final r = result;
    if (r == null) return;
    final poly = Path()..addPolygon(r.corners, true);
    canvas.drawPath(poly, Paint()..color = AppColors.roomFill);
    canvas.drawPath(
        poly,
        Paint()
          ..color = AppColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4);
    for (var i = 0; i < r.corners.length; i++) {
      final a = r.corners[i], b = r.corners[(i + 1) % r.corners.length];
      canvas.drawCircle(a, 5, Paint()..color = AppColors.goldDark);
      final label = '~${(r.walls[i].length / 100).toStringAsFixed(2)}';
      final tp = TextPainter(
        text: TextSpan(text: label, style: AppText.caption.copyWith(color: AppColors.infoCanvas, fontSize: 13)),
        textDirection: TextDirection.ltr,
      )..layout();
      final d = b - a;
      final n = Offset(-d.dy, d.dx) / d.distance; // inside for clockwise
      final c = (a + b) / 2 + n * 16;
      tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _SketchPainter old) => true;
}
