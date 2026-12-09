import 'package:flutter/material.dart';

import 'screens/projects_screen.dart';

void main() => runApp(const MeasurePlanApp());

class MeasurePlanApp extends StatelessWidget {
  const MeasurePlanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MeasurePlan',
      debugShowCheckedModeBanner: false,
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
