import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/geometry/shape_presets.dart';
import 'package:measure_plan/drawing.dart';
import 'package:measure_plan/export/pdf_export.dart';
import 'package:measure_plan/models.dart';

Room rect(double l, double w, {double x = 0, double y = 0}) =>
    Room(walls: shapeWalls(ShapeType.rectangle, {'A': l, 'B': w}), x: x, y: y);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('chained dimensions add up to the overall dimension', () {
    final p = Project(rooms: [rect(400, 300), rect(350, 300, x: 412)], unit: 'cm');
    final texts = buildDrawing(p).prims.whereType<PText>().where((t) => t.layer == Layer.dims);
    final horizontal = texts.where((t) => t.angle == 0).map((t) => double.parse(t.text)).toList();
    // overall outer width = 12 + 400 + 12 + 350 + 12 = 786
    expect(horizontal, contains(786));
    // the chain along the top includes the wall thickness steps
    expect(horizontal, containsAll([400.0, 350.0]));
  });

  test('architectural profile hides per-wall labels, keeps room labels and chains', () {
    final p = Project(rooms: [rect(400, 300)], unit: 'cm');
    final survey = buildDrawing(p).prims.whereType<PText>().length;
    final arch = buildDrawing(p, profile: DrawingProfile.architectural).prims.whereType<PText>();
    expect(arch.length, lessThan(survey));
    expect(arch.where((t) => t.layer == Layer.text).length, 2); // name + area
  });

  test('revisions + drawing number round-trip; current revision is the last', () {
    final p = Project(drawingNo: 'AMX-1')
      ..revisions.addAll([Revision(no: 'A'), Revision(no: 'B', description: 'x')]);
    final back = Project.fromJson(p.toJson());
    expect(back.drawingNo, 'AMX-1');
    expect(back.currentRevision, 'B');
    expect(Project().toJson().containsKey('revisions'), isFalse);
  });

  test('a drawing too big for any standard scale is printed NTS (no crash)', () async {
    final p = Project(rooms: [rect(40000, 30000)], paper: 'A4');
    final bytes = await buildPdf(p);
    expect(bytes.length, greaterThan(1000));
  });

  test('both PDF profiles build', () async {
    final p = Project(rooms: [rect(400, 300)], name: 'غرفة', client: 'عميل');
    expect((await buildPdf(p)).length, greaterThan(1000));
    expect((await buildPdf(p, profile: DrawingProfile.architectural)).length, greaterThan(1000));
  });
}
