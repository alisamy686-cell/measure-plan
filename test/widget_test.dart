// App smoke test. Also keeps `flutter create` from generating its template test.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:measure_plan/main.dart';
import 'package:measure_plan/storage.dart';

void main() {
  testWidgets('app starts on the projects screen with an empty list', (tester) async {
    final tmp = await Directory.systemTemp.createTemp('mp_widget');
    Storage.baseDir = () async => tmp;
    Storage.tempDir = () async => tmp;
    await tester.pumpWidget(const MeasurePlanApp());
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    expect(find.text('New project'), findsWidgets);
    await tmp.delete(recursive: true);
  });
}
