// Writes sample PDF/DXF files for visual review (rendered to PNG in CI).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/geometry/shape_presets.dart';
import 'package:measure_plan/drawing.dart';
import 'package:measure_plan/export/dxf_export.dart';
import 'package:measure_plan/export/pdf_export.dart';
import 'package:measure_plan/models.dart';

Project sample() {
  final raw = File('test/fixtures/legacy_build1.json').readAsStringSync();
  final p = Project.fromJson(jsonDecode(raw))
    ..name = 'Villa 12 – Apartment 3'
    ..client = 'Mr. Ahmed'
    ..address = 'New Cairo, 5th Settlement'
    ..unit = 'm'
    ..paper = 'A3';
  final l = Room(
      name: 'Living',
      walls: shapeWalls(ShapeType.lShape, {'A': 600, 'B': 450, 'C': 200, 'D': 150}),
      x: 0,
      y: 312);
  l.openings.addAll([
    Opening(type: OpeningType.door, wall: 4, offset: 80, width: 100),
    Opening(type: OpeningType.window, wall: 3, offset: 60, width: 160, height: 140, sill: 90),
  ]);
  p.rooms.add(l);
  p.notes.add(Note(p: const Offset(430, 560), text: 'رطوبة هنا', color: 0xFFC62828, size: 22));
  return p;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('write sample exports', () async {
    final dir = Directory('test_screens/shots')..createSync(recursive: true);
    final p = sample();
    File('${dir.path}/sample_A3.pdf').writeAsBytesSync(await buildPdf(p));
    p.paper = 'A4';
    File('${dir.path}/sample_A4.pdf').writeAsBytesSync(await buildPdf(p));
    File('${dir.path}/sample.dxf').writeAsStringSync(buildDxf(p));
    p
      ..paper = 'A3'
      ..drawingNo = 'AMX-012-A-101'
      ..revisions.addAll([
        Revision(no: 'A', by: 'Eng. X', description: 'First survey'),
        Revision(no: 'B', by: 'Eng. X', description: 'Kitchen re-measured'),
      ]);
    File('${dir.path}/sample_arch.pdf')
        .writeAsBytesSync(await buildPdf(p, profile: DrawingProfile.architectural));
    expect(rootBundle, isNotNull);
  });
}
