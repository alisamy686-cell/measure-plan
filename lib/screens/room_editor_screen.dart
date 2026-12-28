
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ar.dart';
import '../core/app_settings.dart';
import '../core/commands/project_commands.dart';
import '../core/geometry/polygon_edit.dart' show LengthPolicy, lengthPolicies;
import '../core/history.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../drawing.dart';
import '../models.dart';
import '../storage.dart';
import '../widgets/plan_painter.dart';
import 'opening_editor_screen.dart';

/// Builds a one-room project in local (unrotated) coordinates for previews.
Project previewProject(Project p, Room r) {
  final c = Room.fromJson(r.toJson())
    ..x = 0
    ..y = 0
    ..rotation = 0;
  return Project(wallThickness: p.wallThickness, unit: p.unit, rooms: [c]);
}

class RoomEditorScreen extends StatefulWidget {
  final Project project;
  final Room room;
  const RoomEditorScreen({super.key, required this.project, required this.room});

  @override
  State<RoomEditorScreen> createState() => _RoomEditorScreenState();
}

class _RoomEditorScreenState extends State<RoomEditorScreen> {
  Room get r => widget.room;
  Project get p => widget.project;
  late final _name = TextEditingController(text: r.name);
  late final _height = TextEditingController(text: _fmt(r.height));
  final Map<Wall, FocusNode> _focus = {};
  int? _activeWall;
  bool _arOk = false;

  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  @override
  void initState() {
    super.initState();
    _h.addListener(_onHistory);
    ArMeasure.isSupported().then((v) {
      if (mounted) setState(() => _arOk = v);
    });
    if (r.walls.isEmpty) {
      r.walls.add(Wall());
    }
  }

