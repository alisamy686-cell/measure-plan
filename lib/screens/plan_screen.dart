import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../drawing.dart';
import '../export/dxf_export.dart';
import '../models.dart';
import '../storage.dart';
import '../widgets/plan_painter.dart';
import 'pdf_preview_screen.dart';
import 'project_info_screen.dart';
import 'room_editor_screen.dart';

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

  Offset _toWorld(Offset s) => (s - _t) / _s;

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

  Future<void> _save() => Storage.save(p);

  // ---------------------------------------------------------------- gestures
  void _onStart(ScaleStartDetails d) {
    _s0 = _s;
    _t0 = _t;
    _f0 = d.localFocalPoint;
    _drag = null;
    if (d.pointerCount == 1 && _sel != null) {
      final g = RoomGeom.of(_sel!, p);
      if (g.contains(_toWorld(d.localFocalPoint))) {
        _drag = _sel;
        _drag0 = Offset(_sel!.x, _sel!.y);
      }
    }
  }

  void _onUpdate(ScaleUpdateDetails d) {
    setState(() {
      if (_drag != null) {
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
    if (_drag != null) {
      if (_snap) _snapRoom(_drag!);
      _drag = null;
      setState(() {});
      _save();
    }
  }

  void _onTap(TapUpDetails d) {
    final w = _toWorld(d.localPosition);
    Room? hit;
    for (final r in p.rooms.reversed) {
      if (RoomGeom.of(r, p).contains(w)) {
        hit = r;
        break;
      }
    }
    setState(() => _sel = hit);
  }

  /// Snap axis-aligned edges of [room] to other rooms: wall-to-wall (gap =
  /// wall thickness) or in line (gap = 0).
  void _snapRoom(Room room) {
    final g = RoomGeom.of(room, p);
    if (!g.closed) return;
    const tol = 25.0;
    double? bestX, bestY;
    for (final o in p.rooms) {
      if (identical(o, room)) continue;
      final og = RoomGeom.of(o, p);
      if (!og.closed) continue;
      for (var i = 0; i < g.inner.length; i++) {
        final a = g.inner[i], b = g.inner[(i + 1) % g.inner.length];
        for (var j = 0; j < og.inner.length; j++) {
          final c = og.inner[j], e = og.inner[(j + 1) % og.inner.length];
          final t = og.thick[j];
          if ((a.dx - b.dx).abs() < 1 && (c.dx - e.dx).abs() < 1) {
            for (final cand in [c.dx - a.dx, c.dx + t - a.dx, c.dx - t - a.dx]) {
              if (cand.abs() < tol && (bestX == null || cand.abs() < bestX.abs())) {
                bestX = cand;
              }
            }
          }
          if ((a.dy - b.dy).abs() < 1 && (c.dy - e.dy).abs() < 1) {
            for (final cand in [c.dy - a.dy, c.dy + t - a.dy, c.dy - t - a.dy]) {
              if (cand.abs() < tol && (bestY == null || cand.abs() < bestY.abs())) {
                bestY = cand;
              }
            }
          }
        }
      }
    }
    room.x += bestX ?? 0;
    room.y += bestY ?? 0;
  }

  // ---------------------------------------------------------------- actions
  Future<void> _editRoom(Room r) async {
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => RoomEditorScreen(project: p, room: r)));
    r.walls.removeWhere((w) => w.length <= 0);
    r.openings.removeWhere((o) => o.wall >= r.walls.length);
    if (r.walls.isEmpty) {
      p.rooms.remove(r);
      if (identical(_sel, r)) _sel = null;
    }
    await _save();
    setState(() {});
  }

  Future<void> _addRoom() async {
    final r = Room(name: 'Room ${p.rooms.length + 1}');
    if (p.rooms.isNotEmpty) {
      final b = buildDrawing(p, overallDims: false).bounds;
      r.x = b.right + 60;
      r.y = b.top + 30;
    }
    p.rooms.add(r);
    _sel = r;
    await _editRoom(r);
    _fit();
  }

  void _rotate(Room r) {
    setState(() => r.rotation = (r.rotation + 90) % 360);
    _save();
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
    _save();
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
      _save();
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
                    ? const Icon(Icons.warning_amber, color: Colors.orange)
                    : null,
                onTap: () {
                  Navigator.pop(c);
                  _editRoom(r);
                },
              );
            }),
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
    final view = Matrix4.identity()
      ..translate(_t.dx, _t.dy)
      ..scale(_s, _s);
    final sel = _sel != null && p.rooms.contains(_sel) ? RoomGeom.of(_sel!, p) : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(p.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
              tooltip: 'Rooms list',
              icon: const Icon(Icons.list_alt),
              onPressed: _roomsSheet),
          IconButton(
            tooltip: 'Export PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: p.rooms.isEmpty
                ? null
                : () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => PdfPreviewScreen(project: p))),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'dxf') _exportDxf();
              if (v == 'info') {
                await Navigator.push(context,
                    MaterialPageRoute(builder: (_) => ProjectInfoScreen(project: p)));
                await _save();
                setState(() {});
              }
              if (v == 'snap') setState(() => _snap = !_snap);
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'info', child: Text('Project info & settings')),
              PopupMenuItem(
                  value: 'dxf',
                  enabled: p.rooms.isNotEmpty,
                  child: const Text('Export DXF (AutoCAD)')),
              CheckedPopupMenuItem(value: 'snap', checked: _snap, child: const Text('Snap rooms')),
            ],
          ),
        ],
      ),
      floatingActionButton: _sel == null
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
                child: GestureDetector(
                  onScaleStart: _onStart,
                  onScaleUpdate: _onUpdate,
                  onScaleEnd: _onEnd,
                  onTapUp: _onTap,
                  child: ClipRect(
                    child: CustomPaint(
                      painter: PlanPainter(drawing: drawing, view: view, selected: sel),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
              if (p.rooms.isEmpty)
                const Center(
                    child: Text('Tap "Add room" and measure wall by wall.',
                        textAlign: TextAlign.center)),
              Positioned(
                right: 12,
                top: 12,
                child: Column(children: [
                  _miniBtn(Icons.fit_screen, 'Fit', _fit),
                  const SizedBox(height: 8),
                  _NorthBadge(angle: p.northAngle),
                ]),
              ),
              if (_sel != null)
                Positioned(
                  left: 12,
                  top: 12,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Text('Drag the selected room to move it',
                          style: Theme.of(context).textTheme.bodySmall),
                    ),
                  ),
                ),
            ]);
          }),
        ),
        if (_sel != null && sel != null)
          Material(
            elevation: 8,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_sel!.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text(sel.closed ? '${sel.area.toStringAsFixed(2)} m²' : 'Not closed'),
                      ],
                    ),
                  ),
                  IconButton(
                      tooltip: 'Edit',
                      icon: const Icon(Icons.edit),
                      onPressed: () => _editRoom(_sel!)),
                  IconButton(
                      tooltip: 'Rotate 90°',
                      icon: const Icon(Icons.rotate_90_degrees_cw),
                      onPressed: () => _rotate(_sel!)),
                  IconButton(
                      tooltip: 'Duplicate',
                      icon: const Icon(Icons.copy),
                      onPressed: () => _duplicate(_sel!)),
                  IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(_sel!)),
                  IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _sel = null)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _miniBtn(IconData i, String tip, VoidCallback f) => Material(
        color: Colors.white,
        elevation: 2,
        shape: const CircleBorder(),
        child: IconButton(tooltip: tip, icon: Icon(i), onPressed: f),
      );
}

class _NorthBadge extends StatelessWidget {
  final double angle;
  const _NorthBadge({required this.angle});
  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        elevation: 2,
        shape: const CircleBorder(),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Transform.rotate(
            angle: angle * math.pi / 180,
            child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.navigation, size: 20, color: Colors.red),
              Text('N', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
            ]),
          ),
        ),
      );
}
