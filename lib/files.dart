import 'package:flutter/services.dart';

/// Native file access (android_src/MainActivity.kt, channel 'measureplan/files').
class NativeFiles {
  static const _ch = MethodChannel('measureplan/files');

  /// Opens the system file picker and returns the chosen file's text,
  /// or null if the user cancelled.
  static Future<String?> pickText() async {
    try {
      return await _ch.invokeMethod<String>('pickText');
    } on PlatformException catch (e) {
      throw Exception(e.message ?? 'Could not read the file');
    } on MissingPluginException {
      return null;
    }
  }
}
