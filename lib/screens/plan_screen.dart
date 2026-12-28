import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_settings.dart';
import '../core/commands/project_commands.dart';
import '../core/geometry/apartment_geometry.dart';
import '../core/geometry/polygon_edit.dart' as pe;
import '../core/geometry/polygon_utils.dart' show signedArea2;
import '../core/geometry/sketch_recognizer.dart';
import '../core/geometry/snapping_engine.dart';
import '../core/history.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../drawing.dart';
import '../export/dxf_export.dart';
import '../features/room_builder/guided_walls_screen.dart';
import '../features/ar_survey/ar_survey.dart';
import '../features/ar_survey/survey_review_screen.dart';
import '../features/editor/dimension_editor.dart';
import '../features/editor/editor_core.dart';
import '../features/room_builder/new_room_screen.dart';
import '../models.dart';
import '../storage.dart';
import '../widgets/mode_chip.dart';
import '../widgets/plan_painter.dart';
import 'opening_editor_screen.dart';
import 'pdf_preview_screen.dart';
import 'project_info_screen.dart';
import 'room_editor_screen.dart';

enum Tool { move, room, dimension, pen, text, eraser }

const _palette = AppColors.markup;

class PlanScreen extends StatefulWidget {
  final Project project;
  const PlanScreen({super.key, required this.project});

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

/// Test hook: maps model cm to the plan canvas (key 'planCanvas').
abstract interface class PlanViewHandle {
  Offset toScreen(Offset world);
}

class _PlanScreenState extends State<PlanScreen> implements PlanViewHandle {
  @override
  Offset toScreen(Offset world) => world * _s + _t;

  Project get p => widget.project;
  double _s = 1;
  Offset _t = Offset.zero;
  bool _fitted = false;
  Size _size = Size.zero;
  final EditorSelection _es = EditorSelection();
  Room? get _sel => _es.room;
  set _sel(Room? r) => _es.selectRoom(r);
  bool _snap = true;
  bool _editingDim = false;
  String? _hint; // short message over the plan (drag refused, snap kind)

  // live drags
  int? _dragCorner;
  Opening? _dragOpening;
  StructColumn? _dragColumn;

  // room / dimension tools
  final List<Offset> _draft = [];
  PointSnap? _cursor;
  bool _cursorDrag = false;
  bool _freehand = false;
  bool _snapPts = true;
  bool? _straighten; // null = mode default (on in Simple, off in Pro)
  Offset? _dimA;

  Offset? _downPos; // where the finger first touched (drags start there)
  Offset? _wallTap; // world point of the last tap on a wall (new openings go there)
  double _gridStep = 1; // cm, for drawing snaps

  ProjectCommands get _cmd => ProjectCommands(p);
  double get _tol => 24 / _s;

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
    ArSurvey.capabilities().then((c) {
      if (mounted) setState(() => _arOk = c['arcore'] == true);
    });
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
    _es.prune(p);
    _editingDim = false;
    setState(() {});
  }

