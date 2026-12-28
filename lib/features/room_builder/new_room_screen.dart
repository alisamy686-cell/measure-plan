import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/geometry/shape_presets.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models.dart';
import 'sketch_room_screen.dart';

/// What the user picked in [NewRoomScreen].
class NewRoomResult {
  final Room room;
  final bool wallByWall; // walls still to be measured one by one
  final bool sketched; // walls drawn freehand: lengths must be confirmed
  const NewRoomResult(this.room, {this.wallByWall = false, this.sketched = false});
}

const roomNames = [
  'Living', 'Bedroom', 'Kitchen', 'Bathroom', 'Hall', 'Balcony', 'Dining', 'Store', 'Office',
];

/// Step 1: name + shape. Step 2 (presets): dimensions with a live diagram.
class NewRoomScreen extends StatefulWidget {
  final String defaultName;
  const NewRoomScreen({super.key, required this.defaultName});

  @override
  State<NewRoomScreen> createState() => _NewRoomScreenState();
}

class _NewRoomScreenState extends State<NewRoomScreen> {
  late final _name = TextEditingController(text: widget.defaultName);
  ShapePreset? _shape;
  final Map<String, TextEditingController> _ctl = {};

  Map<String, double> get _values =>
      {for (final e in _ctl.entries) e.key: double.tryParse(e.value.text) ?? 0};

  void _pick(ShapePreset s) {
    setState(() {
      _shape = s;
      _ctl.clear();
      for (final p in s.params) {
        _ctl[p.key] = TextEditingController(text: p.initial.toStringAsFixed(0));
      }
    });
  }

  void _wallByWall() {
    Navigator.pop(context, NewRoomResult(Room(name: _roomName()), wallByWall: true));
  }

  String _roomName() => _name.text.trim().isEmpty ? widget.defaultName : _name.text.trim();

  Future<void> _sketch() async {
    final room = await Navigator.push<Room>(
        context, MaterialPageRoute(builder: (_) => SketchRoomScreen(name: _roomName())));
    if (room != null && mounted) Navigator.pop(context, NewRoomResult(room, sketched: true));
  }

  void _create() {
    final s = _shape!;
    final v = _values;
    if (validateShape(s.type, v) != null) return;
    final room = Room(name: _roomName(), walls: shapeWalls(s.type, v));
    Navigator.pop(context, NewRoomResult(room));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _shape == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _shape = null);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_shape == null ? 'Add room' : _shape!.name)),
        body: _shape == null ? _chooser() : _dimensions(),
      ),
    );
  }

  // ------------------------------------------------------------ step 1
  Widget _chooser() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('ROOM NAME', style: AppText.label),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(hintText: 'e.g. Bedroom'),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final n in roomNames)
              ChoiceChip(
                label: Text(n),
                selected: _name.text == n,
                onSelected: (_) => setState(() => _name.text = n),
              ),
          ]),
          const SizedBox(height: 24),
          Text('CHOOSE THE SHAPE', style: AppText.label),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.05,
            children: [
              for (final s in ShapePreset.all)
                _ShapeCard(
                  title: s.name,
                  subtitle: s.hint,
                  painter: _ShapeDiagram(
                      s.type, {for (final p in s.params) p.key: p.initial}, showLetters: false),
                  onTap: () => _pick(s),
                ),
              _ShapeCard(
                title: 'Draw it',
                subtitle: 'Sketch the outline with a finger',
                painter: _SketchIcon(),
                onTap: _sketch,
              ),
              _ShapeCard(
                title: 'Wall by wall',
                subtitle: 'Any shape, one wall at a time',
                painter: _WalkDiagram(),
                onTap: _wallByWall,
              ),
            ],
          ),
        ],
      );

  // ------------------------------------------------------------ step 2
  Widget _dimensions() {
    final s = _shape!;
    final v = _values;
    final problem = validateShape(s.type, v);
    final area = problem == null ? shapeArea(s.type, v) : null;
    return Column(children: [
      Container(
        height: 230,
        color: AppColors.canvas,
        child: CustomPaint(size: Size.infinite, painter: _ShapeDiagram(s.type, v, showLetters: true)),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('MEASUREMENTS (CM)', style: AppText.label),
          const SizedBox(height: 4),
          Text('Measure along the walls, inside the room.', style: AppText.caption),
          const SizedBox(height: 12),
          for (var i = 0; i < s.params.length; i++) ...[
            Row(children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.goldDark,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(s.params[i].key,
                    style: AppText.bodyStrong.copyWith(color: AppColors.paper)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _ctl[s.params[i].key],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  textInputAction:
                      i == s.params.length - 1 ? TextInputAction.done : TextInputAction.next,
                  style: AppText.numeric.copyWith(fontSize: 20),
                  decoration: InputDecoration(labelText: s.params[i].label, suffixText: 'cm'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ]),
            const SizedBox(height: 12),
          ],
          if (problem != null)
            Text(problem, style: AppText.body.copyWith(color: AppColors.error))
          else
            Row(children: [
              Text('Floor area', style: AppText.body.copyWith(color: AppColors.textSecondary)),
              const Spacer(),
              Text('${area!.toStringAsFixed(2)} m²',
                  style: AppText.numericXl.copyWith(color: AppColors.goldLight)),
            ]),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: problem == null ? _create : null,
            icon: const Icon(Icons.check),
            label: const Text('Create room'),
          ),
        ]),
      ),
    ]);
  }
}

