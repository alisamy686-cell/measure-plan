import 'package:flutter/material.dart';

/// ARCHMIX colour tokens (DESIGN_SYSTEM.md §3). Use these, never raw colours.
abstract final class AppColors {
  // brand core
  static const black = Color(0xFF121212);
  static const gold = Color(0xFFB8913A);
  static const paper = Color(0xFFF4F1EA);
  static const goldDark = Color(0xFF7A5C1E);
  static const goldLight = Color(0xFFE5CB88);

  // dark graphite UI
  static const bg = black;
  static const surface1 = Color(0xFF1C1C1C);
  static const surface2 = Color(0xFF262626);
  static const surface3 = Color(0xFF2B2B2B);
  static const outline = Color(0xFF3A3732);
  static const outlineStrong = Color(0xFF7D776C);
  static const textPrimary = paper;
  static const textSecondary = Color(0xFFC9C3B6);
  static const textMuted = Color(0xFFA8A398);
  static const error = Color(0xFFE57373);
  static const warning = Color(0xFFE0A84A);
  static const success = Color(0xFF7CB66B);
  static const info = Color(0xFF7FB0E8);

  // drawing sheet (in-app canvas)
  static const canvas = paper;
  static const ink = black;
  static const inkSecondary = Color(0xFF5E5A52);
  static const inkMuted = Color(0xFF6B665D);
  static const roomFill = Color(0xFFECE7DC);
  static const wallFill = Color(0xFF2B2B2B);
  static const gridMinor = Color(0xFFE2DDD2);
  static const gridMajor = Color(0xFFCFC8BA);
  static const selection = goldDark;
  static const issue = Color(0xFFB3261E);
  static const okCanvas = Color(0xFF2E7D32);
  static const warnCanvas = Color(0xFF8A5A00);
  static const infoCanvas = Color(0xFF1E5AA8);
  static const boundary = Color(0xFF8C877C);

  /// Markup colours for strokes and notes (all readable on paper).
  static const markup = [0xFF121212, 0xFFC62828, 0xFF1565C0, 0xFF2E7D32, 0xFF7A5C1E];
}