  @override
  void dispose() {
    _h.removeListener(_onHistory);
    r.removeEmptyWalls();
    Storage.save(p);
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  void _cleanOpenings() =>
      r.openings.removeWhere((o) => o.wall >= r.walls.length);

  FocusNode _node(Wall w) => _focus.putIfAbsent(w, () {
        final f = FocusNode();
        f.addListener(() {
          if (f.hasFocus) setState(() => _activeWall = r.walls.indexOf(w));
        });
        return f;
      });

  History get _h => History.of(p);

  /// Records the change for undo/redo (typing bursts merge into one step) and saves.
  void _changed() {
    setState(() {});
    _h.checkpoint('Edit ${r.name}', mergeKey: 'room:${r.id}');
  }

  void _onHistory() {
    if (!mounted) return;
    // The room may have been restored to an older state: re-sync the fields.
    if (_name.text != r.name) _name.text = r.name;
    final h = _fmt(r.height);
    if (_height.text != h) _height.text = h;
    setState(() {});
  }

  void _addWall({int? at, bool focus = true}) {
    final w = Wall();
    setState(() {
      if (at != null) {
        for (final o in r.openings) {
          if (o.wall >= at) o.wall++;
        }
      }
      r.walls.insert(at ?? r.walls.length, w);
    });
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _node(w).requestFocus());
    }
    _changed();
  }

  void _removeWall(int i) {
    setState(() => r.removeWallAt(i));
    _changed();
  }

  /// Adds (or re-computes) the final wall so the room closes exactly.
  void _autoClose() {
    final w = r.autoClose();
    if (w == null) return;
    _changed();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Closing wall W${r.walls.length} = ${_fmt(w.length)} cm added')));
  }

  /// Polygon rooms: a typed or AR length goes through the validated
  /// command (keeps angles when it can, moves one corner otherwise).
  void _polyLength(int i, double cm, MeasureSource src) {
    final pols = lengthPolicies(r, i);
    final err = ProjectCommands(p).setWallLength(r.id, i, cm,
        pols.contains(LengthPolicy.keepAngles) ? LengthPolicy.keepAngles : LengthPolicy.moveCorner,
        source: src);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
    setState(() {});
  }

  Future<void> _rectangle() async {
    final a = TextEditingController(), b = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Rectangular room'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: a,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Length (W1, W3)', suffixText: 'cm')),
          const SizedBox(height: 12),
          TextField(
              controller: b,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Width (W2, W4)', suffixText: 'cm')),
          const SizedBox(height: 8),
          const Text('This replaces the current walls.', style: TextStyle(fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Create')),
        ],
      ),
    );
    final l = double.tryParse(a.text), w = double.tryParse(b.text);
    if (ok == true && l != null && w != null && l > 0 && w > 0) {
      setState(() {
        r.walls
          ..clear()
          ..addAll([Wall(length: l), Wall(length: w), Wall(length: l), Wall(length: w)]);
        _cleanOpenings();
      });
      _changed();
    }
  }

  Future<void> _wallMenu(int i) async {
    final w = r.walls[i];
    final a = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text('Wall W${i + 1}', style: const TextStyle(fontWeight: FontWeight.bold))),
          if (AppSettings.instance.isPro) ...[
            if (!r.isPolygon)
            ListTile(
                leading: const Icon(Icons.rotate_right),
                title: const Text('Custom corner angle…'),
                subtitle: Text('Current turn: ${_fmt(w.turn)}°'),
                onTap: () => Navigator.pop(c, 'angle')),
            ListTile(
                leading: const Icon(Icons.line_weight),
                title: const Text('Wall thickness…'),
                subtitle: Text(w.thickness == null
                    ? 'Project default (${_fmt(p.wallThickness)} cm)'
                    : '${_fmt(w.thickness!)} cm'),
                onTap: () => Navigator.pop(c, 'thick')),
          ],
          if (!r.isPolygon) ...[
          ListTile(
              leading: const Icon(Icons.vertical_align_top),
              title: const Text('Insert wall before'),
              onTap: () => Navigator.pop(c, 'insert')),
          ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.error),
              title: const Text('Delete wall'),
              onTap: () => Navigator.pop(c, 'del')),
          ] else
            const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Corners are added, moved and deleted on the plan.')),
        ]),
      ),
    );
    if (!mounted) return;
    switch (a) {
      case 'angle':
        final v1 = await _askNumber('Turn after W${i + 1}',
            'Right turn is positive (90), left turn is negative (-90). '
                'Example: a 135° interior corner = turn 45.',
            w.turn, '°');
        if (v1 != null) {
          w.turn = v1.clamp(-180, 180).toDouble();
          _changed();
        }
      case 'thick':
        final v2 = await _askNumber('Thickness of W${i + 1}',
            'Leave empty to use the project default.', w.thickness, 'cm',
            allowEmpty: true);
        if (v2 != null) {
          ProjectCommands(p).setWallThickness(r.id, i, v2 < 0 ? null : v2);
          _changed();
        }
      case 'insert':
        _addWall(at: i);
      case 'del':
        _removeWall(i);
    }
  }

  /// Returns the number, -1 for "empty" (if allowed), or null when cancelled.
  Future<double?> _askNumber(String title, String help, double? init, String unit,
      {bool allowEmpty = false}) async {
    final c = TextEditingController(text: init == null ? '' : _fmt(init));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: c,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: InputDecoration(suffixText: unit),
          ),
          const SizedBox(height: 8),
          Text(help, style: const TextStyle(fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('OK')),
        ],
      ),
    );
    if (ok != true) return null;
    if (c.text.trim().isEmpty) return allowEmpty ? -1 : null;
    return double.tryParse(c.text.trim());
  }

  Future<void> _editOpening(Opening? o) async {
    if (!RoomGeom.of(r, p).closed) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Close the room first (at least 3 walls).')));
      return;
    }
    final isNew = o == null;
    final edit = o ?? Opening(wall: _activeWall ?? 0);
    final res = await Navigator.push<String>(
        context,
        MaterialPageRoute(
            builder: (_) =>
                OpeningEditorScreen(project: p, room: r, opening: edit, isNew: isNew)));
    if (res == 'save' && isNew) r.openings.add(edit);
    if (res == 'delete') r.openings.remove(edit);
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final g = RoomGeom.of(r, p);
    final prev = previewProject(p, r);
    final pg = RoomGeom.of(prev.rooms.first, prev);
    final drawing = buildDrawing(prev, overallDims: false);
    final n = r.walls.length;

    var misColor = AppColors.success;
    if (g.misclosure > 2) misColor = AppColors.warning;
    if (g.misclosure > 5) misColor = AppColors.error;
    final pro = AppSettings.instance.isPro;
    final gap = g.misclosure.toStringAsFixed(1);
    final closureText = pro
        ? 'Misclosure $gap cm${r.adjustClosure ? ' (compass rule)' : ''}'
        : g.misclosure <= 0.5
            ? 'The room closes ✓'
            : "The room doesn't close – $gap cm gap at the end";

    return Scaffold(
      appBar: AppBar(
        title: Text(r.name),
        actions: [
          IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo),
              onPressed: _h.canUndo ? _h.undo : null),
          IconButton(
              tooltip: 'Redo',
              icon: const Icon(Icons.redo),
              onPressed: _h.canRedo ? _h.redo : null),
          if (!r.isPolygon)
            IconButton(
                tooltip: 'Rectangle',
                icon: const Icon(Icons.crop_square),
                onPressed: _rectangle),
        ],
      ),
      body: Column(children: [
        SizedBox(
          height: 230,
          child: LayoutBuilder(builder: (c, cons) {
            final b = drawing.bounds.inflate(40);
            return Container(
              color: AppColors.canvas,
              child: CustomPaint(
                size: cons.biggest,
                painter: PlanPainter(
                  drawing: drawing,
                  view: fitMatrix(b, cons.biggest, pad: 12),
                  openPath: pg.closed ? null : pg.path,
                  showWallNumbers: true,
                  numbered: pg,
                  highlightWall: _activeWall,
                ),
              ),
            );
          }),
        ),
        Material(
          color: n < 3 ? AppColors.surface1 : misColor.withValues(alpha: 0.14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: Row(children: [
              Expanded(
                child: r.isPolygon
                    ? Text('Shaped on the plan${g.closed ? '   ·   ${g.area.toStringAsFixed(2)} m²' : ''}',
                        style: AppText.bodyStrong.copyWith(color: AppColors.success))
                    : n < 3
                    ? Text('Walk around the room and enter each wall. '
                        'Green dot = start, red dot = where you are.', style: AppText.caption)
                    : Text(
                        '$closureText${g.closed ? '   ·   ${g.area.toStringAsFixed(2)} m²' : ''}',
                        style: AppText.bodyStrong.copyWith(color: misColor)),
              ),
              if (n >= 2 && !r.isPolygon)
                TextButton(onPressed: _autoClose, child: const Text('Auto-close')),
            ]),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
            children: [
              Row(children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Room name'),
                    textCapitalization: TextCapitalization.words,
                    onChanged: (v) {
                      r.name = v.trim().isEmpty ? 'Room' : v.trim();
                      _changed();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _height,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Ceiling', suffixText: 'cm'),
                    onChanged: (v) {
                      final d = double.tryParse(v);
                      if (d != null) {
                        r.height = d;
                        _changed();
                      }
                    },
                  ),
                ),
              ]),
              Wrap(spacing: 6, children: [
                for (final s in const ['Living', 'Bedroom', 'Kitchen', 'Bathroom', 'Hall', 'Balcony', 'Dining', 'Store'])
                  ActionChip(
                    label: Text(s),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _name.text = s;
                      r.name = s;
                      r.type = roomTypeFromName(s);
                      _changed();
                    },
                  ),
              ]),
              if (n >= 3 && !r.isPolygon)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(pro
                      ? 'Distribute closing error over all walls'
                      : 'Spread the small difference over all walls'),
                  value: r.adjustClosure,
                  onChanged: (v) {
                    r.adjustClosure = v;
                    _changed();
                  },
                ),
              const SizedBox(height: 4),
              Text('Walls (clockwise or anti-clockwise, inside faces)',
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              for (var i = 0; i < n; i++)
                _WallRow(
                  key: ObjectKey(r.walls[i]),
                  index: i,
                  wall: r.walls[i],
                  isLast: i == n - 1,
                  focus: _node(r.walls[i]),
                  arEnabled: _arOk,
                  onChanged: _changed,
                  onNext: () {
                    if (i == n - 1) {
                      if (r.isPolygon) {
                        FocusScope.of(context).unfocus();
                      } else {
                        _addWall();
                      }
                    } else {
                      _node(r.walls[i + 1]).requestFocus();
                    }
                  },
                  onMenu: () => _wallMenu(i),
                  polygon: r.isPolygon,
                  onLength: (cm, src) => _polyLength(i, cm, src),
                ),
              if (!r.isPolygon)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                    onPressed: () => _addWall(),
                    icon: const Icon(Icons.add),
                    label: const Text('Add wall')),
              ),
              const Divider(height: 24),
              Row(children: [
                Expanded(
                    child: Text('Doors & windows',
                        style: Theme.of(context).textTheme.titleSmall)),
                FilledButton.tonalIcon(
                    onPressed: () => _editOpening(null),
                    icon: const Icon(Icons.add),
                    label: const Text('Add')),
              ]),
              for (final o in r.openings)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(switch (o.type) {
                    OpeningType.door => Icons.door_front_door_outlined,
                    OpeningType.window => Icons.window_outlined,
                    OpeningType.opening => Icons.crop_portrait,
                  }),
                  title: Text('${o.label} on W${o.wall + 1}'),
                  subtitle: Text('${_fmt(o.width)} × ${_fmt(o.height)} cm'
                      '${o.type == OpeningType.window ? ' · sill ${_fmt(o.sill)}' : ''}'
                      ' · ${_fmt(o.offset)} cm from start'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _editOpening(o),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _WallRow extends StatefulWidget {
  final int index;
  final Wall wall;
  final bool isLast;
  final FocusNode focus;
  final bool arEnabled;
  final VoidCallback onChanged, onNext, onMenu;
  final bool polygon;
  final void Function(double cm, MeasureSource src)? onLength;

  const _WallRow({
    super.key,
    required this.index,
    required this.wall,
    required this.isLast,
    required this.focus,
    required this.arEnabled,
    required this.onChanged,
    required this.onNext,
    required this.onMenu,
    this.polygon = false,
    this.onLength,
  });

  @override
  State<_WallRow> createState() => _WallRowState();
}

class _WallRowState extends State<_WallRow> {
  late final _c = TextEditingController(
      text: widget.wall.length > 0 ? _RoomEditorScreenState._fmt(widget.wall.length) : '');

  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_blur);
  }

  @override
  void dispose() {
    widget.focus.removeListener(_blur);
    super.dispose();
  }

  /// Polygon rooms apply a typed length when the field is left.
  void _blur() {
    if (widget.focus.hasFocus || !widget.polygon) return;
    _commitPolygon();
  }

  void _commitPolygon() {
    final v = double.tryParse(_c.text);
    if (v == null || v <= 0 || (v - widget.wall.length).abs() < 0.01) return;
    widget.onLength?.call(v, MeasureSource.manuallyCorrected);
  }

  @override
  void didUpdateWidget(covariant _WallRow old) {
    super.didUpdateWidget(old);
    final cur = double.tryParse(_c.text) ?? 0;
    if ((cur - widget.wall.length).abs() > 0.01 && !widget.focus.hasFocus) {
      _c.text = widget.wall.length > 0
          ? _RoomEditorScreenState._fmt(widget.wall.length)
          : '';
    }
  }

  Future<void> _ar() async {
    final v = await ArMeasure.measure();
    if (v == null || !mounted) return;
    final rounded = (v * 2).roundToDouble() / 2; // 0.5 cm
    _c.text = _RoomEditorScreenState._fmt(rounded);
    if (widget.polygon) {
      widget.onLength?.call(rounded, MeasureSource.arMeasured);
      return;
    }
    widget.wall
      ..length = rounded
      ..sketched = false
      ..recordMeasurement(rounded, MeasureSource.arMeasured);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.wall;
    final t = w.turn;
    final isR = (t - 90).abs() < 0.01, isL = (t + 90).abs() < 0.01;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        SizedBox(
          width: 40,
          child: Text('W${widget.index + 1}',
              style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
        Expanded(
          child: TextField(
            controller: _c,
            focusNode: widget.focus,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              suffixText: 'cm',
              hintText: 'Length',
              helperText: w.sketched
                  ? 'Estimated – measure it'
                  : (w.thickness != null ? 't = ${w.thickness!.toStringAsFixed(0)} cm' : null),
              helperStyle: w.sketched ? const TextStyle(color: AppColors.info) : null,
            ),
            onChanged: (v) {
              if (widget.polygon) return; // applied on submit / leaving the field
              w.length = double.tryParse(v) ?? 0;
              w.sketched = false;
              widget.onChanged();
            },
            onSubmitted: (_) {
              if (widget.polygon) _commitPolygon();
              widget.onNext();
            },
          ),
        ),
        if (widget.arEnabled)
          IconButton(
              tooltip: 'Measure with camera (AR)',
              icon: const Icon(Icons.view_in_ar),
              onPressed: _ar),
        const SizedBox(width: 4),
        Tooltip(
          message: 'Corner after this wall',
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
                minimumSize: const Size(84, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: widget.polygon
                ? null
                : () {
                    w.turn = isR ? -90 : 90;
                    widget.onChanged();
                  },
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(isL ? Icons.turn_left : Icons.turn_right, size: 18),
              const SizedBox(width: 4),
              Text(isR
                  ? (AppSettings.instance.isPro ? 'R 90°' : 'Right')
                  : isL
                      ? (AppSettings.instance.isPro ? 'L 90°' : 'Left')
                      : '${t.toStringAsFixed(0)}°'),
            ]),
          ),
        ),
        IconButton(icon: const Icon(Icons.more_vert), onPressed: widget.onMenu),
      ]),
    );
  }
}
