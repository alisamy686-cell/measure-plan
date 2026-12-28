import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../storage.dart';

/// Simple mode hides advanced geometry tools; Pro shows everything.
/// The mode only changes the UI, never the project data.
enum AppMode { simple, pro }

/// App-wide preferences, stored in `<appDocuments>/app_settings.json`.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final instance = AppSettings._();

  AppMode mode = AppMode.simple;
  String lastEngineer = '';
  bool showGrid = true;
  bool loaded = false;

  bool get isPro => mode == AppMode.pro;

  Future<File> _file() async => File('${(await Storage.baseDir()).path}/app_settings.json');

  Future<void> load() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        mode = AppMode.values.firstWhere((m) => m.name == j['mode'], orElse: () => AppMode.simple);
        lastEngineer = j['lastEngineer'] as String? ?? '';
        showGrid = j['showGrid'] as bool? ?? true;
      }
    } catch (_) {
      // Bad settings must never block the app; defaults are fine.
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.writeAsString(
          jsonEncode({'mode': mode.name, 'lastEngineer': lastEngineer, 'showGrid': showGrid}));
    } catch (_) {}
  }

  void setMode(AppMode m) {
    if (m == mode) return;
    mode = m;
    notifyListeners();
    _save();
  }

  void toggleGrid() {
    showGrid = !showGrid;
    notifyListeners();
    _save();
  }

  void rememberEngineer(String name) {
    if (name.trim().isEmpty || name == lastEngineer) return;
    lastEngineer = name.trim();
    _save();
  }
}
