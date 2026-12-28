import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ar.dart';
import '../../core/history.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../drawing.dart';
import '../../models.dart';
import '../../widgets/plan_painter.dart';

/// Simple-mode wall entry: one wall per step, plain words, big inputs.
/// Edits [room] in place (the same Room/Wall model as the Pro editor).
class GuidedWallsScreen extends StatefulWidget {
  final Project project;
  final Room room;
  final int? startAt; // first wall to show (0 when confirming a sketch)
  const GuidedWallsScreen({super.key, required this.project, required this.room, this.startAt});

  @override
  State<GuidedWallsScreen> createState() => _GuidedWallsScreenState();
}

class _GuidedWallsScreenState extends State<GuidedWallsScreen> {
  Room get r => widget.room;
  int _i = 0;
  final _len = TextEditingController();
  final _focus = FocusNode();
  bool _arOk = false;

  @override
  void initState() {
    super.initState();
    if (r.walls.isEmpty) r.walls.add(Wall());
    _i = (widget.startAt ?? r.walls.length - 1).clamp(0, r.walls.length - 1);
    _syncField();
    ArMeasure.isSupported().then((v) {
      if (mounted) setState(() => _arOk = v);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _len.dispose();
    _focus.dispose();
    super.dispose();
  }

  Wall get _wall => r.walls[_i];

  void _syncField() {
    final l = _wall.length;
    _len.text = l > 0 ? (l == l.roundToDouble() ? l.toStringAsFixed(0) : l.toStringAsFixed(1)) : '';
  }

  void _save() =>
      History.of(widget.project).checkpoint('Measure walls', mergeKey: 'guided:${r.id}');

  void _setLength(String v) {
    setState(() {
      _wall.length = double.tryParse(v) ?? 0;
      _wall.sketched = false;
    });
    _save();
  }

  void _setTurn(double t) {
    setState(() => _wall.turn = t);
    _save();
  }

  void _next() {
    if (_wall.length <= 0) {
      _focus.requestFocus();
      return;
    }
    _wall.sketched = false; // "Next" confirms the shown length
    _save();
    setState(() {
      if (_i == r.walls.length - 1) r.walls.add(Wall());
      _i++;
      _syncField();
    });
    _focus.requestFocus();
  }

  void _back() {
    if (_i == 0) return;
    setState(() {
      if (_i == r.walls.length - 1 && _wall.length <= 0) r.walls.removeLast();
      _i--;
      _syncField();
    });
  }

  Future<void> _ar() async {
    final v = await ArMeasure.measure();
    if (v == null) return;
    final cm = (v * 2).roundToDouble() / 2;
    _len.text = cm.toStringAsFixed(cm == cm.roundToDouble() ? 0 : 1);
    _setLength(_len.text);
  }

  Future<void> _finish() async {
    r.removeEmptyWalls();
    final g = RoomGeom.of(r, widget.project);
    if (r.walls.length >= 3 && g.misclosure > 0.5) {
      final gap = g.misclosure.toStringAsFixed(1);
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text("The room doesn't close"),
          content: Text(
              'The last wall ends $gap cm away from where you started.\n\n'
              'A small gap usually comes from measuring. A big gap usually means a wall or corner was missed.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, 'measure'), child: const Text('Keep measuring')),
            TextButton(onPressed: () => Navigator.pop(c, 'wall'), child: const Text('Add closing wall')),
            FilledButton(onPressed: () => Navigator.pop(c, 'spread'), child: const Text('Spread the difference')),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 'measure' || choice == null) {
        setState(() {
          r.walls.add(Wall());
          _i = r.walls.length - 1;
          _syncField();
        });
        return;
      }
      if (choice == 'wall') r.autoClose();
      if (choice == 'spread') r.adjustClosure = true;
    }
    _save();
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final prev = Project(wallThickness: widget.project.wallThickness, unit: widget.project.unit, rooms: [
      Room.fromJson(r.toJson())
        ..x = 0
        ..y = 0
        ..rotation = 0
        ..walls.removeWhere((w) => w.length <= 0),
    ]);
    final pg = RoomGeom.of(prev.rooms.first, prev);
    final drawing = buildDrawing(prev, overallDims: false);
    final measured = r.walls.where((w) => w.length > 0).length;
    final canFinish = measured >= 3;
    final right = _wall.turn >= 0;

    return Scaffold(
      appBar: AppBar(title: Text(r.name)),
      body: Column(children: [
        SizedBox(
          height: 210,
          child: LayoutBuilder(builder: (c, cons) {
            return ColoredBox(
              color: AppColors.canvas,
              child: measured == 0
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Stand in a corner. Measure the wall in front of you,\nthen walk along the room wall after wall.',
                          textAlign: TextAlign.center,
                          style: AppText.body.copyWith(color: AppColors.inkSecondary),
                        ),
                      ),
                    )
                  : CustomPaint(
                      size: cons.biggest,
                      painter: PlanPainter(
                        drawing: drawing,
                        view: fitMatrix(drawing.bounds.inflate(40), cons.biggest, pad: 14),
                        openPath: pg.closed ? null : pg.path,
                        showWallNumbers: true,
                        numbered: pg,
                        highlightWall: _i < pg.path.length - 1 ? _i : null,
                      ),
                    ),
            );
          }),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 24), children: [
            if (_wall.sketched)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('Estimated from your drawing – measure this wall and type the real length.',
                    style: AppText.caption.copyWith(color: AppColors.info)),
              ),
            Row(children: [
              Text('WALL ${_i + 1}', style: AppText.label.copyWith(color: AppColors.goldLight)),
              const Spacer(),
              if (canFinish)
                Text('$measured walls measured', style: AppText.caption),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _len,
                  focusNode: _focus,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  textInputAction: TextInputAction.next,
                  style: AppText.numericXl,
                  decoration: const InputDecoration(hintText: 'Length', suffixText: 'cm'),
                  onChanged: _setLength,
                  onSubmitted: (_) => _next(),
                ),
              ),
              if (_arOk) ...[
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Measure with the camera (check only)',
                  iconSize: 28,
                  onPressed: _ar,
                  icon: const Icon(Icons.view_in_ar),
                ),
              ],
            ]),
            const SizedBox(height: 20),
            Text('AT THE END OF THIS WALL, THE CORNER TURNS', style: AppText.label),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: _turnButton(Icons.turn_left, 'Left', !right, () => _setTurn(-90))),
              const SizedBox(width: 12),
              Expanded(child: _turnButton(Icons.turn_right, 'Right', right, () => _setTurn(90))),
            ]),
            if (_wall.turn.abs() != 90)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('This corner has a special angle (${_wall.turn.toStringAsFixed(0)}°). '
                    'Use Professional mode to change it.', style: AppText.caption),
              ),
            const SizedBox(height: 24),
            Row(children: [
              OutlinedButton.icon(
                onPressed: _i == 0 ? null : _back,
                icon: const Icon(Icons.arrow_back),
                label: const Text('Back'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _wall.length > 0 ? _next : null,
                  icon: const Icon(Icons.arrow_forward),
                  label: const Text('Next wall'),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: canFinish ? _finish : null,
              icon: const Icon(Icons.check),
              label: Text(canFinish ? 'Finish room' : 'Measure at least 3 walls'),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _turnButton(IconData icon, String label, bool on, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            color: on ? AppColors.gold : AppColors.surface3,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: on ? AppColors.gold : AppColors.outlineStrong),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 30, color: on ? AppColors.black : AppColors.textSecondary),
            const SizedBox(width: 8),
            Text(label,
                style: AppText.title.copyWith(color: on ? AppColors.black : AppColors.textPrimary)),
          ]),
        ),
      );
}
