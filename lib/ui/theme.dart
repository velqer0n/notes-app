import 'package:material_ui/material_ui.dart';

/// Colours picked to feel like E-notty's dark theme.
class NColors {
  static const background = Color(0xFF2F363C);
  static const bar = Color(0xFF363E45);
  static const panel = Color(0xFF3B444C);
  static const panelLight = Color(0xFF46505A);
  static const border = Color(0xFF8C96A0);
  static const text = Color(0xFFE9ECEF);
  static const textDim = Color(0xFF9AA4AE);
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

ThemeData buildTheme([Color accent = NColors.yellow]) {
  final onAccent = accent.computeLuminance() > 0.4
      ? Colors.black
      : Colors.white;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: accent,
        onPrimary: onAccent,
        secondary: accent,
        surface: NColors.background,
        onSurface: NColors.text,
        surfaceContainerHighest: NColors.panel,
        error: NColors.danger,
      );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: NColors.background,
    canvasColor: NColors.background,
    dialogTheme: const DialogThemeData(backgroundColor: NColors.bar),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: NColors.bar),
    drawerTheme: const DrawerThemeData(backgroundColor: NColors.bar),
    appBarTheme: const AppBarTheme(
      backgroundColor: NColors.bar,
      foregroundColor: NColors.text,
      centerTitle: true,
      elevation: 0,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: NColors.panel,
      border: OutlineInputBorder(borderSide: BorderSide.none),
      hintStyle: TextStyle(color: NColors.textDim),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: NColors.bar,
      foregroundColor: accent,
      shape: const CircleBorder(),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    textSelectionTheme: TextSelectionThemeData(cursorColor: accent),
  );
}

extension AccentContext on BuildContext {
  Color get accent => Theme.of(this).colorScheme.primary;
}

/// Colour of links to other notes.
const linkColor = Color(0xFF90CAF9);
