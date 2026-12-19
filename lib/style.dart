import 'package:flutter/material.dart';

/// A photographer's light table: neutral greys, so the pictures' own colours
/// read true, and one marker blue for what is chosen.
abstract final class Tones {
  static const table = Color(0xFFD5D8D8);
  static const sheet = Color(0xFFE6E8E8);
  static const paper = Color(0xFFFFFFFF);
  static const edge = Color(0xFFA9AFAF);
  static const ink = Color(0xFF1B2123);
  static const soft = Color(0xFF4A5356);
  static const marker = Color(0xFF1F3FC4);
  static const alert = Color(0xFFA3211B);
}

const condensed = TextStyle(
  fontFamily: 'RobotoCondensed',
  fontSize: 14,
  color: Tones.soft,
);

const _corner = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(4)),
);

OutlineInputBorder _line(Color color, [double width = 1]) => OutlineInputBorder(
  borderRadius: const BorderRadius.all(Radius.circular(4)),
  borderSide: BorderSide(color: color, width: width),
);

final lightTable = ThemeData(
  fontFamily: 'Roboto',
  scaffoldBackgroundColor: Tones.table,
  splashFactory: NoSplash.splashFactory,
  colorScheme: const ColorScheme.light(
    primary: Tones.marker,
    surface: Tones.table,
    onSurface: Tones.ink,
    onSurfaceVariant: Tones.soft,
    outline: Tones.edge,
    error: Tones.alert,
  ),
  textTheme: const TextTheme(
    displayMedium: TextStyle(
      fontSize: 56,
      height: 1.04,
      fontWeight: FontWeight.w700,
      letterSpacing: -1.5,
    ),
    displaySmall: TextStyle(
      fontSize: 40,
      height: 1.1,
      fontWeight: FontWeight.w700,
      letterSpacing: -1,
    ),
    titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
    titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
    bodyLarge: TextStyle(fontSize: 17, height: 1.5),
    bodyMedium: TextStyle(fontSize: 14, height: 1.4, color: Tones.soft),
  ).apply(displayColor: Tones.ink),
  textSelectionTheme: TextSelectionThemeData(
    cursorColor: Tones.marker,
    selectionColor: Tones.marker.withValues(alpha: 0.22),
    selectionHandleColor: Tones.marker,
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Tones.paper,
    floatingLabelBehavior: FloatingLabelBehavior.always,
    labelStyle: const TextStyle(color: Tones.ink, fontWeight: FontWeight.w500),
    helperStyle: const TextStyle(color: Tones.soft, fontSize: 13, height: 1.4),
    helperMaxLines: 3,
    errorMaxLines: 3,
    hintStyle: const TextStyle(color: Color(0xFF6B7477)),
    enabledBorder: _line(Tones.edge),
    focusedBorder: _line(Tones.marker, 2),
    errorBorder: _line(Tones.alert),
    focusedErrorBorder: _line(Tones.alert, 2),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      shape: _corner,
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      foregroundColor: Tones.ink,
      side: const BorderSide(color: Tones.ink, width: 1.5),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      shape: _corner,
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(minimumSize: const Size(0, 44), shape: _corner),
  ),
  progressIndicatorTheme: const ProgressIndicatorThemeData(
    color: Tones.marker,
    linearTrackColor: Tones.sheet,
  ),
  snackBarTheme: const SnackBarThemeData(
    backgroundColor: Tones.ink,
    behavior: SnackBarBehavior.floating,
  ),
);
