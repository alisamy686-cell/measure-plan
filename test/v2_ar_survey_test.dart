import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/commands/project_commands.dart';
import 'package:measure_plan/core/geometry/polygon_edit.dart';
import 'package:measure_plan/features/ar_survey/ar_survey.dart';
import 'package:measure_plan/models.dart';

String fixture() => File('test/fixtures/ar_survey_rect.json').readAsStringSync();

void main() {
  test('survey → polygon room in cm, P1→P2 on +x, AR provenance and quality', () {
    final sv = parseSurvey(fixture());
    final r = roomFromSurvey(sv, name: 'Bedroom');
    expect(r.isPolygon, isTrue);
    final v = [for (final x in r.vertices) x.p];
    expect(v[0].distance, lessThan(1e-6));
    expect(v[1].dx, closeTo(400, 1e-3));
    expect(v[1].dy.abs(), lessThan(1e-3));
    expect(v[2].dx, closeTo(400, 1e-3));
    expect(v[2].dy, closeTo(300, 1e-3)); // not mirrored
    final p = Project(rooms: [r]);
    expect(RoomGeom.of(r, p).area, closeTo(12.0, 1e-6));
    expect(r.walls.map((w) => w.measured!.source).toSet(), {MeasureSource.arMeasured});
    // wall quality = the weaker of its two corners
    expect(r.walls.map((w) => w.measured!.quality).toList(), ['high', 'verify', 'low', 'low']);
    expect(r.survey!['device']['model'], 'Test Phone');
    expect(surveyWarnings(sv, r), contains(contains('W3, W4')));
    expect(surveyWarnings(sv, r), contains(contains('beyond the detected floor')));
  });

  test('bad payloads are refused with a message', () {
    final good = jsonDecode(fixture()) as Map<String, dynamic>;
    String mut(void Function(Map<String, dynamic> d) f) {
      final d = jsonDecode(jsonEncode(good)) as Map<String, dynamic>;
      f(d);
      return jsonEncode(d);
    }

    expect(() => parseSurvey('not json'), throwsA(isA<SurveyError>()));
    expect(() => parseSurvey(mut((d) => d['version'] = 2)), throwsA(isA<SurveyError>()));
    expect(() => parseSurvey(mut((d) => (d['points'] as List).removeRange(2, 4))),
        throwsA(isA<SurveyError>()));
    expect(() => parseSurvey(mut((d) => (d['points'] as List)[1]['x'] = 'a')), throwsA(isA<SurveyError>()));
    expect(() => parseSurvey(mut((d) => (d['points'] as List)[1]['spreadCm'] = 7.5)),
        throwsA(isA<SurveyError>()));
    expect(() => parseSurvey(mut((d) => (d['points'] as List)[0]['z'] = 1e9)), throwsA(isA<SurveyError>()));
  });

  test('a correction keeps the AR value; quality never becomes a percentage', () {
    final sv = parseSurvey(fixture());
    final r = roomFromSurvey(sv, name: 'Bedroom');
    final p = Project(rooms: [r]);
    expect(ProjectCommands(p).setWallLength(r.id, 0, 402, LengthPolicy.keepAngles), isNull);
    final w = r.walls[0];
    expect(w.measured!.value, closeTo(400, 1e-3));
    expect(w.measured!.source, MeasureSource.arMeasured);
    expect(w.corrections.last.value, 402);
    expect(w.source, MeasureSource.manuallyCorrected);
    expect(ProjectCommands.sourceLabel(w), contains('was 400.0 AR'));
    expect(qualityLabel(SurveyQuality.verify, pro: true), 'NEEDS VERIFICATION');
    expect(qualityLabel(SurveyQuality.high).contains('%'), isFalse);
  });

  test('AR room and drawn room give the same result through the same commands', () {
    final ar = roomFromSurvey(parseSurvey(fixture()), name: 'A');
    final drawn = roomFromWorldPoints(const [Offset(0, 0), Offset(400, 0), Offset(400, 300), Offset(0, 300)]);
    final pa = Project(rooms: [ar]), pd = Project(rooms: [drawn]);
    ProjectCommands(pa).setWallLength(ar.id, 1, 320, LengthPolicy.keepAngles);
    ProjectCommands(pd).setWallLength(drawn.id, 1, 320, LengthPolicy.keepAngles);
    final ga = RoomGeom.of(ar, pa), gd = RoomGeom.of(drawn, pd);
    expect(ga.area, closeTo(gd.area, 1e-6));
    for (var i = 0; i < 4; i++) {
      expect((ga.inner[i] - gd.inner[i]).distance, lessThan(1e-3));
    }
  });

  test('survey log carries AR, current and tape values per wall', () {
    final r = roomFromSurvey(parseSurvey(fixture()), name: 'Bedroom');
    final p = Project(name: 'Site', rooms: [r]);
    (r.survey!['tape'] = <String, dynamic>{})[r.walls[0].id] = 401.5;
    final log = jsonDecode(surveyLog(p, r)) as Map<String, dynamic>;
    final w0 = (log['walls'] as List).first as Map<String, dynamic>;
    expect(w0['tapeCm'], 401.5);
    expect(w0['differenceCm'], closeTo(-1.5, 1e-6));
    expect(log['survey']['points'], hasLength(4));
    // the survey (with the tape map) survives save / load
    final back = Project.fromJson(jsonDecode(jsonEncode(p.toJson())));
    expect(back.rooms.first.survey!['tape'][r.walls[0].id], 401.5);
  });
}
