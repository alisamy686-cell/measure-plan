// Renders real app screens to PNG for visual review (not part of `flutter test`).
// Run: flutter test test_screens --update-goldens  → test_screens/shots/*.png
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/core/app_settings.dart';
import 'package:measure_plan/core/geometry/shape_presets.dart';
import 'package:measure_plan/core/theme/app_theme.dart';
import 'package:measure_plan/features/room_builder/guided_walls_screen.dart';
import 'package:measure_plan/features/room_builder/new_room_screen.dart';
import 'package:measure_plan/features/room_builder/sketch_room_screen.dart';
import 'package:measure_plan/main.dart';
import 'package:measure_plan/models.dart';
import 'package:measure_plan/screens/plan_screen.dart';
import 'package:measure_plan/screens/room_editor_screen.dart';
import 'package:measure_plan/storage.dart';

Future<void> _fonts() async {
  Future<void> load(String family, List<String> assets) async {
    final l = FontLoader(family);
    for (final a in assets) {
      l.addFont(rootBundle.load(a));
    }
    await l.load();
  }

  await load('Jost', ['assets/fonts/Jost.ttf']);
  await load('Marcellus', ['assets/fonts/Marcellus-Regular.ttf']);
  await load('Alexandria', ['assets/fonts/Alexandria.ttf']);
  await load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
}

Project _apartment() {
  final raw = File('test/fixtures/legacy_build1.json').readAsStringSync();
  final p = Project.fromJson(jsonDecode(raw))
    ..name = 'Villa 12 – Apartment 3'
    ..client = 'Mr. Ahmed'
    ..unit = 'm';
  final l = Room(
      name: 'Living',
      walls: shapeWalls(ShapeType.lShape, {'A': 600, 'B': 450, 'C': 200, 'D': 150}),
      x: 0,
      y: 324);
  l.openings.add(Opening(type: OpeningType.door, wall: 4, offset: 80, width: 100));
  p.rooms.add(l);
  p.notes.add(Note(p: const Offset(430, 520), text: 'رطوبة هنا', color: 0xFFC62828, size: 22));
  return p;
}

void main() {
  late Directory tmp;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _fonts();
  });
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('mp_shots');
    Storage.baseDir = () async => tmp;
    Storage.tempDir = () async => tmp;
  });

  Future<void> phone(WidgetTester t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.625;
  }

  Future<void> shot(WidgetTester t, String name) async {
    await expectLater(find.byType(MaterialApp).first, matchesGoldenFile('shots/$name.png'));
  }

  Widget app(Widget home) => MaterialApp(
      debugShowCheckedModeBanner: false, theme: AppTheme.dark(), home: home);

  testWidgets('01 projects empty', (t) async {
    await phone(t);
    await t.runAsync(() async {
      await t.pumpWidget(const MeasurePlanApp());
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await t.pump();
    await t.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await t.pump();
    await shot(t, '01_projects_empty');
  });

  testWidgets('02 projects list', (t) async {
    await phone(t);
    await t.runAsync(() async {
      await Storage.save(_apartment());
      await Storage.save(Project(name: 'Office – 4th floor', client: 'ARCHMIX')
        ..rooms.add(Room(name: 'Office', walls: shapeWalls(ShapeType.rectangle, {'A': 500, 'B': 400}))));
      await Storage.flushAll();
      await t.pumpWidget(const MeasurePlanApp());
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await t.pump();
    await shot(t, '02_projects_list');
  });

  testWidgets('03 plan', (t) async {
    await phone(t);
    AppSettings.instance.setMode(AppMode.simple);
    await t.pumpWidget(app(PlanScreen(project: _apartment())));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await shot(t, '03_plan');
  });

  testWidgets('04 plan room selected', (t) async {
    await phone(t);
    await t.pumpWidget(app(PlanScreen(project: _apartment())));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final size = t.view.physicalSize / t.view.devicePixelRatio;
    await t.tapAt(Offset(size.width * 0.33, size.height * 0.42));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400)); // let the FAB animate out
    await shot(t, '04_plan_selected');
  });

  testWidgets('05 new room chooser', (t) async {
    await phone(t);
    await t.pumpWidget(app(const NewRoomScreen(defaultName: 'Room 3')));
    await t.pump();
    await shot(t, '05_new_room');
  });

  testWidgets('06 new room L-shape', (t) async {
    await phone(t);
    await t.pumpWidget(app(const NewRoomScreen(defaultName: 'Room 3')));
    await t.pump();
    await t.tap(find.text('L-shape'));
    await t.pump();
    await shot(t, '06_new_room_L');
  });

  testWidgets('07 guided walls', (t) async {
    await phone(t);
    final r = Room(name: 'Bedroom', walls: [Wall(length: 420), Wall(length: 310), Wall()]);
    final p = Project(rooms: [r]);
    await t.pumpWidget(app(GuidedWallsScreen(project: p, room: r)));
    await t.pump();
    await shot(t, '07_guided_walls');
  });

  testWidgets('08 room editor pro', (t) async {
    await phone(t);
    AppSettings.instance.setMode(AppMode.pro);
    final p = _apartment();
    await t.pumpWidget(app(RoomEditorScreen(project: p, room: p.rooms.first)));
    await t.pump();
    await shot(t, '08_room_editor_pro');
    AppSettings.instance.setMode(AppMode.simple);
  });

  testWidgets('09 sketch room', (t) async {
    await phone(t);
    await t.pumpWidget(app(const SketchRoomScreen(name: 'Kitchen')));
    await t.pump();
    final pts = <Offset>[];
    const c = [Offset(70, 220), Offset(330, 226), Offset(326, 420), Offset(200, 416), Offset(204, 520), Offset(74, 516)];
    for (var i = 0; i < c.length; i++) {
      final a = c[i], b = c[(i + 1) % c.length];
      for (var k = 0; k < 12; k++) {
        pts.add(Offset.lerp(a, b, k / 12)! + Offset((k % 3) * 1.5, (k % 2) * 2.0));
      }
    }
    pts.add(c.first + const Offset(5, 3));
    final g = await t.startGesture(pts.first);
    for (final p in pts.skip(1)) {
      await g.moveTo(p);
    }
    await g.up();
    await t.pump();
    await shot(t, '09_sketch');
  });
}
