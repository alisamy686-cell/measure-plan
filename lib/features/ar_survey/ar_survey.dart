import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/services.dart';

import '../../core/geometry/polygon_edit.dart';
import '../../core/geometry/polygon_utils.dart';
import '../../models.dart';

/// Quality of one AR point or wall: a rule, never a percentage (V2 rule 6).
enum SurveyQuality { high, verify, low }

SurveyQuality qualityOf(String? s) => switch (s) {
      'high' => SurveyQuality.high,
      'low' => SurveyQuality.low,
      _ => SurveyQuality.verify,
    };

String qualityLabel(SurveyQuality q, {bool pro = false}) => switch (q) {
      SurveyQuality.high => pro ? 'HIGH CONFIDENCE' : 'Good',
      SurveyQuality.verify => pro ? 'NEEDS VERIFICATION' : 'Check with a tape',
      SurveyQuality.low => pro ? 'LOW CONFIDENCE' : 'Measure again',
    };

/// The worse of two qualities (a wall is as good as its weaker corner).
SurveyQuality worse(SurveyQuality a, SurveyQuality b) => a.index >= b.index ? a : b;

class SurveyPoint {
  final String id;
  final int seq;
  final double x, y, z; // metres, ARCore world (y up)
  final double spreadCm;
  final double? distanceM;
  final bool onPlane;
  final SurveyQuality quality;
  const SurveyPoint(this.id, this.seq, this.x, this.y, this.z, this.spreadCm, this.distanceM,
      this.onPlane, this.quality);
}

class Survey {
  final Map<String, dynamic> raw;
  final List<SurveyPoint> points;
  final List<String> warnings;
  const Survey(this.raw, this.points, this.warnings);
}

class SurveyError implements Exception {
  final String message;
  const SurveyError(this.message);
  @override
  String toString() => message;
}

double _num(Object? v, String what) {
  if (v is num && v.isFinite) return v.toDouble();
  throw SurveyError('The survey has an invalid $what.');
}

/// Validates the native JSON result. Throws [SurveyError] with a plain
/// message for anything that cannot be used.
Survey parseSurvey(String json) {
  Object? d;
  try {
    d = jsonDecode(json);
  } catch (_) {
    throw const SurveyError('The survey result could not be read.');
  }
  if (d is! Map<String, dynamic>) throw const SurveyError('The survey result could not be read.');
  if (d['version'] != 1) throw const SurveyError('This survey was made by a newer app version.');
  final list = d['points'];
  if (list is! List || list.length < 3) {
    throw const SurveyError('A room needs at least 3 corners.');
  }
  if (list.length > 100) throw const SurveyError('Too many corners in one survey.');
  final pts = <SurveyPoint>[];
  for (final e in list) {
    if (e is! Map) throw const SurveyError('The survey has an invalid point.');
    final spread = _num(e['spreadCm'], 'spread');
    if (spread < 0 || spread > 5) throw const SurveyError('A point was too unsteady to use.');
    pts.add(SurveyPoint(
      '${e['id'] ?? 'p${pts.length + 1}'}',
      (e['seq'] as num?)?.toInt() ?? pts.length + 1,
      _num(e['x'], 'position'),
      _num(e['y'], 'position'),
      _num(e['z'], 'position'),
      spread,
      (e['distanceM'] as num?)?.toDouble(),
      e['onPlane'] == true,
      qualityOf(e['quality'] as String?),
    ));
  }
  for (final p in pts) {
    if (p.x.abs() > 1000 || p.y.abs() > 1000 || p.z.abs() > 1000) {
      throw const SurveyError('The survey has an invalid position.');
    }
  }
  final w = <String>[for (final x in (d['warnings'] as List? ?? const [])) '$x'];
  return Survey(d, pts, w);
}

/// Floor points in plan cm (y-down): P1 at the origin, P1→P2 along +x.
/// Seen from above, ARCore's x/z map to plan x/y without mirroring.
List<Offset> surveyOutline(Survey s) {
  final p0 = s.points.first, p1 = s.points[1];
  final ang = math.atan2(p1.z - p0.z, p1.x - p0.x);
  final c = math.cos(ang), sn = math.sin(ang);
  return [
    for (final q in s.points)
      Offset(((q.x - p0.x) * c + (q.z - p0.z) * sn) * 100, (-(q.x - p0.x) * sn + (q.z - p0.z) * c) * 100)
  ];
}

/// The room built from a survey: a polygon room, every wall recorded as
/// AR_MEASURED with its quality; the raw survey is kept on the room.
Room roomFromSurvey(Survey s, {required String name, Offset at = Offset.zero}) {
  final pts = [for (final q in surveyOutline(s)) q + at];
  final r = roomFromWorldPoints(pts, name: name, source: MeasureSource.arMeasured);
  final n = s.points.length;
  for (var i = 0; i < n; i++) {
    final w = r.walls[i];
    final q = worse(s.points[i].quality, s.points[(i + 1) % n].quality);
    w.measured = Measurement(w.length, MeasureSource.arMeasured, DateTime.now(), quality: q.name);
  }
  r.survey = Map<String, dynamic>.from(s.raw);
  return r;
}

/// Problems shown in review (never fixed automatically).
List<String> surveyWarnings(Survey s, Room r) {
  final out = [...s.warnings];
  final issues = polygonIssues([for (final v in r.vertices) v.p]);
  for (final i in issues) {
    out.add(i.message);
  }
  final lows = [
    for (var i = 0; i < r.walls.length; i++)
      if (qualityOf(r.walls[i].measured?.quality) == SurveyQuality.low) 'W${i + 1}'
  ];
  if (lows.isNotEmpty) out.add('Measure again with a tape: ${lows.join(', ')}.');
  final off = s.points.where((p) => !p.onPlane).length;
  if (off > 0) out.add('$off corner(s) were beyond the detected floor.');
  return out;
}

/// The survey log for field validation: raw points, AR wall lengths and
/// the tape reference typed per wall (`survey.tape[wallId]`).
String surveyLog(Project p, Room r) {
  final tape = (r.survey?['tape'] as Map?) ?? const {};
  final g = RoomGeom.of(r, p);
  return const JsonEncoder.withIndent('  ').convert({
    'app': 'ARCHMIX MeasurePlan',
    'project': p.name,
    'room': r.name,
    'exportedAt': DateTime.now().toIso8601String(),
    'walls': [
      for (var i = 0; i < r.walls.length; i++)
        {
          'wall': 'W${i + 1}',
          'id': r.walls[i].id,
          'arCm': r.walls[i].measured?.value,
          'quality': r.walls[i].measured?.quality,
          'currentCm': g.closed ? double.parse(g.edgeLen(i).toStringAsFixed(1)) : r.walls[i].length,
          'tapeCm': tape[r.walls[i].id],
          'differenceCm': tape[r.walls[i].id] is num && r.walls[i].measured != null
              ? double.parse(((r.walls[i].measured!.value) - (tape[r.walls[i].id] as num)).toStringAsFixed(1))
              : null,
        }
    ],
    'survey': r.survey,
  });
}

/// Native bridge (android_src/ArSurveyActivity.kt).
class ArSurvey {
  static const _ch = MethodChannel('measureplan/ar');

  static Future<Map<String, Object?>> capabilities() async {
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>>('deviceCapabilities');
      return {for (final e in (m ?? const {}).entries) '${e.key}': e.value};
    } catch (_) {
      return const {'arcore': false};
    }
  }

  /// Runs a survey; returns the JSON, or null if cancelled.
  static Future<String?> run() async {
    try {
      return await _ch.invokeMethod<String>('surveyRoom');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
