import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'app_typography.dart';

/// Spacing and radii (DESIGN_SYSTEM.md §5).
abstract final class AppSpace {
  static const xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 24.0, xxl = 32.0;
  static const rInput = 6.0, rButton = 8.0, rCard = 12.0, rSheet = 16.0;
}

abstract final class AppTheme {
  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: AppColors.gold,
      onPrimary: AppColors.black,
      primaryContainer: AppColors.goldDark,
      onPrimaryContainer: AppColors.paper,
      secondary: AppColors.goldLight,
      onSecondary: AppColors.black,
      surface: AppColors.surface1,
      onSurface: AppColors.textPrimary,
      onSurfaceVariant: AppColors.textSecondary,
      surfaceContainerLowest: AppColors.bg,
      surfaceContainerLow: AppColors.surface1,
      surfaceContainer: AppColors.surface1,
      surfaceContainerHigh: AppColors.surface2,
      surfaceContainerHighest: AppColors.surface3,
      outline: AppColors.outlineStrong,
      outlineVariant: AppColors.outline,
      error: AppColors.error,
      onError: AppColors.black,
    );

    final buttonText = AppText.bodyStrong.copyWith(letterSpacing: 0.6);
    const buttonShape = RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppSpace.rButton)));

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.bg,
      fontFamily: AppFonts.ui,
      fontFamilyFallback: AppFonts.fallback,
      textTheme: TextTheme(
        displaySmall: AppText.display,
        headlineSmall: AppText.h1,
        titleLarge: AppText.h2,
        titleMedium: AppText.title,
        titleSmall: AppText.bodyStrong,
        bodyLarge: AppText.body,
        bodyMedium: AppText.body,
        bodySmall: AppText.caption,
        labelLarge: buttonText,
        labelMedium: AppText.label,
        labelSmall: AppText.caption,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.bg,
        foregroundColor: AppColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: AppText.h2,
        shape: const Border(bottom: BorderSide(color: AppColors.outline)),
      ),
      cardTheme: const CardThemeData(
        color: AppColors.surface1,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppSpace.rCard)),
          side: BorderSide(color: AppColors.outline),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.gold,
          foregroundColor: AppColors.black,
          disabledBackgroundColor: AppColors.surface3,
          minimumSize: const Size(64, 48),
          textStyle: buttonText,
          shape: buttonShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.goldLight,
          side: const BorderSide(color: AppColors.gold),
          minimumSize: const Size(48, 48),
          textStyle: buttonText,
          shape: buttonShape,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.goldLight,
          textStyle: buttonText,
          shape: buttonShape,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: AppColors.textSecondary,
          minimumSize: const Size(48, 48),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.black,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface3,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        labelStyle: AppText.body.copyWith(color: AppColors.textMuted),
        floatingLabelStyle: AppText.label.copyWith(color: AppColors.goldLight),
        hintStyle: AppText.body.copyWith(color: AppColors.textMuted),
        suffixStyle: AppText.body.copyWith(color: AppColors.textMuted),
        helperStyle: AppText.caption,
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppSpace.rInput)),
          borderSide: BorderSide(color: AppColors.outlineStrong),
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppSpace.rInput)),
          borderSide: BorderSide(color: AppColors.outlineStrong),
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppSpace.rInput)),
          borderSide: BorderSide(color: AppColors.gold, width: 2),
        ),
        errorBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppSpace.rInput)),
          borderSide: BorderSide(color: AppColors.error, width: 2),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface2,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppSpace.rSheet))),
        titleTextStyle: AppText.h2,
        contentTextStyle: AppText.body,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface2,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: AppColors.goldDark,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(AppSpace.rSheet))),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.surface2,
        surfaceTintColor: Colors.transparent,
        textStyle: AppText.body,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppSpace.rCard)),
          side: BorderSide(color: AppColors.outline),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.surface2,
        contentTextStyle: AppText.body,
        actionTextColor: AppColors.goldLight,
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppSpace.rButton)),
          side: BorderSide(color: AppColors.outline),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.surface3,
        selectedColor: AppColors.surface3,
        side: const BorderSide(color: AppColors.outline),
        labelStyle: AppText.body.copyWith(fontSize: 13),
        shape: const StadiumBorder(),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected) ? AppColors.gold : AppColors.surface3),
          foregroundColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected) ? AppColors.black : AppColors.textSecondary),
          side: const WidgetStatePropertyAll(BorderSide(color: AppColors.outlineStrong)),
          shape: const WidgetStatePropertyAll(buttonShape),
          minimumSize: const WidgetStatePropertyAll(Size(48, 44)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.black : AppColors.textMuted),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.gold : AppColors.surface3),
        trackOutlineColor: const WidgetStatePropertyAll(AppColors.outlineStrong),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: AppColors.textSecondary,
        textColor: AppColors.textPrimary,
        titleTextStyle: AppText.body,
        subtitleTextStyle: AppText.caption,
      ),
      dividerTheme: const DividerThemeData(color: AppColors.outline, thickness: 1),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.gold),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(AppSpace.rInput),
          border: Border.all(color: AppColors.outline),
        ),
        textStyle: AppText.caption.copyWith(color: AppColors.textPrimary),
      ),
    );
  }
}
