// App smoke test. Also keeps `flutter create` from generating its template test.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/main.dart';
import 'package:measure_plan/storage.dart';

void main() {
  testWidgets('app starts on the projects screen with an empty list', (tester) async {
    final tmp = (await tester.runAsync(() => Directory.systemTemp.createTemp('mp_widget')))!;
    Storage.baseDir = () async => tmp;
    Storage.tempDir = () async => tmp;
    // Real file IO must run outside the fake test clock.
    await tester.runAsync(() async {
      await tester.pumpWidget(const MeasurePlanApp());
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(find.text('New project'), findsWidgets);
    await tester.runAsync(() => tmp.delete(recursive: true));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
