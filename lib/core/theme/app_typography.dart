import 'dart:ui' show FontFeature, FontVariation;

import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Font families bundled in assets/fonts (downloaded by tool/patch_android.py).
abstract final class AppFonts {
  static const display = 'Marcellus';
  static const ui = 'Jost';
  static const arabic = 'Alexandria';
  static const fallback = [arabic];
}

/// Text styles (DESIGN_SYSTEM.md §4). Jost and Alexandria are variable fonts,
/// so the weight is also passed as a 'wght' variation.
abstract final class AppText {
  static TextStyle _ui(double size, double height, FontWeight w,
          {Color color = AppColors.textPrimary, double spacing = 0}) =>
      TextStyle(
        fontFamily: AppFonts.ui,
        fontFamilyFallback: AppFonts.fallback,
        fontSize: size,
        height: height / size,
        fontWeight: w,
        fontVariations: [FontVariation('wght', w.value.toDouble())],
        letterSpacing: spacing,
        color: color,
      );

  static TextStyle _display(double size, double height, {Color color = AppColors.textPrimary}) =>
      TextStyle(
        fontFamily: AppFonts.display,
        fontFamilyFallback: AppFonts.fallback,
        fontSize: size,
        height: height / size,
        fontWeight: FontWeight.w400,
        color: color,
      );

  static final display = _display(32, 40);
  static final h1 = _display(24, 32);
  static final h2 = _display(20, 28);
  static final title = _ui(17, 24, FontWeight.w600);
  static final body = _ui(15, 22, FontWeight.w400);
  static final bodyStrong = _ui(15, 22, FontWeight.w600);
  static final label = _ui(12, 16, FontWeight.w600, spacing: 0.96, color: AppColors.textMuted);
  static final caption = _ui(12, 16, FontWeight.w400, color: AppColors.textMuted);
  static final numeric = _ui(15, 22, FontWeight.w500)
      .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
  static final numericXl = _ui(28, 34, FontWeight.w500)
      .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}
