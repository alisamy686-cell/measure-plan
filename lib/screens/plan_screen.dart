import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_settings.dart';
import '../core/geometry/apartment_geometry.dart';
import '../core/geometry/snapping_engine.dart';
import '../core/history.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../drawing.dart';
import '../export/dxf_export.dart';
import '../features/room_builder/guided_walls_screen.dart';
import '../features/room_builder/new_room_screen.dart';
import '../models.dart';
import '../storage.dart';
import '../widgets/mode_chip.dart';
import '../widgets/plan_painter.dart';
import 'opening_editor_screen.dart';
import 'pdf_preview_screen.dart';
import 'project_info_screen.dart';
import 'room_editor_screen.dart';

enum Tool { move, pen, text, eraser }

const _palette = AppColors.markup;

class PlanScreen extends StatefulWidget {
  final Project project;
  const PlanScreen({super.key, required this.project});

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  Project get p => widget.project;
  double _s = 1;
  Offset _t = Offset.zero;
  bool _fitted = false;
  Size _size = Size.zero;
  Room? _sel;
  bool _snap = true;

  // gesture state
  double _s0 = 1;
  Offset _t0 = Offset.zero, _f0 = Offset.zero;
  Room? _drag;
  Offset _drag0 = Offset.zero;
  Note? _dragNote;

  // drawing tools
  Tool _tool = Tool.move;
  int _color = AppColors.markup[1];
  double _penW = 4; // cm
  bool _stylusOnly = false;
  Stroke? _live;
  int? _drawPointer;
  final Set<int> _pointers = {};

  Offset _toWorld(Offset s) => (s - _t) / _s;

  void _modeChanged() => setState(() {});

  History get _h => History.of(p);

  /// Records the change for undo/redo (and saves).
  void _done(String label, {String? mergeKey}) => _h.checkpoint(label, mergeKey: mergeKey);

