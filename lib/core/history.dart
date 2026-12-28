import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../storage.dart';

/// Undo / redo for every edit of a project (ARCHITECTURE_PROPOSAL §6, D1).
///
/// Each step stores the project JSON before and after the change ("patch by
/// snapshot"); projects are a few KB, so this is cheap and covers every kind of
/// edit with one mechanism. Restoring updates the existing objects in place
/// (matched by id), so screens that hold a Room or Note keep a live object.
///
/// Usage (screens):
///   room.x += 10;  History.of(project).checkpoint('Move room');
/// `checkpoint` compares the project with the last recorded state, so a
/// screen only has to call it after a change. Repeated checkpoints with the
/// same mergeKey within [mergeWindow] become one step (typing a length).
/// `begin`/`commit` group several changes explicitly.
class History extends ChangeNotifier {
  History._(this.project) {
    _baseline = _snap();
  }

  static final Map<String, History> _all = {};
  static History of(Project p) {
    final h = _all[p.id];
    if (h != null && identical(h.project, p)) return h;
    return _all[p.id] = History._(p);
  }

  static void forget(Project p) => _all.remove(p.id);

  static const maxSteps = 200;
  static const mergeWindow = Duration(milliseconds: 1500);

  final Project project;
  final List<_Step> _undo = [];
  final List<_Step> _redo = [];
  String? _baseline; // last recorded state
  String? _before;
  String? _label;
  String? _mergeKey;
  int _depth = 0;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  String? get undoLabel => _undo.isEmpty ? null : _undo.last.label;
  String? get redoLabel => _redo.isEmpty ? null : _redo.last.label;

  String _snap() => jsonEncode(project.toJson()..remove('updated'));

  /// Starts a step. Nested begin/commit pairs form one step.
  void begin(String label, {String? mergeKey}) {
    if (_depth++ == 0) {
      _before = _snap();
      _label = label;
      _mergeKey = mergeKey;
    }
  }

  /// Ends a step; records it if anything changed, then saves the project.
  void commit() {
    if (_depth == 0) return;
    if (--_depth > 0) return;
    final before = _before!;
    _before = null;
    _push(_label ?? 'Edit', before, _snap(), _mergeKey);
  }

  /// Records whatever changed since the last recorded state.
  void checkpoint(String label, {String? mergeKey}) {
    if (_depth > 0) return; // an open begin/commit will record it
    _push(label, _baseline ?? _snap(), _snap(), mergeKey);
  }

  void _push(String label, String before, String after, String? mergeKey) {
    _baseline = after;
    if (before == after) return;
    final now = DateTime.now();
    final last = _undo.isEmpty ? null : _undo.last;
    if (mergeKey != null &&
        last != null &&
        last.mergeKey == mergeKey &&
        now.difference(last.at) < mergeWindow) {
      last
        ..after = after
        ..at = now; // keep last.before: one step for the whole burst
    } else {
      _undo.add(_Step(label, before, after, mergeKey, now));
      if (_undo.length > maxSteps) _undo.removeAt(0);
    }
    _redo.clear();
    Storage.save(project);
    notifyListeners();
  }

  /// Drops an open step without recording it (the change itself stays).
  void cancel() {
    _depth = 0;
    _before = null;
  }

  void record(String label, VoidCallback change, {String? mergeKey}) {
    begin(label, mergeKey: mergeKey);
    try {
      change();
    } finally {
      commit();
    }
  }

