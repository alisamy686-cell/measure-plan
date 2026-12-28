import 'dart:math' as math;
import 'dart:ui' show Offset;

/// All lengths are stored in centimetres. Model space is y-down (like the screen).

String newId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
    math.Random().nextInt(1 << 20).toRadixString(36);

class Wall {
  double length; // cm, as measured
  double turn; // degrees to turn after this wall: +90 = right, -90 = left
  double? thickness; // cm, null = project default

  Wall({this.length = 0, this.turn = 90, this.thickness});

  Map<String, dynamic> toJson() =>
      {'length': length, 'turn': turn, 'thickness': thickness};

  factory Wall.fromJson(Map<String, dynamic> j) => Wall(
        length: (j['length'] as num?)?.toDouble() ?? 0,
        turn: (j['turn'] as num?)?.toDouble() ?? 90,
        thickness: (j['thickness'] as num?)?.toDouble(),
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
  })  : id = id ?? newId(),
        walls = walls ?? [],
        openings = openings ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'height': height,
        'walls': walls.map((w) => w.toJson()).toList(),
        'openings': openings.map((o) => o.toJson()).toList(),
        'x': x,
        'y': y,
        'rotation': rotation,
        'adjustClosure': adjustClosure,
      };

  factory Room.fromJson(Map<String, dynamic> j) => Room(
        id: j['id'] as String?,
        name: j['name'] as String? ?? 'Room',
        height: (j['height'] as num?)?.toDouble() ?? 280,
        walls: ((j['walls'] as List?) ?? [])
            .map((e) => Wall.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        openings: ((j['openings'] as List?) ?? [])
            .map((e) => Opening.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        x: (j['x'] as num?)?.toDouble() ?? 0,
        y: (j['y'] as num?)?.toDouble() ?? 0,
        rotation: (j['rotation'] as num?)?.toDouble() ?? 0,
        adjustClosure: j['adjustClosure'] as bool? ?? true,
      );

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
  })  : id = id ?? newId(),
        date = date ?? DateTime.now(),
        rooms = rooms ?? [],
        strokes = strokes ?? [],
        notes = notes ?? [],
        updated = updated ?? DateTime.now();

  Map<String, dynamic> toJson() => {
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
      );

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

    double signed = 0, per = 0;
    for (var i = 0; i < inner.length; i++) {
      final a = inner[i], b = inner[(i + 1) % inner.length];
      signed += a.dx * b.dy - b.dx * a.dy;
      per += (b - a).distance;
    }
    final orient = signed >= 0 ? 1.0 : -1.0;
    final thick = List<double>.generate(
        inner.length, (i) => r.walls[i].thickness ?? proj.wallThickness);
    final outer = inner.length >= 3 ? _offset(inner, thick, orient) : <Offset>[];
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

  static List<Offset> _offset(List<Offset> v, List<double> t, double orient) {
    final n = v.length;
    Offset nOut(int i) {
      final d = v[(i + 1) % n] - v[i];
      final l = d.distance == 0 ? 1.0 : d.distance;
      return Offset(d.dy, -d.dx) / l * orient;
    }

    final out = <Offset>[];
    for (var i = 0; i < n; i++) {
      final p = (i - 1 + n) % n;
      final a1 = v[p] + nOut(p) * t[p];
      final d1 = v[i] - v[p];
      final a2 = v[i] + nOut(i) * t[i];
      final d2 = v[(i + 1) % n] - v[i];
      final cross = d1.dx * d2.dy - d1.dy * d2.dx;
      Offset q;
      if (cross.abs() < 1e-6) {
        q = a2;
      } else {
        final w = a2 - a1;
        final s = (w.dx * d2.dy - w.dy * d2.dx) / cross;
        q = a1 + d1 * s;
        final maxT = math.max(t[p], t[i]);
        if ((q - v[i]).distance > maxT * 4) q = a2; // very sharp corner
      }
      out.add(q);
    }
    return out;
  }

  Offset get centroid {
    if (!closed) {
      if (path.isEmpty) return Offset(room.x, room.y);
      return path.reduce((a, b) => a + b) / path.length.toDouble();
    }
    double a = 0, cx = 0, cy = 0;
    for (var i = 0; i < inner.length; i++) {
      final p = inner[i], q = inner[(i + 1) % inner.length];
      final c = p.dx * q.dy - q.dx * p.dy;
      a += c;
      cx += (p.dx + q.dx) * c;
      cy += (p.dy + q.dy) * c;
    }
    if (a.abs() < 1e-9) return inner.first;
    return Offset(cx / (3 * a), cy / (3 * a));
  }

  bool contains(Offset p) {
    final poly = closed ? outer : path;
    if (poly.length < 3) return false;
    var inside = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final a = poly[i], b = poly[j];
      if ((a.dy > p.dy) != (b.dy > p.dy) &&
          p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
        inside = !inside;
      }
    }
    return inside;
  }
}
