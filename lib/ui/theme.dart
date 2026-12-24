import 'package:material_ui/material_ui.dart';

/// Colours picked to feel like E-notty's dark theme.
class NColors {
  /// Light palette in use (set by the app root from the settings).
  static bool light = false;

  static Color get background =>
      light ? const Color(0xFFEDEFF2) : const Color(0xFF2F363C);
  static Color get bar =>
      light ? const Color(0xFFF9FAFB) : const Color(0xFF363E45);
  static Color get panel => light ? Colors.white : const Color(0xFF3B444C);
  static Color get panelLight =>
      light ? const Color(0xFFE1E5EA) : const Color(0xFF46505A);
  static Color get border =>
      light ? const Color(0xFF9AA4AE) : const Color(0xFF8C96A0);
  static Color get text =>
      light ? const Color(0xFF1E252B) : const Color(0xFFE9ECEF);
  static Color get textDim =>
      light ? const Color(0xFF5E6974) : const Color(0xFF9AA4AE);
  static const yellow = Color(0xFFF6D23E);
  static const yellowDark = Color(0xFFD7A92A);
  static const paper = Color(0xFFF4F1E6);
  static const danger = Color(0xFFE53935);
  static const ok = Color(0xFF66BB6A);

  static const folderColors = <Color>[
    Color(0xFFF6D23E), // classic yellow
    Color(0xFFEF5350),
    Color(0xFF263238),
    Color(0xFF5C6BC0),
    Color(0xFF29B6F6),
    Color(0xFF66BB6A),
    Color(0xFFFFA726),
    Color(0xFFBDBDBD),
    Color(0xFFAB47BC),
    Color(0xFF84FFDB),
    Color(0xFFF48FB1),
    Color(0xFF8D6E63),
  ];
}

/// Accent colours offered in the settings.
const accentChoices = <int>[
  0xFFF6D23E, // yellow (E-notty)
  0xFFFF8A65,
  0xFFF06292,
  0xFFBA68C8,
  0xFF7986CB,
  0xFF4FC3F7,
  0xFF4DB6AC,
  0xFF81C784,
];

/// Builds the theme for the palette currently in [NColors].
ThemeData buildTheme([Color accent = NColors.yellow]) {
  final light = NColors.light;
  // Bright accents are unreadable as text on a light background.
  final ink = light && accent.computeLuminance() > 0.35
      ? Color.lerp(accent, Colors.black, 0.45)!
      : accent;
  final onAccent = accent.computeLuminance() > 0.4
      ? Colors.black
      : Colors.white;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: light ? Brightness.light : Brightness.dark,
      ).copyWith(
        primary: ink,
        onPrimary: ink.computeLuminance() > 0.4 ? Colors.black : Colors.white,
        secondary: ink,
        surface: NColors.background,
        onSurface: NColors.text,
        surfaceContainerHighest: NColors.panel,
        error: NColors.danger,
      );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: NColors.background,
    canvasColor: NColors.background,
    dialogTheme: DialogThemeData(backgroundColor: NColors.bar),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: NColors.bar),
    drawerTheme: DrawerThemeData(backgroundColor: NColors.bar),
    appBarTheme: AppBarTheme(
      backgroundColor: NColors.bar,
      foregroundColor: NColors.text,
      centerTitle: true,
      elevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: NColors.panel,
      // Not an outline: there the name of a filled field lies half over
      // its edge.
      border: UnderlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.all(Radius.circular(4)),
      ),
      hintStyle: TextStyle(color: NColors.textDim),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: accent,
      foregroundColor: onAccent,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    textSelectionTheme: TextSelectionThemeData(cursorColor: ink),
  );
}

extension AccentContext on BuildContext {
  Color get accent => Theme.of(this).colorScheme.primary;
}

/// Colour of links to other notes.
Color get linkColor =>
    NColors.light ? const Color(0xFF1565C0) : const Color(0xFF90CAF9);