  @override
  void initState() {
    super.initState();
    AppSettings.instance.addListener(_modeChanged);
    _h.addListener(_modeChanged);
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_modeChanged);
    _h.removeListener(_modeChanged);
    super.dispose();
  }

  void _undo() {
    _h.undo();
    if (_sel != null && !p.rooms.contains(_sel)) _sel = null;
    setState(() {});
  }

  void _redo() {
    _h.redo();
    if (_sel != null && !p.rooms.contains(_sel)) _sel = null;
    setState(() {});
  }

  void _fit() {
    if (_size == Size.zero) return;
    final d = buildDrawing(p);
    final r = d.bounds;
    final s = math.min((_size.width - 32) / math.max(r.width, 1),
        (_size.height - 32) / math.max(r.height, 1));
    setState(() {
      _s = s;
      _t = Offset(_size.width / 2, _size.height / 2) - r.center * s;
    });
  }


  // ---------------------------------------------------------------- gestures
  void _onStart(ScaleStartDetails d) {
    _s0 = _s;
    _t0 = _t;
    _f0 = d.localFocalPoint;
    _drag = null;
    _dragNote = null;
    if (d.pointerCount == 1 && _tool == Tool.move) {
      final n = _noteAt(_toWorld(d.localFocalPoint));
      if (n != null) {
        _dragNote = n;
        _drag0 = n.p;
        return;
      }
    }
    if (d.pointerCount == 1 && _sel != null && _tool == Tool.move && !_sel!.locked) {
      final g = RoomGeom.of(_sel!, p);
      if (g.contains(_toWorld(d.localFocalPoint))) {
        _drag = _sel;
        _drag0 = Offset(_sel!.x, _sel!.y);
      }
    }
  }

  void _onUpdate(ScaleUpdateDetails d) {
    if (_drawPointer != null) return;
    if (d.pointerCount == 1 && _tool == Tool.eraser) return;
    setState(() {
      if (_dragNote != null) {
        _dragNote!.p = _drag0 + (d.localFocalPoint - _f0) / _s;
      } else if (_drag != null) {
        final delta = (d.localFocalPoint - _f0) / _s;
        _drag!
          ..x = _drag0.dx + delta.dx
          ..y = _drag0.dy + delta.dy;
      } else {
        final ns = (_s0 * d.scale).clamp(0.02, 30.0);
        final w = (_f0 - _t0) / _s0;
        _s = ns;
        _t = d.localFocalPoint - w * ns;
      }
    });
  }

  void _onEnd(ScaleEndDetails d) {
    if (_dragNote != null) {
      _dragNote = null;
      _done('Move note');
      return;
    }
    if (_drag != null) {
      if (_snap) _snapRoom(_drag!);
      _drag = null;
      setState(() {});
      _done('Move room');
    }
  }

  void _onTap(TapUpDetails d) {
    final w = _toWorld(d.localPosition);
    if (_tool == Tool.text) {
      _editNote(_noteAt(w), w);
      return;
    }
    if (_tool != Tool.move) return;
    final n = _noteAt(w);
    if (n != null) {
      _editNote(n, w);
      return;
    }
    Room? hit;
    for (final r in p.rooms.reversed) {
      if (RoomGeom.of(r, p).contains(w)) {
        hit = r;
        break;
      }
    }
    setState(() => _sel = hit);
  }

  // ------------------------------------------------------------ annotations
  Note? _noteAt(Offset w) {
    final tol = 10 / _s;
    for (final n in p.notes.reversed) {
      final sz = PlanPainter.noteSize(n);
      if ((n.p & sz).inflate(tol).contains(w)) return n;
    }
    return null;
  }

  static double _segDist(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final l2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (l2 == 0) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / l2).clamp(0.0, 1.0);
    return (p - (a + ab * t)).distance;
  }

  void _eraseAt(Offset w) {
    final tol = 14 / _s;
    final before = p.strokes.length + p.notes.length;
    p.strokes.removeWhere((s) {
      if (s.pts.length == 1) return (s.pts.first - w).distance < tol + s.width;
      for (var i = 0; i + 1 < s.pts.length; i++) {
        if (_segDist(w, s.pts[i], s.pts[i + 1]) < tol + s.width / 2) return true;
      }
      return false;
    });
    final n = _noteAt(w);
    if (n != null) p.notes.remove(n);
    if (p.strokes.length + p.notes.length != before) {
      setState(() {});
    }
  }

  bool _penAllowed(PointerDeviceKind k) =>
      !_stylusOnly || k == PointerDeviceKind.stylus || k == PointerDeviceKind.invertedStylus;

  void _pDown(PointerDownEvent e) {
    _pointers.add(e.pointer);
    final w = _toWorld(e.localPosition);
    if (_pointers.length > 1) {
      if (_live != null) setState(() => _live = null);
      if (_drawPointer != null) _done('Erase');
      _drawPointer = null;
      return;
    }
    if (_tool == Tool.pen && _penAllowed(e.kind)) {
      _drawPointer = e.pointer;
      setState(() => _live = Stroke(pts: [w], color: _color, width: _penW));
    } else if (_tool == Tool.eraser ||
        (_tool == Tool.pen && e.kind == PointerDeviceKind.invertedStylus)) {
      _drawPointer = e.pointer;
      _eraseAt(w);
    }
  }

  void _pMove(PointerMoveEvent e) {
    if (e.pointer != _drawPointer) return;
    final w = _toWorld(e.localPosition);
    if (_live != null) {
      if ((w - _live!.pts.last).distance * _s >= 2) {
        setState(() => _live!.pts.add(w));
      }
    } else {
      _eraseAt(w);
    }
  }

  void _pUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (e.pointer != _drawPointer) return;
    _drawPointer = null;
    final s = _live;
    if (s != null) {
      setState(() {
        _live = null;
        p.strokes.add(s);
      });
      _done('Draw');
    } else {
      _done('Erase');
    }
  }

  Future<void> _clearDrawings() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clear all drawings and notes?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        p.strokes.clear();
        p.notes.clear();
      });
      _done('Clear drawings');
    }
  }

  Future<void> _editNote(Note? existing, Offset at) async {
    final c = TextEditingController(text: existing?.text ?? '');
    var color = existing?.color ?? _color;
    var size = existing?.size ?? 25.0;
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(existing == null ? 'Add note' : 'Edit note'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: c,
              autofocus: true,
              maxLines: 4,
              minLines: 1,
              decoration: const InputDecoration(hintText: 'Write here…'),
            ),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              for (final col in _palette)
                _ColorDot(color: col, selected: col == color, onTap: () => set(() => color = col)),
            ]),
            const SizedBox(height: 12),
            SegmentedButton<double>(
              segments: const [
                ButtonSegment(value: 15, label: Text('Small')),
                ButtonSegment(value: 25, label: Text('Medium')),
                ButtonSegment(value: 40, label: Text('Large')),
              ],
              selected: {size},
              onSelectionChanged: (s) => set(() => size = s.first),
            ),
          ]),
          actions: [
            if (existing != null)
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'delete'),
                  child: const Text('Delete', style: TextStyle(color: AppColors.error))),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'ok'), child: const Text('OK')),
          ],
        ),
      ),
    );
    if (res == 'delete' && existing != null) {
      setState(() => p.notes.remove(existing));
    } else if (res == 'ok' && c.text.trim().isNotEmpty) {
      setState(() {
        if (existing != null) {
          existing
            ..text = c.text.trimRight()
            ..color = color
            ..size = size;
        } else {
          final n = Note(p: at, text: c.text.trimRight(), color: color, size: size);
          p.notes.add(n);
        }
      });
    } else {
      return;
    }
    _done(existing == null ? 'Add note' : 'Edit note');
  }

  void _setTool(Tool t) => setState(() {
        _tool = t;
        _sel = null;
        _live = null;
        _drawPointer = null;
      });

  Widget _toolBtn(Tool t, IconData icon, String tip) {
    final on = _tool == t;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: on ? AppColors.gold : AppColors.surface1,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _setTool(t),
          child: Tooltip(
            message: tip,
            child: SizedBox(
              width: 56,
              height: 56,
              child: Icon(icon, color: on ? AppColors.black : AppColors.textSecondary),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolOptions() {
    if (_tool == Tool.move) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (_tool == Tool.pen || _tool == Tool.text)
              for (final col in _palette)
                _ColorDot(color: col, selected: col == _color, onTap: () => setState(() => _color = col)),
            if (_tool == Tool.pen) ...[
              const SizedBox(width: 4),
              for (final w in const [2.0, 4.0, 8.0])
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Line width',
                  onPressed: () => setState(() => _penW = w),
                  icon: Container(
                    width: 22,
                    height: w + 1,
                    decoration: BoxDecoration(
                      color: _penW == w ? Color(_color) : AppColors.outlineStrong,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: _stylusOnly ? 'Pen only (finger pans)' : 'Finger and pen draw',
                isSelected: _stylusOnly,
                onPressed: () => setState(() => _stylusOnly = !_stylusOnly),
                icon: Icon(_stylusOnly ? Icons.edit_note : Icons.touch_app,
                    color: _stylusOnly ? Theme.of(context).colorScheme.primary : null),
              ),
            ],
            if (_tool == Tool.text)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: Text('Tap on the plan to write'),
              ),
            if (_tool == Tool.eraser)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: Text('Touch a drawing or note to erase it'),
              ),
          ]),
        ),
      ),
    );
  }

  void _snapRoom(Room room) {
    final r = snapRoom(room, p);
    room.x += r.delta.dx;
    room.y += r.delta.dy;
    if (r.snapped) HapticFeedback.selectionClick();
  }

  // ---------------------------------------------------------------- actions
  Future<void> _editRoom(Room r) async {
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => RoomEditorScreen(project: p, room: r)));
    r.removeEmptyWalls();
    if (r.walls.isEmpty) {
      p.rooms.remove(r);
      if (identical(_sel, r)) _sel = null;
    }
    _done('Edit room');
    setState(() {});
  }

  Future<void> _addRoom() async {
    final res = await Navigator.push<NewRoomResult>(
        context,
        MaterialPageRoute(
            builder: (_) => NewRoomScreen(defaultName: 'Room ${p.rooms.length + 1}')));
    if (res == null || !mounted) return;
    final r = res.room;
    if (p.rooms.isNotEmpty) {
      final b = buildDrawing(p, overallDims: false).bounds;
      r.x = b.right + 60;
      r.y = b.top + 30;
    }
    p.rooms.add(r);
    _sel = r;
    _done('Add room');
    final simple = !AppSettings.instance.isPro;
    if (res.sketched) {
      // a drawing is only a starting point: confirm every length
      if (simple) {
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => GuidedWallsScreen(project: p, room: r, startAt: 0)));
        r.removeEmptyWalls();
        _done('Confirm walls');
      } else {
        await _editRoom(r);
      }
    } else if (res.wallByWall && simple) {
      await Navigator.push(context,
          MaterialPageRoute(builder: (_) => GuidedWallsScreen(project: p, room: r)));
      r.removeEmptyWalls();
      if (r.walls.isEmpty) {
        p.rooms.remove(r);
        _sel = null;
      }
      _done('Measure walls');
    } else if (res.wallByWall || !simple) {
      await _editRoom(r);
    }
    if (!mounted) return;
    setState(() {});
    _fit();
    if (simple && _sel != null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Room added. Use Door and Window below to add openings.')));
    }
  }

  /// Simple-mode shortcut: add a door or window to the selected room.
  Future<void> _addOpening(Room r, OpeningType type) async {
    if (!RoomGeom.of(r, p).closed) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Finish the room walls first.')));
      return;
    }
    final o = Opening(type: type);
    if (type == OpeningType.window) {
      o
        ..width = 120
        ..height = 120
        ..sill = 100;
    }
    final res = await Navigator.push<String>(
        context,
        MaterialPageRoute(
            builder: (_) => OpeningEditorScreen(project: p, room: r, opening: o, isNew: true)));
    if (res == 'save') r.openings.add(o);
    _done(type == OpeningType.door ? 'Add door' : 'Add window');
    if (mounted) setState(() {});
  }

  void _toggleLock(Room r) {
    setState(() => r.locked = !r.locked);
    _done(r.locked ? 'Lock room' : 'Unlock room');
  }

  void _issuesSheet(ApartmentGeometry apt) {
    final pro = AppSettings.instance.isPro;
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
          Text('Check your plan', style: AppText.h2),
          const SizedBox(height: 8),
          for (final i in apt.issues)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                  i.kind == IssueKind.overlap ? Icons.layers_clear : Icons.warning_amber,
                  color: AppColors.warning),
              title: Text(pro ? i.pro : i.simple),
              onTap: () {
                Navigator.pop(c);
                setState(() => _sel = p.rooms[i.rooms.first]);
              },
            ),
        ]),
      ),
    );
  }

  void _rotate(Room r) {
    setState(() => r.rotation = (r.rotation + 90) % 360);
    _done('Rotate room');
  }

  void _duplicate(Room r) {
    final c = r.copy()
      ..name = '${r.name} copy'
      ..x = r.x + 50
      ..y = r.y + 50;
    setState(() {
      p.rooms.add(c);
      _sel = c;
    });
    _done('Duplicate room');
  }

  Future<void> _delete(Room r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete "${r.name}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        p.rooms.remove(r);
        _sel = null;
      });
      _done('Delete room');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('"${r.name}" deleted'),
          action: SnackBarAction(label: 'Undo', onPressed: _undo),
        ));
      }
    }
  }

  void _roomsSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final r in p.rooms)
            Builder(builder: (_) {
              final g = RoomGeom.of(r, p);
              return ListTile(
                title: Text(r.name),
                subtitle: Text(g.closed
                    ? '${g.area.toStringAsFixed(2)} m² · ${r.walls.length} walls · ${r.openings.length} openings'
                    : 'Not closed (${r.walls.length} walls)'),
                trailing: g.closed && g.misclosure > 5
                    ? const Icon(Icons.warning_amber, color: AppColors.warning)
                    : null,
                onTap: () {
                  Navigator.pop(c);
                  _editRoom(r);
                },
              );
            }),
          ListTile(
            title: Text('${p.rooms.length} rooms · ${ApartmentGeometry.of(p).shared.length} shared walls',
                style: AppText.caption),
          ),
          ListTile(
            title: const Text('Total net area', style: TextStyle(fontWeight: FontWeight.bold)),
            trailing: Text('${p.totalArea.toStringAsFixed(2)} m²',
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ]),
      ),
    );
  }

  Future<void> _exportDxf() async {
    final dir = await getTemporaryDirectory();
    final safe = p.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    final f = File('${dir.path}/${safe.isEmpty ? 'plan' : safe}.dxf');
    await f.writeAsString(buildDxf(p));
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path, mimeType: 'application/dxf')],
      subject: '${p.name} – DXF plan',
    ));
  }

  @override
  Widget build(BuildContext context) {
    final drawing = buildDrawing(p);
    final apt = ApartmentGeometry.of(p);
    final view = Matrix4.identity()
      ..translateByDouble(_t.dx, _t.dy, 0, 1)
      ..scaleByDouble(_s, _s, 1, 1);
    final sel = _sel != null && p.rooms.contains(_sel) ? RoomGeom.of(_sel!, p) : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(p.name, overflow: TextOverflow.ellipsis),
        actions: [
          const ModeChip(),
          IconButton(
              tooltip: 'Rooms list',
              icon: const Icon(Icons.list_alt),
              onPressed: _roomsSheet),
          IconButton(
            tooltip: 'Export PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: p.rooms.isEmpty && p.strokes.isEmpty && p.notes.isEmpty
                ? null
                : () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => PdfPreviewScreen(project: p))),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'dxf') _exportDxf();
              if (v == 'mplan') {
                final f = await Storage.exportProject(p);
                await SharePlus.instance.share(ShareParams(
                  files: [XFile(f.path, mimeType: 'application/json')],
                  subject: '${p.name} – MeasurePlan project',
                ));
              }
              if (v == 'info') {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => ProjectInfoScreen(project: p)));
                _done('Project info');
                setState(() {});
              }
              if (v == 'snap') setState(() => _snap = !_snap);
              if (v == 'grid') AppSettings.instance.toggleGrid();
              if (v == 'clear') _clearDrawings();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'info', child: Text('Project info & settings')),
              PopupMenuItem(
                  value: 'dxf',
                  enabled: p.rooms.isNotEmpty,
                  child: const Text('Export DXF (AutoCAD)')),
              const PopupMenuItem(value: 'mplan', child: Text('Export project file (.mplan)')),
              CheckedPopupMenuItem(value: 'snap', checked: _snap, child: const Text('Snap rooms')),
              CheckedPopupMenuItem(
                  value: 'grid',
                  checked: AppSettings.instance.showGrid,
                  child: const Text('Show grid')),
              PopupMenuItem(
                  value: 'clear',
                  enabled: p.strokes.isNotEmpty || p.notes.isNotEmpty,
                  child: const Text('Clear drawings & notes')),
            ],
          ),
        ],
      ),
      floatingActionButton: _sel == null && _tool == Tool.move
          ? FloatingActionButton.extended(
              onPressed: _addRoom,
              icon: const Icon(Icons.add),
              label: const Text('Add room'))
          : null,
      body: Column(children: [
        Expanded(
          child: LayoutBuilder(builder: (c, cons) {
            _size = cons.biggest;
            if (!_fitted && _size.width > 0) {
              _fitted = true;
              WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
            }
            return Stack(children: [
              Positioned.fill(
                child: Listener(
                  onPointerDown: _pDown,
                  onPointerMove: _pMove,
                  onPointerUp: _pUp,
                  onPointerCancel: _pUp,
                  child: GestureDetector(
                    onScaleStart: _onStart,
                    onScaleUpdate: _onUpdate,
                    onScaleEnd: _onEnd,
                    onTapUp: _onTap,
                    child: ClipRect(
                      child: ColoredBox(
                        color: AppColors.canvas,
                        child: CustomPaint(
                        painter: PlanPainter(
                            drawing: drawing,
                            view: view,
                            selected: sel,
                            liveStroke: _live,
                            markers: [for (final i in apt.issues) i.at],
                            grid: AppSettings.instance.showGrid),
                        child: const SizedBox.expand(),
                      ),
                      ),
                    ),
                  ),
                ),
              ),
              if (p.rooms.isEmpty)
                Center(
                    child: Text('Tap "Add room" to draw your first room.',
                        textAlign: TextAlign.center,
                        style: AppText.body.copyWith(color: AppColors.inkMuted))),
              Positioned(
                right: 12,
                top: 12,
                child: Column(children: [
                  _miniBtn(Icons.fit_screen, 'Fit', _fit),
                  const SizedBox(height: 8),
                  _NorthBadge(angle: p.northAngle),
                ]),
              ),
              Positioned(
                left: 12,
                top: 12,
                child: Column(children: [
                  _toolBtn(Tool.move, Icons.pan_tool_alt_outlined, 'Move / select'),
                  _toolBtn(Tool.pen, Icons.edit, 'Draw'),
                  _toolBtn(Tool.text, Icons.text_fields, 'Write text'),
                  _toolBtn(Tool.eraser, Icons.auto_fix_normal, 'Eraser'),
                  const SizedBox(height: 10),
                  _histBtn(Icons.undo, _h.canUndo ? 'Undo: ${_h.undoLabel}' : 'Undo',
                      _h.canUndo ? _undo : null),
                  _histBtn(Icons.redo, _h.canRedo ? 'Redo: ${_h.redoLabel}' : 'Redo',
                      _h.canRedo ? _redo : null),
                ]),
              ),
              Positioned(
                left: 72,
                right: 72,
                top: 12,
                child: Center(
                  child: _tool != Tool.move
                      ? _toolOptions()
                      : _sel != null
                          ? Card(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                child: Text(
                                    _sel!.locked
                                        ? 'This room is locked'
                                        : 'Drag the selected room to move it',
                                    style: Theme.of(context).textTheme.bodySmall),
                              ),
                            )
                          : apt.issues.isEmpty
                              ? const SizedBox.shrink()
                              : ActionChip(
                                  avatar: const Icon(Icons.warning_amber,
                                      size: 18, color: AppColors.warning),
                                  label: Text(apt.issues.length == 1
                                      ? '1 thing to check'
                                      : '${apt.issues.length} things to check'),
                                  onPressed: () => _issuesSheet(apt),
                                ),
                ),
              ),
            ]);
          }),
        ),
        if (_sel != null && sel != null)
          Container(
            decoration: const BoxDecoration(
              color: AppColors.surface1,
              border: Border(top: BorderSide(color: AppColors.outline)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 4, 6),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    Expanded(
                      child: Text(_sel!.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title),
                    ),
                    Text(sel.closed ? '${sel.area.toStringAsFixed(2)} m²' : 'Not closed',
                        style: AppText.numeric.copyWith(color: AppColors.goldLight)),
                    IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _sel = null)),
                  ]),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      if (!AppSettings.instance.isPro) ...[
                        _action(Icons.door_front_door_outlined, 'Door',
                            () => _addOpening(_sel!, OpeningType.door)),
                        _action(Icons.window_outlined, 'Window',
                            () => _addOpening(_sel!, OpeningType.window)),
                      ],
                      _action(Icons.edit_outlined, 'Edit', () => _editRoom(_sel!)),
                      _action(Icons.rotate_90_degrees_cw, 'Rotate', () => _rotate(_sel!)),
                      _action(_sel!.locked ? Icons.lock : Icons.lock_open,
                          _sel!.locked ? 'Unlock' : 'Lock', () => _toggleLock(_sel!)),
                      _action(Icons.copy, 'Duplicate', () => _duplicate(_sel!)),
                      _action(Icons.delete_outline, 'Delete', () => _delete(_sel!),
                          color: AppColors.error),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _histBtn(IconData icon, String tip, VoidCallback? onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: AppColors.surface1,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Tooltip(
              message: tip,
              child: SizedBox(
                width: 56,
                height: 48,
                child: Icon(icon,
                    color: onTap == null ? AppColors.outlineStrong : AppColors.goldLight),
              ),
            ),
          ),
        ),
      );

  Widget _action(IconData icon, String label, VoidCallback onTap, {Color? color}) => InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: SizedBox(
          width: 72,
          height: 56,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: color ?? AppColors.textSecondary),
            const SizedBox(height: 2),
            Text(label, style: AppText.caption.copyWith(color: color ?? AppColors.textSecondary)),
          ]),
        ),
      );

  Widget _miniBtn(IconData i, String tip, VoidCallback f) => Material(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(12),
        child: IconButton(
            tooltip: tip, icon: Icon(i, color: AppColors.textSecondary), onPressed: f),
      );
}

class _ColorDot extends StatelessWidget {
  final int color;
  final bool selected;
  final VoidCallback onTap;
  const _ColorDot({required this.color, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.all(5),
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: Color(color),
            shape: BoxShape.circle,
            border: Border.all(
                color: selected ? AppColors.gold : AppColors.outline, width: selected ? 3 : 1.5),
          ),
        ),
      );
}

class _NorthBadge extends StatelessWidget {
  final double angle;
  const _NorthBadge({required this.angle});
  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.surface1,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Transform.rotate(
            angle: angle * math.pi / 180,
            child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.navigation, size: 20, color: AppColors.goldLight),
              Text('N', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppColors.paper)),
            ]),
          ),
        ),
      );
}
