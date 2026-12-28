import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'core/geometry/polygon_utils.dart';

/// All lengths are stored in centimetres. Model space is y-down (like the screen).

String newId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
    math.Random().nextInt(1 << 20).toRadixString(36);

/// Current JSON schema. 1 = MeasurePlan 1.0 (no field), 2 = wall ids,
/// opening.wallId, schemaVersion, unknown keys preserved.
const kSchemaVersion = 2;

/// Keys a class reads itself; anything else in the JSON is kept in `extra`
/// and written back unchanged (forward compatibility).
Map<String, dynamic> _extra(Map<String, dynamic> j, Set<String> known) =>
    {for (final e in j.entries) if (!known.contains(e.key)) e.key: e.value};

class Wall {
  String id; // stable reference (schema 2)
  double length; // cm, as measured
  double turn; // degrees to turn after this wall: +90 = right, -90 = left
  double? thickness; // cm, null = project default
  bool sketched; // length estimated from a drawing, not measured yet

  Wall({String? id, this.length = 0, this.turn = 90, this.thickness, this.sketched = false})
      : id = id ?? newId();

  Map<String, dynamic> toJson() => {
        'id': id,
        'length': length,
        'turn': turn,
        'thickness': thickness,
        if (sketched) 'sketched': true,
      };

  factory Wall.fromJson(Map<String, dynamic> j) => Wall(
        id: j['id'] as String?,
        length: (j['length'] as num?)?.toDouble() ?? 0,
        turn: (j['turn'] as num?)?.toDouble() ?? 90,
        thickness: (j['thickness'] as num?)?.toDouble(),
        sketched: j['sketched'] as bool? ?? false,
      );

  Wall copy() => Wall(length: length, turn: turn, thickness: thickness);
}

enum OpeningType { door, window, opening }

class Opening {
  String id;
  OpeningType type;
  int wall; // index of the wall it sits in
  double offset; // cm from the start of the wall (walking direction)
  double width;
  double height;
  double sill; // windows only
  bool hingeAtStart;
  bool swingIn;

  Opening({
    String? id,
    this.type = OpeningType.door,
    this.wall = 0,
    this.offset = 10,
    this.width = 90,
    this.height = 210,
    this.sill = 0,
    this.hingeAtStart = true,
    this.swingIn = true,
  }) : id = id ?? newId();

  String get label => switch (type) {
        OpeningType.door => 'Door',
        OpeningType.window => 'Window',
        OpeningType.opening => 'Opening',
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'wall': wall,
        'offset': offset,
        'width': width,
        'height': height,
        'sill': sill,
        'hingeAtStart': hingeAtStart,
        'swingIn': swingIn,
      };

  factory Opening.fromJson(Map<String, dynamic> j) => Opening(
        id: j['id'] as String?,
        type: OpeningType.values.firstWhere((t) => t.name == j['type'],
            orElse: () => OpeningType.door),
        wall: (j['wall'] as num?)?.toInt() ?? 0,
        offset: (j['offset'] as num?)?.toDouble() ?? 0,
        width: (j['width'] as num?)?.toDouble() ?? 90,
        height: (j['height'] as num?)?.toDouble() ?? 210,
        sill: (j['sill'] as num?)?.toDouble() ?? 0,
        hingeAtStart: j['hingeAtStart'] as bool? ?? true,
        swingIn: j['swingIn'] as bool? ?? true,
      );

  Opening copy() => Opening.fromJson(toJson())..id = newId();
}

class Room {
  String id;
  String name;
  double height; // ceiling height, cm
  List<Wall> walls;
  List<Opening> openings;
  double x, y; // placement on the plan, cm
  double rotation; // degrees
  bool adjustClosure; // distribute the closing error over all walls
  bool locked; // cannot be moved on the plan
  Map<String, dynamic> extra; // unknown JSON keys, kept as they are

  Room({
    String? id,
    this.name = 'Room',
    this.height = 280,
    List<Wall>? walls,
    List<Opening>? openings,
    this.x = 0,
    this.y = 0,
    this.rotation = 0,
    this.adjustClosure = true,
    this.locked = false,
    Map<String, dynamic>? extra,
  })  : id = id ?? newId(),
        walls = walls ?? [],
        openings = openings ?? [],
        extra = extra ?? {};

