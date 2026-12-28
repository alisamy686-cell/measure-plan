import 'package:flutter/material.dart';

import '../ar.dart';
import '../core/theme/app_colors.dart';
import '../drawing.dart';
import '../models.dart';
import '../widgets/plan_painter.dart';
import 'room_editor_screen.dart' show previewProject;

class OpeningEditorScreen extends StatefulWidget {
  final Project project;
  final Room room;
  final Opening opening;
  final bool isNew;
  const OpeningEditorScreen({
    super.key,
    required this.project,
    required this.room,
    required this.opening,
    required this.isNew,
  });

  @override
  State<OpeningEditorScreen> createState() => _OpeningEditorScreenState();
}

class _OpeningEditorScreenState extends State<OpeningEditorScreen> {
  late final Opening o = Opening.fromJson(widget.opening.toJson());
  bool _fromEnd = false;
  bool _arOk = false;
  late final _dist = TextEditingController(text: _f(o.offset));
  late final _w = TextEditingController(text: _f(o.width));
  late final _h = TextEditingController(text: _f(o.height));
  late final _sill = TextEditingController(text: _f(o.sill));

  static String _f(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  @override
  void initState() {
    super.initState();
    if (o.wall >= widget.room.walls.length) o.wall = 0;
    ArMeasure.isSupported().then((v) {
      if (mounted) setState(() => _arOk = v);
    });
  }

  double _wallLen() {
    final g = RoomGeom.of(widget.room, widget.project);
    return g.closed ? g.edgeLen(o.wall) : widget.room.walls[o.wall].length;
  }

  void _recalc() {
    final d = double.tryParse(_dist.text) ?? 0;
    o.width = double.tryParse(_w.text) ?? o.width;
    o.height = double.tryParse(_h.text) ?? o.height;
    o.sill = double.tryParse(_sill.text) ?? o.sill;
    o.offset = _fromEnd ? _wallLen() - d - o.width : d;
    setState(() {});
  }

  void _setType(OpeningType t) {
    o.type = t;
    switch (t) {
      case OpeningType.door:
        _w.text = '90';
        _h.text = '210';
        _sill.text = '0';
      case OpeningType.window:
        _w.text = '120';
        _h.text = '120';
        _sill.text = '100';
      case OpeningType.opening:
        _w.text = '100';
        _h.text = '210';
        _sill.text = '0';
    }
    _recalc();
  }

  Future<void> _ar(TextEditingController c) async {
    final v = await ArMeasure.measure();
    if (v == null) return;
    c.text = _f((v * 2).roundToDouble() / 2);
    _recalc();
  }

  void _save() {
    _recalc();
    final t = widget.opening;
    t
      ..type = o.type
      ..wall = o.wall
      ..offset = o.offset
      ..width = o.width
      ..height = o.height
      ..sill = o.sill
      ..hingeAtStart = o.hingeAtStart
      ..swingIn = o.swingIn;
    Navigator.pop(context, 'save');
  }

  Widget _num(String label, TextEditingController c, {bool ar = false}) =>
      TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          suffixText: 'cm',
          suffixIcon: ar && _arOk
              ? IconButton(
                  icon: const Icon(Icons.view_in_ar), onPressed: () => _ar(c))
              : null,
        ),
        onChanged: (_) => _recalc(),
      );

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final tmp = Room.fromJson(room.toJson())
      ..openings = [
        ...room.openings.where((x) => x.id != o.id),
        o,
      ];
    final prev = previewProject(widget.project, tmp);
    final pg = RoomGeom.of(prev.rooms.first, prev);
    final d = buildDrawing(prev, overallDims: false);
    final n = pg.inner.length;
    final len = _wallLen();
    final over = o.offset < 0 || o.offset + o.width > len + 0.5;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'Add opening' : 'Edit opening'),
        actions: [
          if (!widget.isNew)
            IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => Navigator.pop(context, 'delete')),
          TextButton(onPressed: over ? null : _save, child: const Text('SAVE')),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 220,
          child: LayoutBuilder(
            builder: (c, cons) => Container(
              color: AppColors.canvas,
              child: CustomPaint(
                size: cons.biggest,
                painter: PlanPainter(
                  drawing: d,
                  view: fitMatrix(d.bounds.inflate(40), cons.biggest, pad: 12),
                  showWallNumbers: true,
                  numbered: pg,
                  highlightWall: o.wall,
                  openPath: n > o.wall ? [pg.inner[o.wall], pg.inner[(o.wall + 1) % n]] : null,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(12), children: [
            SegmentedButton<OpeningType>(
              segments: const [
                ButtonSegment(
                    value: OpeningType.door,
                    icon: Icon(Icons.door_front_door_outlined),
                    label: Text('Door')),
                ButtonSegment(
                    value: OpeningType.window,
                    icon: Icon(Icons.window_outlined),
                    label: Text('Window')),
                ButtonSegment(
                    value: OpeningType.opening,
                    icon: Icon(Icons.crop_portrait),
                    label: Text('Opening')),
              ],
              selected: {o.type},
              onSelectionChanged: (s) => _setType(s.first),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: o.wall,
              decoration: const InputDecoration(labelText: 'Wall'),
              items: [
                for (var i = 0; i < room.walls.length; i++)
                  DropdownMenuItem(
                      value: i,
                      child: Text('W${i + 1}  (${_f(room.walls[i].length)} cm)')),
              ],
              onChanged: (v) {
                o.wall = v ?? 0;
                _recalc();
              },
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _num('Distance from corner', _dist, ar: true)),
              const SizedBox(width: 8),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('Green')),
                  ButtonSegment(value: true, label: Text('Red')),
                ],
                selected: {_fromEnd},
                onSelectionChanged: (s) {
                  final cur = o.offset;
                  _fromEnd = s.first;
                  _dist.text = _f(_fromEnd ? len - cur - o.width : cur);
                  _recalc();
                },
              ),
            ]),
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('Measured from the green (start) or red (end) corner of the highlighted wall to the nearest edge of the opening.',
                  style: TextStyle(fontSize: 12)),
            ),
            if (over)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Opening does not fit on this wall (wall = ${_f(len)} cm).',
                    style: const TextStyle(color: AppColors.error)),
              ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _num('Width', _w, ar: true)),
              const SizedBox(width: 8),
              Expanded(child: _num('Height', _h, ar: true)),
            ]),
            if (o.type == OpeningType.window) ...[
              const SizedBox(height: 12),
              _num('Sill height', _sill, ar: true),
            ],
            if (o.type == OpeningType.door) ...[
              const SizedBox(height: 16),
              const Text('Hinge side'),
              const SizedBox(height: 6),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Green side')),
                  ButtonSegment(value: false, label: Text('Red side')),
                ],
                selected: {o.hingeAtStart},
                onSelectionChanged: (s) => setState(() => o.hingeAtStart = s.first),
              ),
              const SizedBox(height: 12),
              const Text('Opens'),
              const SizedBox(height: 6),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Into this room')),
                  ButtonSegment(value: false, label: Text('Outwards')),
                ],
                selected: {o.swingIn},
                onSelectionChanged: (s) => setState(() => o.swingIn = s.first),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(onPressed: over ? null : _save, child: const Text('Save')),
          ]),
        ),
      ]),
    );
  }
}
