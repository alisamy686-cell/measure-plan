import 'package:flutter/material.dart';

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
      title: 'MeasurePlan',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: scaffoldMessengerKey,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1E88E5),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          isDense: true,
        ),
      ),
      home: const ProjectsScreen(),
    );
  }
}
