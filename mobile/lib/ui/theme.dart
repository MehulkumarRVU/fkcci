import 'package:material_ui/material_ui.dart';

/// Colours from the website's current theme (frontend/css/styles.css, TrinariX).
abstract final class PC {
  static const court = Color(0xFF110A1C);
  static const surface = Color(0xFF1C1430);
  static const line = Color(0xFFF4ECDD);
  static const muted = Color(0xFFA597B5);
  static const signal = Color(0xFFD8B26A);
  static const lavender = Color(0xFF9C7FE0);
  static const good = Color(0xFF3CCB9A);
  static const warn = Color(0xFFF2B35B);
  static const bad = Color(0xFFF0705A);
}

ThemeData pocketCoachTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: PC.signal,
    brightness: Brightness.dark,
    surface: PC.court,
    primary: PC.signal,
    secondary: PC.lavender,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: PC.court,
    appBarTheme: const AppBarTheme(backgroundColor: PC.court, foregroundColor: PC.line, elevation: 0),
    cardTheme: CardThemeData(color: PC.surface, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: PC.signal,
        foregroundColor: PC.court,
        minimumSize: const Size.fromHeight(56),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textTheme: Typography.whiteMountainView.apply(bodyColor: PC.line, displayColor: PC.line),
  );
}

Color cueColor(String cue) => cue.startsWith('❌') ? PC.bad : (cue.startsWith('⚠️') ? PC.warn : PC.good);