class _ShapeCard extends StatelessWidget {
  final String title, subtitle;
  final CustomPainter painter;
  final VoidCallback onTap;
  const _ShapeCard({required this.title, required this.subtitle, required this.painter, required this.onTap});

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.canvas,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: CustomPaint(size: Size.infinite, painter: painter),
                ),
              ),
              const SizedBox(height: 8),
              Text(title, style: AppText.title),
              Text(subtitle, style: AppText.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ),
      );
}

/// Draws a preset outline with its parameter letters.
class _ShapeDiagram extends CustomPainter {
  final ShapeType type;
  final Map<String, double> values;
  final bool showLetters;
  _ShapeDiagram(this.type, this.values, {required this.showLetters});

  // which polygon edge carries which letter (see shapeWalls order)
  static const _edges = {
    ShapeType.rectangle: {'A': 0, 'B': 1},
    ShapeType.square: {'A': 0},
    ShapeType.lShape: {'A': 4, 'B': 5, 'C': 2, 'D': 1},
    ShapeType.uShape: {'C': 0, 'E': 1, 'D': 2, 'A': 6, 'B': 7},
  };

  @override
  void paint(Canvas canvas, Size size) {
    if (validateShape(type, values) != null) {
      final tp = TextPainter(
        text: TextSpan(text: 'Check the measurements', style: AppText.caption.copyWith(color: AppColors.inkMuted)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, size.center(Offset(-tp.width / 2, -tp.height / 2)));
      return;
    }
    final room = Room(walls: shapeWalls(type, values));
    final pts = RoomGeom.localPath(room)..removeLast();
    var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
    for (final p in pts) {
      minX = math.min(minX, p.dx);
      maxX = math.max(maxX, p.dx);
      minY = math.min(minY, p.dy);
      maxY = math.max(maxY, p.dy);
    }
    final pad = showLetters ? 44.0 : 14.0;
    final s = math.min((size.width - 2 * pad) / (maxX - minX), (size.height - 2 * pad) / (maxY - minY));
    final off = Offset((size.width - (maxX - minX) * s) / 2 - minX * s,
        (size.height - (maxY - minY) * s) / 2 - minY * s);
    final sp = [for (final p in pts) p * s + off];
    final path = Path()..addPolygon(sp, true);
    canvas.drawPath(path, Paint()..color = AppColors.roomFill);
    canvas.drawPath(
        path,
        Paint()
          ..color = AppColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = showLetters ? 4 : 3
          ..strokeJoin = StrokeJoin.miter);
    if (!showLetters) return;
    final x0 = minX * s + off.dx, x1 = maxX * s + off.dx;
    final y0 = minY * s + off.dy, y1 = maxY * s + off.dy;
    for (final e in (_edges[type] ?? const <String, int>{}).entries) {
      final a = sp[e.value], b = sp[(e.value + 1) % sp.length];
      final d = b - a;
      final n = Offset(d.dy, -d.dx) / d.distance; // outward for clockwise
      final mid = (a + b) / 2;
      // Put every letter outside the outline on its own side, so letters of
      // short inner edges (cut-outs, recesses) never collide.
      final c = n.dy.abs() > n.dx.abs()
          ? Offset(mid.dx, n.dy < 0 ? y0 - 22 : y1 + 22)
          : Offset(n.dx > 0 ? x1 + 22 : x0 - 22, mid.dy);
      if ((c - mid).distance > 30) {
        canvas.drawLine(
            mid,
            c,
            Paint()
              ..color = AppColors.boundary
              ..strokeWidth = 1);
      }
      canvas.drawCircle(c, 13, Paint()..color = AppColors.goldDark);
      final tp = TextPainter(
        text: TextSpan(text: e.key, style: AppText.bodyStrong.copyWith(color: AppColors.paper, fontSize: 14)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _ShapeDiagram old) => true;
}

/// Icon for "draw it": a hand-drawn loop.
class _SketchIcon extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(w * .22, h * .3)
      ..cubicTo(w * .4, h * .2, w * .6, h * .28, w * .78, h * .24)
      ..cubicTo(w * .8, h * .45, w * .74, h * .6, w * .8, h * .76)
      ..cubicTo(w * .6, h * .8, w * .4, h * .72, w * .2, h * .78)
      ..cubicTo(w * .24, h * .6, w * .18, h * .45, w * .22, h * .3);
    canvas.drawPath(
        path,
        Paint()
          ..color = AppColors.infoCanvas
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// Icon for "wall by wall": an open path with arrows.
class _WalkDiagram extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final pts = [
      Offset(w * .2, h * .25), Offset(w * .75, h * .25), Offset(w * .75, h * .55),
      Offset(w * .55, h * .55), Offset(w * .55, h * .75), Offset(w * .2, h * .75),
    ];
    final p = Paint()
      ..color = AppColors.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i + 1 < pts.length; i++) {
      canvas.drawLine(pts[i], pts[i + 1], p);
    }
    canvas.drawCircle(pts.first, 5, Paint()..color = AppColors.okCanvas);
    canvas.drawCircle(pts.last, 5, Paint()..color = AppColors.issue);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