  static const _keys = {
    'id', 'name', 'height', 'walls', 'openings', 'x', 'y', 'rotation', 'adjustClosure', 'locked',
  };

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'name': name,
        'height': height,
        'walls': walls.map((w) => w.toJson()).toList(),
        'openings': [
          for (final o in openings)
            {
              ...o.toJson(),
              if (o.wall >= 0 && o.wall < walls.length) 'wallId': walls[o.wall].id,
            }
        ],
        'x': x,
        'y': y,
        'rotation': rotation,
        'adjustClosure': adjustClosure,
        if (locked) 'locked': true,
      };

  factory Room.fromJson(Map<String, dynamic> j) {
    final walls = ((j['walls'] as List?) ?? [])
        .map((e) => Wall.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final rawOpenings = ((j['openings'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e));
    final openings = <Opening>[];
    for (final m in rawOpenings) {
      final o = Opening.fromJson(m);
      // Schema 2: the wall id wins over the index if both exist.
      final wid = m['wallId'] as String?;
      if (wid != null) {
        final i = walls.indexWhere((w) => w.id == wid);
        if (i >= 0) o.wall = i;
      }
      openings.add(o);
    }
    return Room(
      id: j['id'] as String?,
      name: j['name'] as String? ?? 'Room',
      height: (j['height'] as num?)?.toDouble() ?? 280,
      walls: walls,
      openings: openings,
      x: (j['x'] as num?)?.toDouble() ?? 0,
      y: (j['y'] as num?)?.toDouble() ?? 0,
      rotation: (j['rotation'] as num?)?.toDouble() ?? 0,
      adjustClosure: j['adjustClosure'] as bool? ?? true,
      locked: j['locked'] as bool? ?? false,
      extra: _extra(j, _keys),
    );
  }

  /// Removes the wall at [i] and keeps every opening on its own wall:
  /// openings on the removed wall are dropped, later ones shift down by one.
  void removeWallAt(int i) {
    walls.removeAt(i);
    openings.removeWhere((o) => o.wall == i);
    for (final o in openings) {
      if (o.wall > i) o.wall--;
    }
  }

  /// Removes walls with no length (left over from editing), re-indexing openings.
  void removeEmptyWalls() {
    for (var i = walls.length - 1; i >= 0; i--) {
      if (walls[i].length <= 0) removeWallAt(i);
    }
    openings.removeWhere((o) => o.wall < 0 || o.wall >= walls.length);
  }

  /// Adds the wall that closes the room exactly: the last wall's corner is
  /// turned towards the start point. Returns the new wall, or null when the
  /// room already closes or has fewer than 2 walls.
  Wall? autoClose() {
    if (walls.length < 2) return null;
    final pts = RoomGeom.localPath(this);
    final v = pts.first - pts.last;
    if (v.distance < 0.5) return null;
    double heading = 0;
    for (var i = 0; i < walls.length - 1; i++) {
      heading += walls[i].turn;
    }
    double norm(double a) {
      a = a % 360;
      if (a > 180) a -= 360;
      if (a <= -180) a += 360;
      return a;
    }

    final need = math.atan2(v.dy, v.dx) * 180 / math.pi;
    walls.last.turn = norm(need - heading);
    final w = Wall(length: (v.distance * 10).roundToDouble() / 10, turn: norm(0 - need));
    walls.add(w);
    return w;
  }

  Room copy() => Room.fromJson(toJson())
    ..id = newId()
    ..openings = openings.map((o) => o.copy()).toList();
}

/// Freehand stroke drawn on the plan (model cm).
class Stroke {
  String id;
  List<Offset> pts;
  int color;
  double width; // cm in model space

  Stroke({String? id, List<Offset>? pts, this.color = 0xFFE53935, this.width = 4})
      : id = id ?? newId(),
        pts = pts ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'pts': [for (final p in pts) ...[_r(p.dx), _r(p.dy)]],
        'color': color,
        'width': width,
      };

  factory Stroke.fromJson(Map<String, dynamic> j) {
    final raw = ((j['pts'] as List?) ?? []).map((e) => (e as num).toDouble()).toList();
    return Stroke(
      id: j['id'] as String?,
      pts: [for (var i = 0; i + 1 < raw.length; i += 2) Offset(raw[i], raw[i + 1])],
      color: (j['color'] as num?)?.toInt() ?? 0xFFE53935,
      width: (j['width'] as num?)?.toDouble() ?? 4,
    );
  }
}

double _r(double v) => (v * 10).roundToDouble() / 10;

/// Text note placed on the plan. [p] is the top-left of the text (model cm).
class Note {
  String id;
  Offset p;
  String text;
  int color;
  double size; // text height in cm

  Note({String? id, this.p = Offset.zero, this.text = '', this.color = 0xFF1565C0, this.size = 25})
      : id = id ?? newId();

