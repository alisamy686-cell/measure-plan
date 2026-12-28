// End-to-end checks of the plan editor through real taps.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/app_settings.dart';
import 'package:measure_plan/core/geometry/shape_presets.dart';
import 'package:measure_plan/core/history.dart';
import 'package:measure_plan/core/theme/app_theme.dart';
import 'package:measure_plan/features/editor/editor_core.dart';
import 'package:measure_plan/models.dart';
import 'package:measure_plan/screens/plan_screen.dart';
import 'package:measure_plan/storage.dart';

void main() {
  late Directory tmp;

  Future<Project> open(WidgetTester t) async {
    tmp = (await t.runAsync(() => Directory.systemTemp.createTemp('mp_plan')))!;
    Storage.baseDir = () async => tmp;
    Storage.tempDir = () async => tmp;
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.625;
    AppSettings.instance.setMode(AppMode.simple);
    final p = Project(name: 'T', unit: 'cm')
      ..rooms.add(Room(name: 'Bedroom', walls: shapeWalls(ShapeType.rectangle, {'A': 420, 'B': 300})));
    await t.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: PlanScreen(project: p)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    return p;
  }

  Offset at(WidgetTester t, Offset world) {
    final h = t.state(find.byType(PlanScreen)) as PlanViewHandle;
    return t.getTopLeft(find.byKey(const Key('planCanvas'))) + h.toScreen(world);
  }

  // Saves started under the fake test clock can't be awaited here; the
  // temp folder is left to the OS.
  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
  }

  testWidgets('tap a length label, type 4.5 m, Apply → one undo step', (t) async {
    final p = await open(t);
    final r = p.rooms.first;
    final g = RoomGeom.of(r, p);
    await t.tapAt(at(t, wallLabelAt(g, 0)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400)); // the Add button animates out
    expect(find.byKey(const Key('dimField')), findsOneWidget);
    await t.tap(find.text('m'));
    await t.pump();
    await t.enterText(find.byKey(const Key('dimField')), '4.5');
    await t.tap(find.byKey(const Key('dimApply')));
    await t.pump();
    expect(find.byKey(const Key('dimField')), findsNothing);
    expect(r.isPolygon, isTrue);
    expect(RoomGeom.of(r, p).edgeLen(0), closeTo(450, 1e-6));
    expect(RoomGeom.of(r, p).edgeLen(1), closeTo(300, 1e-6)); // kept the shape
    expect(r.walls[0].measured!.value, 420);
    History.of(p).undo();
    expect(r.isPolygon, isFalse);
    expect(r.walls[0].length, 420);
    await done(t);
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('drag a corner of the selected room', (t) async {
    final p = await open(t);
    final r = p.rooms.first;
    await t.tapAt(at(t, const Offset(210, 150)));
    await t.pump();
    final g = await t.startGesture(at(t, const Offset(420, 300)));
    await t.pump();
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(at(t, Offset(420 + 8.0 * i, 300 + 6.0 * i)));
      await t.pump();
    }
    await g.up();
    await t.pump();
    final geo = RoomGeom.of(r, p);
    expect(r.isPolygon, isTrue);
    expect((geo.inner[2] - const Offset(500, 360)).distance, lessThan(3)); // snapped to 1 cm
    expect(History.of(p).undoLabel, 'Move corner');
    await done(t);
  }, timeout: const Timeout(Duration(seconds: 60)));

  testWidgets('draw a room point by point and close it on the first point', (t) async {
    final p = await open(t);
    await t.tap(find.byTooltip('Draw a room'));
    await t.pump();
    for (final w in const [Offset(600, 0), Offset(900, 0), Offset(900, 250), Offset(600, 250), Offset(601, 1)]) {
      await t.tapAt(at(t, w));
      await t.pump();
    }
    expect(p.rooms.length, 2);
    final nr = p.rooms.last;
    expect(nr.isPolygon, isTrue);
    expect(nr.walls.length, 4);
    expect(RoomGeom.of(nr, p).area, closeTo(7.5, 0.05));
    expect(nr.walls.every((w) => w.sketched), isTrue); // drawn, not measured
    await done(t);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