  void _redo() {
    _h.redo();
    _es.prune(p);
    _editingDim = false;
    setState(() {});
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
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
  Hit? _hitAt(Offset w) => hitTest(p, ApartmentGeometry.of(p), w, _tol, _s, _es);

  PointSnap _snapAt(Offset screen, {Room? except, int? exceptCorner}) {
    final w = _toWorld(screen);
    if (!_snapPts && _tool != Tool.move) return PointSnap(w, SnapKind.none);
    if (_tool == Tool.move && !_snap) return PointSnap(w, SnapKind.none);
    final t = snapTargets(ApartmentGeometry.of(p), except: except);
    final ends = [...t.endpoints, ..._draft];
    if (except != null && exceptCorner != null) {
      final g = RoomGeom.of(except, p);
      for (var k = 0; k < g.inner.length; k++) {
        if (k != exceptCorner) ends.add(g.inner[k]);
      }
    }
    final prev = _tool == Tool.room && _draft.isNotEmpty
        ? _draft.last
        : _tool == Tool.dimension
            ? _dimA
            : null;
    return snapPoint(w,
        endpoints: ends, midpoints: t.midpoints, previous: prev, tol: 16 / _s,
        grid: _tool == Tool.move ? 1 : _gridStep);
  }

  String _cursorText(PointSnap c) {
    final prev = _tool == Tool.room && _draft.isNotEmpty ? _draft.last : (_tool == Tool.dimension ? _dimA : null);
    final parts = <String>[];
    if (prev != null) parts.add(p.fmtLen((c.p - prev).distance));
    if (c.label.isNotEmpty && c.kind != SnapKind.grid) parts.add(c.label);
    return parts.join(' · ');
  }

  void _onStart(ScaleStartDetails d) {
    _s0 = _s;
    _t0 = _t;
    _f0 = d.localFocalPoint;
    _drag = null;
    _dragNote = null;
    _dragCorner = null;
    _dragOpening = null;
    _dragColumn = null;
    _cursorDrag = false;
    if (d.pointerCount != 1) return;
    if ((_tool == Tool.room && !_freehand) || _tool == Tool.dimension) {
      _cursorDrag = true;
      setState(() => _cursor = _snapAt(d.localFocalPoint));
      return;
    }
    if (_tool != Tool.move) return;
    // A drag is recognised only after the finger has moved a little: hit
    // test where it touched down, and measure the drag from there.
    final down = _downPos ?? d.localFocalPoint;
    _f0 = down;
    final w = _toWorld(down);
    final n = _noteAt(w);
    if (n != null) {
      _dragNote = n;
      _drag0 = n.p;
      return;
    }
    final hit = _hitAt(w);
    final r = _sel;
    if (hit != null && r != null && hit.room == r && !r.locked) {
      if (hit.kind == HitKind.corner) {
        _dragCorner = hit.index;
        _es
          ..corner = hit.index
          ..wall = null
          ..opening = null;
        HapticFeedback.selectionClick();
        return;
      }
      if (hit.kind == HitKind.opening) {
        _dragOpening = hit.opening;
        _es
          ..opening = hit.opening
          ..wall = hit.index
          ..corner = null;
        return;
      }
    }
    if (hit?.kind == HitKind.column && identical(hit!.column, _es.column)) {
      _dragColumn = hit.column;
      _drag0 = Offset(hit.column!.x, hit.column!.y);
      return;
    }
    if (r != null && !r.locked) {
      final g = RoomGeom.of(r, p);
      if (g.contains(w)) {
        _drag = r;
        _drag0 = Offset(r.x, r.y);
        return;
      }
    }
    _f0 = d.localFocalPoint; // plain pan / zoom
  }

  void _onUpdate(ScaleUpdateDetails d) {
    if (_drawPointer != null) return;
    if (d.pointerCount == 1 && _tool == Tool.eraser) return;
    if (_cursorDrag && d.pointerCount == 1) {
      setState(() => _cursor = _snapAt(d.localFocalPoint));
      return;
    }
    if (_cursorDrag && d.pointerCount > 1) {
      _cursorDrag = false;
      _cursor = null;
    }
    setState(() {
      if (_dragCorner != null) {
        final r = _sel!;
        final sp = _snapAt(d.localFocalPoint, except: r, exceptCorner: _dragCorner);
        final res = pe.moveVertex(r, _dragCorner!, RoomGeom.toLocal(r, sp.p));
        _hint = res.ok ? (sp.kind == SnapKind.none || sp.kind == SnapKind.grid ? null : sp.label) : res.reason;
      } else if (_dragOpening != null) {
        _moveOpening(_sel!, _dragOpening!, _toWorld(d.localFocalPoint));
      } else if (_dragColumn != null) {
        final delta = (d.localFocalPoint - _f0) / _s;
        _dragColumn!
          ..x = (_drag0.dx + delta.dx).roundToDouble()
          ..y = (_drag0.dy + delta.dy).roundToDouble();
      } else if (_dragNote != null) {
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

  /// Slides an opening along its own wall (clamped, no overlap). The host
  /// wall changes only through "Other wall".
  void _moveOpening(Room r, Opening o, Offset w) {
    final g = RoomGeom.of(r, p);
    if (!g.closed || o.wall >= g.inner.length) return;
    final a = g.inner[o.wall], u = g.dir(o.wall);
    final along = (w - a).dx * u.dx + (w - a).dy * u.dy;
    final len = g.edgeLen(o.wall);
    final off = (along - o.width / 2).clamp(0.0, math.max(0.0, len - o.width)).roundToDouble();
    final clash = r.openings.any((x) =>
        !identical(x, o) && x.wall == o.wall && off < x.offset + x.width - 0.5 && x.offset < off + o.width - 0.5);
    if (clash) {
      _hint = 'It would overlap another opening';
      return;
    }
    _hint = '${p.fmtLen(off)} from the corner';
    o.offset = off;
  }

  void _onEnd(ScaleEndDetails d) {
    if (_cursorDrag) {
      _cursorDrag = false;
      final c = _cursor;
      if (c != null) _placePoint(c);
      return;
    }
    if (_dragCorner != null) {
      final r = _sel!;
      _dragCorner = null;
      _cmd.finishLive(r, 'Move corner');
      final h = _hint;
      _hint = null;
      setState(() {});
      if (h != null && h.contains(' ')) _toast(h); // a refusal, not a snap label
      return;
    }
    if (_dragOpening != null) {
      final o = _dragOpening!;
      _dragOpening = null;
      _hint = null;
      setState(() {});
      _done('Move ${o.label.toLowerCase()}');
      return;
    }
    if (_dragColumn != null) {
      _dragColumn = null;
      setState(() {});
      _done('Move column');
      return;
    }
    if (_dragNote != null) {
      _dragNote = null;
      _done('Move note');
      return;
    }
    if (_drag != null) {
      final r = _drag!;
      if (_snap) _snapRoom(r);
      _drag = null;
      setState(() {});
      _done('Move room');
      _checkDetached(r);
    }
  }

  /// After a room moves: offer to detach joined walls that no longer meet.
  void _checkDetached(Room r) {
    final ri = p.rooms.indexOf(r);
    final broken = ApartmentGeometry.of(p)
        .issues
        .where((i) => i.kind == IssueKind.brokenLink && i.rooms.contains(ri));
    if (broken.isEmpty || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('"${r.name}" was joined to a neighbour and no longer touches it.'),
        action: SnackBarAction(
            label: 'Detach',
            onPressed: () => setState(() => _cmd.detachLinks(r.id))),
      ));
  }

  void _placePoint(PointSnap c) {
    if (_tool == Tool.dimension) {
      if (_dimA == null) {
        setState(() {
          _dimA = c.p;
          _cursor = null;
        });
        return;
      }
      final err = _cmd.addDimension(DimensionNote(a: _dimA!, b: c.p));
      setState(() {
        _dimA = null;
        _cursor = null;
      });
      if (err != null) _toast(err);
      return;
    }
    // room tool
    if (_draft.length >= 3 && (c.p - _draft.first).distance <= _tol) {
      _finishDraft();
      return;
    }
    if (_draft.isNotEmpty && (c.p - _draft.last).distance < 1) return;
    setState(() {
      _draft.add(c.p);
      _cursor = null;
    });
  }

  void _finishDraft() {
    if (_draft.length < 3) {
      _toast('A room needs at least 3 corners.');
      return;
    }
    final r = pe.roomFromWorldPoints(List.of(_draft),
        name: 'Room ${p.rooms.length + 1}', source: MeasureSource.derived);
    for (final w in r.walls) {
      w.sketched = true; // drawn, not measured
    }
    final err = _cmd.addRoom(r);
    if (err != null) {
      _toast(err);
      return;
    }
    setState(() {
      _draft.clear();
      _cursor = null;
      _tool = Tool.move;
      _es.selectRoom(r);
    });
    _toast('Room drawn. Tap each length to enter the measured size.');
  }

  /// Freehand outline → polygon room (straightened in Simple by default).
  void _recognize(Stroke s) {
    final screen = [for (final q in s.pts) q * _s + _t];
    final straight = _straighten ?? !AppSettings.instance.isPro;
    final res = SketchRecognizer(snapDeg: straight ? 15 : 0)
        .recognize(screen, cmPerUnit: 1 / _s, roundCm: straight ? 5 : 1);
    if (res == null) {
      _toast('Could not read a closed room. Draw the outline in one stroke and end near the start.');
      return;
    }
    // rebuild the outline from the walls so lengths are the rounded ones
    final first = _toWorld(res.corners.first);
    final c0 = res.corners[0], c1 = res.corners[1];
    final probe = Room(walls: res.walls, x: first.dx, y: first.dy)
      ..rotation = math.atan2(c1.dy - c0.dy, c1.dx - c0.dx) * 180 / math.pi;
    final g = RoomGeom.of(probe, p);
    var pts = g.closed ? g.inner : [for (final c in res.corners) _toWorld(c)];
    if (signedArea2(pts) == 0) return;
    pts = List.of(pts);
    _draft
      ..clear()
      ..addAll(pts);
    _finishDraft();
  }

  void _onTap(TapUpDetails d) {
    final w = _toWorld(d.localPosition);
    if (_tool == Tool.text) {
      _editNote(_noteAt(w), w);
      return;
    }
    if ((_tool == Tool.room && !_freehand) || _tool == Tool.dimension) {
      _placePoint(_snapAt(d.localPosition));
      return;
    }
    if (_tool != Tool.move) return;
    final n = _noteAt(w);
    if (n != null) {
      _editNote(n, w);
      return;
    }
    final hit = _hitAt(w);
    if (_es.multi.isNotEmpty) {
      final r = hit?.room;
      setState(() {
        if (r == null) {
          _es.multi.clear();
        } else if (!_es.multi.remove(r)) {
          _es.multi.add(r);
        }
      });
      return;
    }
    setState(() {
      _editingDim = false;
      switch (hit?.kind) {
        case HitKind.corner:
          _es
            ..corner = hit!.index
            ..wall = null
            ..opening = null;
        case HitKind.plus:
          final r = hit!.room!;
          final err = _cmd.addVertex(r.id, hit.index, 0.5);
          if (err != null) {
            _toast(err);
          } else {
            _es
              ..corner = hit.index + 1
              ..wall = null;
            _toast('Corner added. Drag it to shape the wall.');
          }
        case HitKind.wallLabel:
          final r = hit!.room!;
          if (!identical(_sel, r)) _es.selectRoom(r);
          _es
            ..wall = hit.index
            ..corner = null
            ..opening = null;
          _editingDim = !r.locked;
          if (r.locked) _toast('This room is locked.');
        case HitKind.opening:
          final r = hit!.room!;
          if (!identical(_sel, r)) _es.selectRoom(r);
          _es
            ..opening = hit.opening
            ..wall = hit.index
            ..corner = null;
        case HitKind.suggestion:
          WidgetsBinding.instance.addPostFrameCallback((_) => _suggestionSheet(hit!.suggestion!));
        case HitKind.wall:
          final r = hit!.room!;
          if (!identical(_sel, r)) _es.selectRoom(r);
          _wallTap = w;
          _es
            ..wall = hit.index
            ..corner = null
            ..opening = null;
        case HitKind.column:
          _es
            ..clear()
            ..column = hit!.column;
        case HitKind.dimension:
          _es
            ..clear()
            ..dimension = hit!.dimension;
        case HitKind.room:
          if (identical(_sel, hit!.room) && (_es.wall != null || _es.corner != null || _es.opening != null)) {
            _es
              ..wall = null
              ..corner = null
              ..opening = null;
          } else {
            _es.selectRoom(hit.room);
          }
        case null:
          _es.clear();
      }
    });
  }

  void _onLongPress(LongPressStartDetails d) {
    if (_tool != Tool.move) return;
    final hit = _hitAt(_toWorld(d.localPosition));
    final r = hit?.room;
    if (r == null) return;
    HapticFeedback.mediumImpact();
    setState(() {
      final prev = _sel;
      _editingDim = false;
      _es.room = null;
      _es.wall = null;
      _es.corner = null;
      _es.opening = null;
      if (prev != null) _es.multi.add(prev);
      if (!_es.multi.remove(r)) _es.multi.add(r);
    });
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
    if (_pointers.length == 1) _downPos = e.localPosition;
    final w = _toWorld(e.localPosition);
    if (_pointers.length > 1) {
      if (_live != null) setState(() => _live = null);
      if (_drawPointer != null) _done('Erase');
      _drawPointer = null;
      return;
    }
    if (_tool == Tool.room && _freehand) {
      _drawPointer = e.pointer;
      setState(() => _live = Stroke(pts: [w], color: 0xFF7A5C1E, width: 3 / _s));
    } else if (_tool == Tool.pen && _penAllowed(e.kind)) {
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
    if (s != null && _tool == Tool.room) {
      setState(() => _live = null);
      _recognize(s);
      return;
    }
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
        _es.clear();
        _editingDim = false;
        _live = null;
        _drawPointer = null;
        _draft.clear();
        _cursor = null;
        _dimA = null;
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

  Widget _gridChip() => ActionChip(
        tooltip: 'Grid step for placed points',
        label: Text(_gridStep < 10 ? '1 cm' : _gridStep < 100 ? '${_gridStep.toStringAsFixed(0)} cm' : '1 m'),
        onPressed: () => setState(() {
          const steps = [1.0, 10.0, 50.0, 100.0];
          _gridStep = steps[(steps.indexOf(_gridStep) + 1) % steps.length];
        }),
      );

  Widget _roomToolOptions() {
    final straight = _straighten ?? !AppSettings.instance.isPro;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.polyline, size: 20), tooltip: 'Tap the corners'),
                ButtonSegment(value: true, icon: Icon(Icons.gesture, size: 20), tooltip: 'Draw the outline'),
              ],
              selected: {_freehand},
              onSelectionChanged: (v) => setState(() {
                _freehand = v.first;
                _draft.clear();
                _cursor = null;
              }),
            ),
            const SizedBox(width: 6),
            if (_freehand)
              FilterChip(
                label: const Text('Straighten'),
                selected: straight,
                onSelected: (v) => setState(() => _straighten = v),
              )
            else ...[
              FilterChip(
                label: const Text('Snap'),
                selected: _snapPts,
                onSelected: (v) => setState(() => _snapPts = v),
              ),
              _gridChip(),
              IconButton(
                tooltip: 'Remove last point',
                onPressed: _draft.isEmpty ? null : () => setState(() => _draft.removeLast()),
                icon: const Icon(Icons.backspace_outlined),
              ),
              TextButton(
                onPressed: _draft.length >= 3 ? _finishDraft : null,
                child: Text(_draft.length >= 3 ? 'Close room' : '${_draft.length} / 3 points'),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _toolOptions() {
    if (_tool == Tool.move) return const SizedBox.shrink();
    if (_tool == Tool.room) return _roomToolOptions();
    if (_tool == Tool.dimension) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: Text(_dimA == null ? 'Tap the first point' : 'Tap the second point',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
            FilterChip(
              label: const Text('Snap'),
              selected: _snapPts,
              onSelected: (v) => setState(() => _snapPts = v),
            ),
            _gridChip(),
          ]),
        ),
      );
    }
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
          for (final sw in apt.suggestions)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.join_inner, color: AppColors.goldLight),
              title: Text(pro
                  ? 'Possible shared wall: ${p.rooms[sw.roomA].name} W${sw.edgeA + 1} / '
                      '${p.rooms[sw.roomB].name} W${sw.edgeB + 1} (gap ${sw.thickness.toStringAsFixed(1)} cm)'
                  : '"${p.rooms[sw.roomA].name}" and "${p.rooms[sw.roomB].name}" may share a wall'),
              onTap: () {
                Navigator.pop(c);
                _suggestionSheet(sw);
              },
            ),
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