  Map<String, dynamic> toJson() =>
      {'id': id, 'x': p.dx, 'y': p.dy, 'text': text, 'color': color, 'size': size};

  factory Note.fromJson(Map<String, dynamic> j) => Note(
        id: j['id'] as String?,
        p: Offset((j['x'] as num?)?.toDouble() ?? 0, (j['y'] as num?)?.toDouble() ?? 0),
        text: j['text'] as String? ?? '',
        color: (j['color'] as num?)?.toInt() ?? 0xFF1565C0,
        size: (j['size'] as num?)?.toDouble() ?? 25,
      );
}

bool isRtl(String s) => RegExp(r'[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]').hasMatch(s);

/// A drawing revision for the title block (PRD FR-08).
class Revision {
  String no; // e.g. "A", "B"
  DateTime date;
  String by;
  String description;
  Revision({required this.no, DateTime? date, this.by = '', this.description = ''})
      : date = date ?? DateTime.now();

  Map<String, dynamic> toJson() =>
      {'no': no, 'date': date.toIso8601String(), 'by': by, 'description': description};

  factory Revision.fromJson(Map<String, dynamic> j) => Revision(
        no: j['no'] as String? ?? '',
        date: DateTime.tryParse(j['date'] as String? ?? ''),
        by: j['by'] as String? ?? '',
        description: j['description'] as String? ?? '',
      );
}

class Project {
  String id;
  String name;
  String address;
  String client;
  String engineer;
  DateTime date;
  double northAngle; // degrees clockwise from "up" on the plan
  double wallThickness; // default, cm
  String paper; // 'A4' | 'A3'
  String unit; // 'm' | 'cm' (display on drawings)
  List<Room> rooms;
  List<Stroke> strokes;
  List<Note> notes;
  DateTime updated;
  String drawingNo; // title block, e.g. AMX-012-A-101
  List<Revision> revisions;
  Map<String, dynamic> extra; // unknown JSON keys, kept as they are

  /// Schema of the file this project was read from (1 for MeasurePlan 1.0).
  int loadedSchema;

  static const _keys = {
    'schemaVersion', 'id', 'name', 'address', 'client', 'engineer', 'date', 'northAngle',
    'wallThickness', 'paper', 'unit', 'rooms', 'strokes', 'notes', 'updated',
    'drawingNo', 'revisions',
  };

