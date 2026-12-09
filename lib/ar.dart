import 'package:flutter/services.dart';

/// Bridge to the native ARCore measuring screen (android_src/ArMeasureActivity.kt).
class ArMeasure {
  static const _ch = MethodChannel('measureplan/ar');
  static bool? _supported;

  static Future<bool> isSupported() async {
    if (_supported != null) return _supported!;
    try {
      _supported = await _ch.invokeMethod<bool>('isSupported') ?? false;
    } catch (_) {
      _supported = false;
    }
    return _supported!;
  }

  /// Returns the measured distance in cm, or null if cancelled.
  static Future<double?> measure() async {
    try {
      final v = await _ch.invokeMethod<double>('measure');
      return v;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