  Future<void> _rotate(Room r) async {
    if (!AppSettings.instance.isPro) {
      setState(() => _cmd.rotateRoom(r.id, r.rotation + 90));
      return;
    }
    final c = TextEditingController(text: r.rotation.toStringAsFixed(r.rotation == r.rotation.roundToDouble() ? 0 : 1));
    final v = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Rotate "${r.name}"'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: c,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: const InputDecoration(labelText: 'Angle (clockwise)', suffixText: '°'),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, children: [
            for (final a in const [-90.0, -15.0, 15.0, 90.0])
              ActionChip(
                label: Text('${a > 0 ? '+' : ''}${a.toStringAsFixed(0)}°'),
                onPressed: () => Navigator.pop(d, r.rotation + a),
              ),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(d, double.tryParse(c.text.replaceAll(',', '.'))),
              child: const Text('Apply')),
        ],
      ),
    );
    if (v == null || !v.isFinite) return;
    setState(() => _cmd.rotateRoom(r.id, v));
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
        _cmd.deleteRoom(r.id);
        _es.clear();
        _editingDim = false;
      });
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
                leading: Icon(_typeIcons[r.type] ?? Icons.crop_square, color: AppColors.goldLight),
                subtitle: Text(g.closed
                    ? '${_typeLabels[r.type]} · ${g.area.toStringAsFixed(2)} m² · ${r.walls.length} walls · ${r.openings.length} openings'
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

  // ------------------------------------------------------------ editor panels
  int _checkCount(ApartmentGeometry apt) => apt.issues.length + apt.suggestions.length;

  String _selectionHint() {
    if (_es.multi.isNotEmpty) return 'Tap rooms to add or remove them';
    if (_es.column != null) return 'Drag the column to move it';
    if (_es.dimension != null) return 'Manual dimension';
    final r = _sel;
    if (r == null) return '';
    if (r.locked) return 'This room is locked';
    if (_es.corner != null) return 'Drag the corner to move it';
    if (_es.opening != null) return 'Drag it along the wall';
    if (_es.wall != null) return 'Tap the length to change it · + adds a corner';
    return 'Drag to move · tap a wall or a length';
  }

  EditorOverlay _overlay(ApartmentGeometry apt) {
    final r = _sel;
    final g = r == null ? null : RoomGeom.of(r, p);
    final closed = g != null && g.closed;
    final wi = _es.wall;
    final hasWall = closed && wi != null && wi < g.inner.length;
    final o = _es.opening;
    final d = _es.dimension;
    (Offset, Offset)? dim;
    if (d != null) {
      final ab = d.b - d.a;
      final l = ab.distance == 0 ? 1.0 : ab.distance;
      final n = Offset(-ab.dy, ab.dx) / l;
      dim = (d.a + n * d.offset, d.b + n * d.offset);
    }
    final cursor = _cursor;
    return EditorOverlay(
      corners: closed && !r!.locked && _tool == Tool.move ? g.inner : const [],
      activeCorner: _es.corner,
      wall: hasWall ? (g.inner[wi], g.inner[(wi + 1) % g.inner.length]) : null,
      plus: hasWall && !r!.locked && o == null ? plusHandleAt(g, wi, _s) : null,
      opening: closed && o != null && o.wall < g.inner.length ? openingQuad(g, o) : null,
      column: _es.column?.outline(),
      dimension: dim,
      multi: [
        for (final m in _es.multi)
          if (RoomGeom.of(m, p).closed) RoomGeom.of(m, p).outer
      ],
      suggestions: [for (final sw in apt.suggestions) suggestionSegment(apt, sw)],
      draft: _tool == Tool.room ? _draft : (_dimA != null ? [_dimA!] : const []),
      cursor: cursor?.p,
      guides: cursor?.guides ?? const [],
      closeHint: _tool == Tool.room &&
          _draft.length >= 3 &&
          cursor != null &&
          (cursor.p - _draft.first).distance <= _tol,
      cursorLabel: cursor == null ? null : _cursorText(cursor),
    );
  }

  Widget _panel(String title, String? value, List<Widget> actions) => Container(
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
                  child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title),
                ),
                if (value != null) const SizedBox(width: 10),
                if (value != null)
                  Flexible(
                    child: Text(value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: AppText.numeric.copyWith(color: AppColors.goldLight)),
                  ),
                IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                          _es.clear();
                          _editingDim = false;
                        })),
              ]),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: actions),
              ),
            ]),
          ),
        ),
      );

  Widget _bottomBar(RoomGeom? g) {
    final pro = AppSettings.instance.isPro;
    final r = _sel;
    if (_editingDim && r != null && g != null && g.closed && _es.wall != null && _es.wall! < r.walls.length) {
      return DimensionEditor(
        key: ValueKey('${r.id}:${_es.wall}'),
        project: p,
        room: r,
        wall: _es.wall!,
        onClose: () => setState(() => _editingDim = false),
        onError: (_) {},
      );
    }
    if (_es.multi.isNotEmpty) {
      final ids = [for (final m in _es.multi) m.id];
      void align(String side) {
        final err = _cmd.alignRooms(ids, side);
        if (err != null) _toast(err);
        setState(() {});
      }

      return _panel('${_es.multi.length} rooms selected', null, [
        _action(Icons.align_horizontal_left, 'Left', () => align('left')),
        _action(Icons.align_horizontal_center, 'Centre', () => align('centerX')),
        _action(Icons.align_horizontal_right, 'Right', () => align('right')),
        _action(Icons.align_vertical_top, 'Top', () => align('top')),
        _action(Icons.align_vertical_center, 'Middle', () => align('centerY')),
        _action(Icons.align_vertical_bottom, 'Bottom', () => align('bottom')),
      ]);
    }
    final col = _es.column;
    if (col != null) {
      final size = col.shape == ColumnShape.circle
          ? 'Ø ${p.fmtLen(col.width)}'
          : col.shape == ColumnShape.square
              ? '${p.fmtLen(col.width)} × ${p.fmtLen(col.width)}'
              : '${p.fmtLen(col.width)} × ${p.fmtLen(col.depth)}';
      return _panel('Column', size, [
        _action(Icons.straighten, 'Size', () => _columnSize(col)),
        _action(Icons.category_outlined, 'Shape', () {
          setState(() => _cmd.updateColumn(col.id, (c) {
                c.shape = ColumnShape.values[(c.shape.index + 1) % ColumnShape.values.length];
              }, label: 'Column shape'));
        }),
        _action(Icons.rotate_right, pro ? 'Rotate 15°' : 'Rotate', () {
          setState(() => _cmd.updateColumn(col.id, (c) => c.rotation = (c.rotation + (pro ? 15 : 90)) % 360,
              label: 'Rotate column'));
        }),
        _action(Icons.copy, 'Duplicate', () {
          final c = StructColumn(
              shape: col.shape, width: col.width, depth: col.depth, x: col.x + 60, y: col.y, rotation: col.rotation);
          if (_cmd.addColumn(c) == null) setState(() => _es.column = c);
        }),
        _action(Icons.delete_outline, 'Delete', () {
          setState(() {
            _cmd.deleteColumn(col.id);
            _es.clear();
          });
        }, color: AppColors.error),
      ]);
    }
    final dim = _es.dimension;
    if (dim != null) {
      return _panel('Dimension', p.fmtLen((dim.b - dim.a).distance), [
        _action(Icons.swap_vert, 'Other side', () {
          setState(() => _cmd.updateDimension(dim.id, (d) => d.offset = d.offset == 0 ? 40 : -d.offset));
        }),
        _action(Icons.open_in_full, 'Further', () {
          setState(() => _cmd.updateDimension(dim.id, (d) => d.offset += d.offset >= 0 ? 20 : -20));
        }),
        _action(Icons.delete_outline, 'Delete', () {
          setState(() {
            _cmd.deleteDimension(dim.id);
            _es.clear();
          });
        }, color: AppColors.error),
      ]);
    }
    if (r == null || g == null) return const SizedBox.shrink();

    final o = _es.opening;
    if (o != null && g.closed) {
      final head = o.type == OpeningType.window ? ' · head ${p.fmtLen(o.sill + o.height)}' : '';
      return _panel('${o.label} · W${o.wall + 1}', '${p.fmtLen(o.width)} × ${p.fmtLen(o.height)}$head', [
        _action(Icons.edit_outlined, 'Edit', () => _editOpening(r, o)),
        _action(Icons.swap_horiz, 'Other wall', () => _otherWall(r, o)),
        if (o.type == OpeningType.door) ...[
          _action(Icons.flip, 'Hinge', () {
            setState(() => _cmd.updateOpening(r.id, o.id, (x) => x.hingeAtStart = !x.hingeAtStart, label: 'Flip door'));
          }),
          _action(Icons.swap_vert, 'Swing', () {
            setState(() => _cmd.updateOpening(r.id, o.id, (x) => x.swingIn = !x.swingIn, label: 'Door swing'));
          }),
        ],
        _action(Icons.delete_outline, 'Delete', () {
          setState(() {
            _cmd.deleteOpening(r.id, o.id);
            _es.opening = null;
          });
        }, color: AppColors.error),
      ]);
    }
    final k = _es.corner;
    if (k != null && g.closed) {
      return _panel('Corner ${k + 1}', null, [
        _action(Icons.delete_outline, 'Delete corner', () {
          final err = _cmd.deleteVertex(r.id, k);
          if (err != null) _toast(err);
          setState(() => _es.corner = null);
        }, color: AppColors.error),
        _action(Icons.check, 'Done', () => setState(() => _es.corner = null)),
      ]);
    }
    final wi = _es.wall;
    if (wi != null && g.closed && wi < r.walls.length) {
      final w = r.walls[wi];
      return _panel('${r.name} · W${wi + 1} · ${w.sketched ? '~' : ''}${p.fmtLen(g.edgeLen(wi))}',
          ProjectCommands.sourceLabel(w), [
        if (!r.locked) ...[
          _action(Icons.straighten, 'Length', () => setState(() => _editingDim = true)),
          _action(Icons.add_circle_outline, 'Add corner', () {
            final err = _cmd.addVertex(r.id, wi, 0.5);
            if (err != null) {
              _toast(err);
            } else {
              setState(() {
                _es
                  ..corner = wi + 1
                  ..wall = null;
              });
            }
          }),
          _action(Icons.door_front_door_outlined, 'Door', () => _addOpeningOnWall(r, wi, OpeningType.door)),
          _action(Icons.window_outlined, 'Window', () => _addOpeningOnWall(r, wi, OpeningType.window)),
          if (pro) _action(Icons.line_weight, 'Thickness', () => _wallThickness(r, wi)),
        ],
        _action(Icons.edit_outlined, 'Room', () => _editRoom(r)),
      ]);
    }
    final links = p.links.where((l) => l.status == LinkStatus.confirmed && (l.roomA == r.id || l.roomB == r.id));
    return _panel(r.name, g.closed ? '${g.area.toStringAsFixed(2)} m²' : 'Not closed', [
      if (!pro) ...[
        _action(Icons.door_front_door_outlined, 'Door', () => _addOpening(r, OpeningType.door)),
        _action(Icons.window_outlined, 'Window', () => _addOpening(r, OpeningType.window)),
      ],
      _action(Icons.edit_outlined, 'Edit', () => _editRoom(r)),
      _action(Icons.label_outline, 'Type', () => _typeSheet(r)),
      _action(Icons.rotate_90_degrees_cw, 'Rotate', () => _rotate(r)),
      _action(r.locked ? Icons.lock : Icons.lock_open, r.locked ? 'Unlock' : 'Lock', () => _toggleLock(r)),
      _action(Icons.copy, 'Duplicate', () => _duplicate(r)),
      if (links.isNotEmpty)
        _action(Icons.link_off, 'Detach', () => setState(() => _cmd.detachLinks(r.id))),
      _action(Icons.delete_outline, 'Delete', () => _delete(r), color: AppColors.error),
    ]);
  }

  Future<void> _editOpening(Room r, Opening o) async {
    final res = await Navigator.push<String>(
        context,
        MaterialPageRoute(
            builder: (_) => OpeningEditorScreen(project: p, room: r, opening: o, isNew: false)));
    if (res == 'delete') {
      r.openings.remove(o);
      _es.opening = null;
    }
    _done(res == 'delete' ? 'Delete opening' : 'Edit opening');
    if (mounted) setState(() {});
  }

  void _addOpeningOnWall(Room r, int wall, OpeningType type) {
    final g = RoomGeom.of(r, p);
    final len = g.edgeLen(wall);
    final o = Opening(type: type, wall: wall);
    if (type == OpeningType.window) {
      o
        ..width = 120
        ..height = 120
        ..sill = 100;
    }
    if (o.width > len - 10) o.width = math.max(30, len - 20).toDouble();
    o.offset = ((len - o.width) / 2).roundToDouble();
    final tap = _wallTap;
    if (tap != null) {
      final a = g.inner[wall], u = g.dir(wall);
      final along = (tap - a).dx * u.dx + (tap - a).dy * u.dy;
      if (along > 0 && along < len) {
        o.offset = (along - o.width / 2).clamp(0.0, len - o.width).roundToDouble();
      }
    }
    // move clear of openings already on this wall
    for (final x in r.openings.where((x) => x.wall == wall)) {
      if (o.offset < x.offset + x.width && x.offset < o.offset + o.width) {
        final after = x.offset + x.width + 10;
        o.offset = after + o.width <= len ? after : math.max(0, x.offset - 10 - o.width).toDouble();
      }
    }
    final err = _cmd.addOpening(r.id, o);
    if (err != null) {
      _toast(err);
      return;
    }
    setState(() => _es.opening = o);
    _toast('${o.label} added. Drag it to its place, or tap Edit for exact sizes.');
  }

  Future<void> _otherWall(Room r, Opening o) async {
    final g = RoomGeom.of(r, p);
    final to = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(title: Text('Move the ${o.label.toLowerCase()} to', style: AppText.h2)),
          for (var i = 0; i < g.inner.length; i++)
            ListTile(
              enabled: i != o.wall && g.edgeLen(i) >= o.width,
              leading: Text('W${i + 1}', style: AppText.bodyStrong),
              title: Text(p.fmtLen(g.edgeLen(i))),
              subtitle: g.edgeLen(i) < o.width ? const Text('Too short') : null,
              onTap: () => Navigator.pop(c, i),
            ),
        ]),
      ),
    );
    if (to == null) return;
    final len = g.edgeLen(to);
    final err = _cmd.updateOpening(r.id, o.id, (x) {
      x
        ..wall = to
        ..offset = ((len - x.width) / 2).roundToDouble();
    }, label: 'Move ${o.label.toLowerCase()} to W${to + 1}');
    if (err != null) _toast(err);
    setState(() => _es.wall = o.wall);
  }

  Future<void> _wallThickness(Room r, int wi) async {
    final c = TextEditingController(
        text: r.walls[wi].thickness?.toStringAsFixed(0) ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Thickness of W${wi + 1}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Wrap(spacing: 6, children: [
            for (final t in const [10, 12, 15, 20, 25])
              ActionChip(label: Text('$t'), onPressed: () => Navigator.pop(d, '$t')),
          ]),
          TextField(
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
                suffixText: 'cm', helperText: 'Empty = project default (${p.fmtLen(p.wallThickness)})'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Apply')),
        ],
      ),
    );
    if (v == null) return;
    final t = v.trim().isEmpty ? null : double.tryParse(v.replaceAll(',', '.'));
    if (v.trim().isNotEmpty && t == null) return;
    final err = _cmd.setWallThickness(r.id, wi, t);
    if (err != null) _toast(err);
    setState(() {});
  }

  static const _typeLabels = {
    RoomType.living: 'Living',
    RoomType.bedroom: 'Bedroom',
    RoomType.kitchen: 'Kitchen',
    RoomType.bathroom: 'Bathroom',
    RoomType.corridor: 'Corridor',
    RoomType.balcony: 'Balcony',
    RoomType.storage: 'Storage',
    RoomType.other: 'Other',
  };

  static const _typeIcons = {
    RoomType.living: Icons.weekend_outlined,
    RoomType.bedroom: Icons.bed_outlined,
    RoomType.kitchen: Icons.kitchen_outlined,
    RoomType.bathroom: Icons.bathtub_outlined,
    RoomType.corridor: Icons.door_sliding_outlined,
    RoomType.balcony: Icons.balcony_outlined,
    RoomType.storage: Icons.inventory_2_outlined,
    RoomType.other: Icons.more_horiz,
  };

  Future<void> _typeSheet(Room r) async {
    final t = await showModalBottomSheet<RoomType>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Room type', style: AppText.h2),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in _typeLabels.entries)
                ChoiceChip(
                  avatar: Icon(_typeIcons[e.key], size: 18),
                  label: Text(e.value),
                  selected: r.type == e.key,
                  onSelected: (_) => Navigator.pop(c, e.key),
                ),
            ]),
          ]),
        ),
      ),
    );
    if (t == null) return;
    String? custom;
    if (t == RoomType.other) {
      final c = TextEditingController(text: r.customType ?? '');
      custom = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Type name'),
          content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.words),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Skip')),
            FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('OK')),
          ],
        ),
      );
    }
    setState(() => _cmd.setRoomType(r.id, t, custom: custom == null || custom.isEmpty ? null : custom));
  }

  Future<void> _columnSize(StructColumn col) async {
    final w = TextEditingController(text: col.width.toStringAsFixed(0));
    final dd = TextEditingController(text: col.depth.toStringAsFixed(0));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Column size'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: w,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: col.shape == ColumnShape.circle ? 'Diameter' : 'Width', suffixText: 'cm')),
          if (col.shape == ColumnShape.rectangle)
            TextField(
                controller: dd,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Depth', suffixText: 'cm')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Apply')),
        ],
      ),
    );
    if (ok != true) return;
    final wv = double.tryParse(w.text.replaceAll(',', '.'));
    final dv = double.tryParse(dd.text.replaceAll(',', '.'));
    final err = _cmd.updateColumn(col.id, (c) {
      if (wv != null) c.width = wv;
      if (dv != null) c.depth = dv;
    }, label: 'Column size');
    if (err != null) _toast(err);
    setState(() {});
  }

  void _addColumn() {
    final c0 = _toWorld(Offset(_size.width / 2, _size.height / 2));
    final c = StructColumn(x: c0.dx.roundToDouble(), y: c0.dy.roundToDouble(), width: 30, depth: 30);
    final err = _cmd.addColumn(c);
    if (err != null) {
      _toast(err);
      return;
    }
    setState(() => _es
      ..clear()
      ..column = c);
    _toast('Column added. Drag it to its place.');
  }

  bool? _arOk;

  Future<void> _surveyRoom() async {
    final json = await ArSurvey.run();
    if (json == null || !mounted) return;
    final Survey sv;
    try {
      sv = parseSurvey(json);
    } on SurveyError catch (e) {
      _toast(e.message);
      return;
    }
    var at = Offset.zero;
    if (p.rooms.isNotEmpty) {
      final b = buildDrawing(p, overallDims: false).bounds;
      at = Offset(b.right + 60, b.top + 30);
    }
    final r = roomFromSurvey(sv, name: 'Room ${p.rooms.length + 1}', at: at);
    final err = _cmd.addRoom(r);
    if (err != null) {
      _toast(err);
      return;
    }
    final used = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => SurveyReviewScreen(project: p, room: r, survey: sv)));
    if (!mounted) return;
    setState(() {
      if (p.rooms.contains(r)) _es.selectRoom(r);
    });
    _fit();
    if (used == true) _toast('Room added from the AR survey. Its walls keep their AR values.');
  }

  void _addMenu() {
    if (_arOk == null) {
      ArSurvey.capabilities().then((c) {
        if (mounted) setState(() => _arOk = c['arcore'] == true);
      });
    }
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.straighten),
            title: const Text('Measure a room'),
            subtitle: const Text('Shape, wall by wall, or a sketch'),
            onTap: () {
              Navigator.pop(c);
              _addRoom();
            },
          ),
          if (_arOk == true)
            ListTile(
              leading: const Icon(Icons.view_in_ar),
              title: const Text('Survey a room with the AR camera'),
              subtitle: const Text('Lock the floor, then aim at each corner'),
              onTap: () {
                Navigator.pop(c);
                _surveyRoom();
              },
            ),
          ListTile(
            leading: const Icon(Icons.pentagon_outlined),
            title: const Text('Draw a room on the plan'),
            subtitle: const Text('Tap the corners, or draw the outline'),
            onTap: () {
              Navigator.pop(c);
              _setTool(Tool.room);
            },
          ),
          ListTile(
            leading: const Icon(Icons.crop_square),
            title: const Text('Column'),
            onTap: () {
              Navigator.pop(c);
              _addColumn();
            },
          ),
        ]),
      ),
    );
  }

  void _suggestionSheet(SharedWall sw) {
    final a = p.rooms[sw.roomA], b = p.rooms[sw.roomB];
    final t = ApartmentGeometry.of(p).rooms[sw.roomA].thick[sw.edgeA];
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('One wall or two?', style: AppText.h2),
            const SizedBox(height: 8),
            Text('"${a.name}" W${sw.edgeA + 1} and "${b.name}" W${sw.edgeB + 1} face each other. '
                'The gap is ${sw.thickness.toStringAsFixed(1)} cm; the wall is set to ${t.toStringAsFixed(1)} cm.'),
            const SizedBox(height: 4),
            Text('Joining uses the measured gap as the wall thickness. Nothing moves.',
                style: AppText.caption),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    Navigator.pop(c);
                    setState(() => _cmd.rejectWalls(sw));
                  },
                  child: const Text('Keep separate'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(c);
                    setState(() => _cmd.joinWalls(sw));
                  },
                  child: const Text('Join as one wall'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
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
      floatingActionButton: _es.isEmpty && _tool == Tool.move && !_editingDim
          ? FloatingActionButton.extended(
              onPressed: _addMenu,
              icon: const Icon(Icons.add),
              label: const Text('Add'))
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
                    onLongPressStart: _onLongPress,
                    child: ClipRect(
                      child: ColoredBox(
                        key: const Key('planCanvas'),
                        color: AppColors.canvas,
                        child: CustomPaint(
                        painter: PlanPainter(
                            drawing: drawing,
                            view: view,
                            selected: sel,
                            liveStroke: _live,
                            markers: [for (final i in apt.issues) i.at],
                            grid: AppSettings.instance.showGrid,
                            overlay: _overlay(apt)),
                        child: const SizedBox.expand(),
                      ),
                      ),
                    ),
                  ),
                ),
              ),
              if (p.rooms.isEmpty)
                Center(
                    child: Text('Tap "Add" to measure your first room,\nor pick the room tool and draw it.',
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
                  _toolBtn(Tool.move, Icons.pan_tool_alt_outlined, 'Select / move'),
                  _toolBtn(Tool.room, Icons.pentagon_outlined, 'Draw a room'),
                  _toolBtn(Tool.dimension, Icons.straighten, 'Add a dimension'),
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
                      : _hint != null || !_es.isEmpty
                          ? Card(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                child: Text(_hint ?? _selectionHint(),
                                    style: Theme.of(context).textTheme.bodySmall),
                              ),
                            )
                          : apt.issues.isEmpty && apt.suggestions.isEmpty
                              ? const SizedBox.shrink()
                              : ActionChip(
                                  avatar: const Icon(Icons.warning_amber,
                                      size: 18, color: AppColors.warning),
                                  label: Text(_checkCount(apt) == 1
                                      ? '1 thing to check'
                                      : '${_checkCount(apt)} things to check'),
                                  onPressed: () => _issuesSheet(apt),
                                ),
                ),
              ),
            ]);
          }),
        ),
        _bottomBar(sel),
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
          width: 76,
          height: 56,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: color ?? AppColors.textSecondary),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label,
                  maxLines: 1,
                  style: AppText.caption.copyWith(color: color ?? AppColors.textSecondary)),
            ),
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