  Project({
    String? id,
    this.name = 'New project',
    this.address = '',
    this.client = '',
    this.engineer = '',
    DateTime? date,
    this.northAngle = 0,
    this.wallThickness = 12,
    this.paper = 'A3',
    this.unit = 'm',
    List<Room>? rooms,
    List<Stroke>? strokes,
    List<Note>? notes,
    DateTime? updated,
    Map<String, dynamic>? extra,
    this.loadedSchema = kSchemaVersion,
    this.drawingNo = '',
    List<Revision>? revisions,
  })  : id = id ?? newId(),
        revisions = revisions ?? [],
        extra = extra ?? {},
        date = date ?? DateTime.now(),
        rooms = rooms ?? [],
        strokes = strokes ?? [],
        notes = notes ?? [],
        updated = updated ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        ...extra,
        'schemaVersion': kSchemaVersion,
        'id': id,
        'name': name,
        'address': address,
        'client': client,
        'engineer': engineer,
        'date': date.toIso8601String(),
        'northAngle': northAngle,
        'wallThickness': wallThickness,
        'paper': paper,
        'unit': unit,
        'rooms': rooms.map((r) => r.toJson()).toList(),
        'strokes': strokes.map((s) => s.toJson()).toList(),
        'notes': notes.map((n) => n.toJson()).toList(),
        if (drawingNo.isNotEmpty) 'drawingNo': drawingNo,
        if (revisions.isNotEmpty) 'revisions': revisions.map((r) => r.toJson()).toList(),
        'updated': updated.toIso8601String(),
      };

  factory Project.fromJson(Map<String, dynamic> j) => Project(
        id: j['id'] as String?,
        name: j['name'] as String? ?? 'Project',
        address: j['address'] as String? ?? '',
        client: j['client'] as String? ?? '',
        engineer: j['engineer'] as String? ?? '',
        date: DateTime.tryParse(j['date'] as String? ?? ''),
        northAngle: (j['northAngle'] as num?)?.toDouble() ?? 0,
        wallThickness: (j['wallThickness'] as num?)?.toDouble() ?? 12,
        paper: j['paper'] as String? ?? 'A3',
        unit: j['unit'] as String? ?? 'm',
        rooms: ((j['rooms'] as List?) ?? [])
            .map((e) => Room.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        strokes: ((j['strokes'] as List?) ?? [])
            .map((e) => Stroke.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        notes: ((j['notes'] as List?) ?? [])
            .map((e) => Note.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        updated: DateTime.tryParse(j['updated'] as String? ?? ''),
        extra: _extra(j, _keys),
        loadedSchema: (j['schemaVersion'] as num?)?.toInt() ?? 1,
        drawingNo: j['drawingNo'] as String? ?? '',
        revisions: ((j['revisions'] as List?) ?? [])
            .map((e) => Revision.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );

  String get currentRevision => revisions.isEmpty ? '-' : revisions.last.no;

  String fmtLen(double cm) =>
      unit == 'cm' ? cm.toStringAsFixed(0) : (cm / 100).toStringAsFixed(2);

  double get totalArea =>
      rooms.map((r) => RoomGeom.of(r, this)).fold(0.0, (s, g) => s + g.area);
}

// ---------------------------------------------------------------- geometry

class RoomGeom {
  final Room room;
  final List<Offset> path; // walked path in world coords, n+1 points (open)
  final List<Offset> inner; // closed polygon, world coords (n vertices) or empty
  final List<Offset> outer; // outer face of walls
  final List<double> thick; // thickness per polygon edge
  final double misclosure; // cm
  final double area; // m²
  final double perimeter; // cm
  final double orient; // +1 / -1

  RoomGeom._(this.room, this.path, this.inner, this.outer, this.thick,
      this.misclosure, this.area, this.perimeter, this.orient);

  bool get closed => inner.length >= 3;

  static Offset _rot(Offset p, double deg) {
    final a = deg * math.pi / 180;
    final c = math.cos(a), s = math.sin(a);
    return Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
  }

  /// Local (un-placed) walked path: n+1 points.
  static List<Offset> localPath(Room r) {
    final pts = <Offset>[Offset.zero];
    var h = 0.0;
    var p = Offset.zero;
    for (final w in r.walls) {
      final a = h * math.pi / 180;
      p = p + Offset(math.cos(a), math.sin(a)) * w.length;
      pts.add(p);
      h += w.turn;
    }
    return pts;
  }

  factory RoomGeom.of(Room r, Project proj) {
    var local = localPath(r);
    final n = r.walls.length;
    double mis = 0;
    List<Offset> poly = [];
    if (n >= 3) {
      mis = (local.last - local.first).distance;
      if (r.adjustClosure && mis > 0.01) {
        // Compass (Bowditch) rule: spread the error proportionally to length.
        final total = r.walls.fold<double>(0, (s, w) => s + w.length);
        final err = local.last - local.first;
        var cum = 0.0;
        final adj = <Offset>[local.first];
        for (var i = 0; i < n; i++) {
          cum += r.walls[i].length;
          adj.add(local[i + 1] - err * (total == 0 ? 0.0 : cum / total));
        }
        local = adj;
      }
      poly = local.sublist(0, n);
    }
    Offset place(Offset p) => _rot(p, r.rotation) + Offset(r.x, r.y);
    final path = local.map(place).toList();
    final inner = poly.map(place).toList();

    final signed = signedArea2(inner);
    final per = polygonPerimeter(inner);
    final orient = signed >= 0 ? 1.0 : -1.0;
    final thick = List<double>.generate(
        inner.length, (i) => r.walls[i].thickness ?? proj.wallThickness);
    final outer = inner.length >= 3 ? offsetPolygon(inner, thick, orient) : <Offset>[];
    return RoomGeom._(r, path, inner, outer, thick, mis,
        signed.abs() / 2 / 10000, per, orient);
  }

  /// Interior normal of edge i.
  Offset nIn(int i) {
    final u = dir(i);
    return Offset(-u.dy, u.dx) * orient;
  }

  Offset dir(int i) {
    final a = inner[i], b = inner[(i + 1) % inner.length];
    final d = b - a;
    final l = d.distance;
    return l == 0 ? const Offset(1, 0) : d / l;
  }

  double edgeLen(int i) =>
      (inner[(i + 1) % inner.length] - inner[i]).distance;

  Offset get centroid {
    if (!closed) {
      if (path.isEmpty) return Offset(room.x, room.y);
      return path.reduce((a, b) => a + b) / path.length.toDouble();
    }
    return polygonCentroid(inner);
  }

  bool contains(Offset p) => pointInPolygon(closed ? outer : path, p);
}
