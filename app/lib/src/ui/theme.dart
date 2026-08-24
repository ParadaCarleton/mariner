//! Theme: Material 3 with a GNOME-blue seed colour.

import 'package:flutter/material.dart';

const Color kMarinerSeed = Color(0xFF3584E4);
const Color kFolderYellow = Color(0xFFE3A008);

ThemeData buildMarinerTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: kMarinerSeed,
    brightness: brightness,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    visualDensity: VisualDensity.standard,
  );
  return base.copyWith(
    dividerColor: scheme.outlineVariant.withOpacity(0.5),
    listTileTheme: ListTileThemeData(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: brightness == Brightness.dark
          ? const Color(0xFF3D3846)
          : const Color(0xFF2E3436),
      contentTextStyle: const TextStyle(color: Colors.white),
    ),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 400)),
  );
}

ThemeMode themeModeFromPrefs(String mode) {
  switch (mode) {
    case 'light':
      return ThemeMode.light;
    case 'dark':
      return ThemeMode.dark;
    default:
      return ThemeMode.system;
  }
}