  void undo() {
    if (_undo.isEmpty || _depth > 0) return;
    checkpoint('Edit'); // never lose unrecorded changes
    if (_undo.isEmpty) return;
    final s = _undo.removeLast();
    _restore(s.before);
    _baseline = s.before;
    _redo.add(s);
    Storage.save(project);
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty || _depth > 0) return;
    checkpoint('Edit'); // a new change clears redo
    if (_redo.isEmpty) return;
    final s = _redo.removeLast();
    _restore(s.after);
    _baseline = s.after;
    _undo.add(s..at = DateTime.fromMillisecondsSinceEpoch(0)); // never merge into a redone step
    Storage.save(project);
    notifyListeners();
  }

  void _restore(String json) {
    final src = Project.fromJson(jsonDecode(json) as Map<String, dynamic>);
    restoreInto(project, src);
  }

  /// Copies [src] into [dst], reusing objects with the same id.
  static void restoreInto(Project dst, Project src) {
    dst
      ..name = src.name
      ..address = src.address
      ..client = src.client
      ..engineer = src.engineer
      ..date = src.date
      ..northAngle = src.northAngle
      ..wallThickness = src.wallThickness
      ..paper = src.paper
      ..unit = src.unit
      ..drawingNo = src.drawingNo
      ..revisions = src.revisions
      ..links = src.links
      ..columns = _reuseById(dst.columns, src.columns, (c) => c.id, (o, s) {
        o
          ..shape = s.shape
          ..width = s.width
          ..depth = s.depth
          ..x = s.x
          ..y = s.y
          ..rotation = s.rotation
          ..kind = s.kind
          ..label = s.label;
      })
      ..dimensions = _reuseById(dst.dimensions, src.dimensions, (d) => d.id, (o, s) {
        o
          ..a = s.a
          ..b = s.b
          ..offset = s.offset;
      });

    final rooms = {for (final r in dst.rooms) r.id: r};
    dst.rooms
      ..clear()
      ..addAll(src.rooms.map((s) {
        final r = rooms[s.id];
        if (r == null) return s;
        return r
          ..name = s.name
          ..height = s.height
          ..x = s.x
          ..y = s.y
          ..rotation = s.rotation
          ..adjustClosure = s.adjustClosure
          ..locked = s.locked
          ..type = s.type
          ..customType = s.customType
          ..geometryMode = s.geometryMode
          ..vertices = _reuseById(r.vertices, s.vertices, (v) => v.id, (o, v) {
            o
              ..x = v.x
              ..y = v.y
              ..source = v.source;
          })
          ..walkSource = s.walkSource
          ..survey = s.survey
          ..walls = _reuseWalls(r.walls, s.walls)
          ..openings = _reuseOpenings(r.openings, s.openings);
      }));

    final notes = {for (final n in dst.notes) n.id: n};
    dst.notes
      ..clear()
      ..addAll(src.notes.map((s) {
        final n = notes[s.id];
        if (n == null) return s;
        return n
          ..p = s.p
          ..text = s.text
          ..color = s.color
          ..size = s.size;
      }));
    dst.strokes
      ..clear()
      ..addAll(src.strokes);
  }

  /// Keeps existing objects (matched by id) so screens holding them stay live.
  static List<T> _reuseById<T>(
      List<T> old, List<T> src, String Function(T) id, void Function(T old, T src) copy) {
    final byId = {for (final o in old) id(o): o};
    return src.map((s) {
      final o = byId[id(s)];
      if (o == null) return s;
      copy(o, s);
      return o;
    }).toList();
  }

  static List<Wall> _reuseWalls(List<Wall> old, List<Wall> src) {
    final byId = {for (final w in old) w.id: w};
    return src.map((s) {
      final w = byId[s.id];
      if (w == null) return s;
      return w
        ..length = s.length
        ..turn = s.turn
        ..thickness = s.thickness
        ..sketched = s.sketched
        ..measured = s.measured
        ..corrections = s.corrections;
    }).toList();
  }

  static List<Opening> _reuseOpenings(List<Opening> old, List<Opening> src) {
    final byId = {for (final o in old) o.id: o};
    return src.map((s) {
      final o = byId[s.id];
      if (o == null) return s;
      return o
        ..type = s.type
        ..wall = s.wall
        ..offset = s.offset
        ..width = s.width
        ..height = s.height
        ..sill = s.sill
        ..hingeAtStart = s.hingeAtStart
        ..swingIn = s.swingIn;
    }).toList();
  }
}

class _Step {
  final String label;
  final String before;
  String after;
  final String? mergeKey;
  DateTime at;
  _Step(this.label, this.before, this.after, this.mergeKey, this.at);
}
