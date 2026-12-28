import 'package:flutter/material.dart';

import 'core/app_settings.dart';
import 'core/theme/app_theme.dart';
import 'screens/projects_screen.dart';
import 'storage.dart';

final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Storage.onError = (msg) => scaffoldMessengerKey.currentState
      ?.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 6)));
  runApp(const MeasurePlanApp());
}

class MeasurePlanApp extends StatefulWidget {
  const MeasurePlanApp({super.key});

  @override
  State<MeasurePlanApp> createState() => _MeasurePlanAppState();
}

class _MeasurePlanAppState extends State<MeasurePlanApp> {
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    AppSettings.instance.load();
    // Finish every queued save before Android may kill the app.
    _life = AppLifecycleListener(
      onPause: Storage.flushAll,
      onHide: Storage.flushAll,
      onDetach: Storage.flushAll,
    );
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ARCHMIX MeasurePlan',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: scaffoldMessengerKey,
      theme: AppTheme.dark(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.dark,
      home: const ProjectsScreen(),
    );
  }
}
