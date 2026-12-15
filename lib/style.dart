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

const condensed = TextStyle(fontFamily: 'RobotoCondensed', fontSize: 14, color: Tones.soft);

final lightTable = ThemeData(
  fontFamily: 'Roboto',
  scaffoldBackgroundColor: Tones.table,
  splashFactory: NoSplash.splashFactory,
  colorScheme: const ColorScheme.light(
    primary: Tones.marker,
    surface: Tones.table,
    onSurface: Tones.ink,
    error: Tones.alert,
  ),
  textTheme: const TextTheme(
    displaySmall: TextStyle(fontSize: 40, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -1),
    titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
    titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
    bodyLarge: TextStyle(fontSize: 17, height: 1.5),
    bodyMedium: TextStyle(fontSize: 14, height: 1.4, color: Tones.soft),
  ).apply(displayColor: Tones.ink),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 48),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(4))),
    ),
  ),
);
