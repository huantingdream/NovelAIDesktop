import 'package:material_ui/material_ui.dart';

enum AppThemePreset {
  indigoGold('NovelAI 靛金', 'Indigo Gold'),
  materialDark('Material 暗色', 'Material Dark'),
  softLight('柔和浅色', 'Soft Light');

  const AppThemePreset(this.zhLabel, this.enLabel);
  final String zhLabel;
  final String enLabel;

  static AppThemePreset fromString(String? raw) {
    return AppThemePreset.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => AppThemePreset.indigoGold,
    );
  }
}

abstract final class AppTheme {
  static ThemeData build(AppThemePreset preset) {
    return switch (preset) {
      AppThemePreset.indigoGold => _indigoGold(),
      AppThemePreset.materialDark => _materialDark(),
      AppThemePreset.softLight => _softLight(),
    };
  }

  static ThemeData _indigoGold() {
    const bg = Color(0xFF0E101B);
    const surface = Color(0xFF151829);
    const surfaceHigh = Color(0xFF1E2238);
    const gold = Color(0xFFF5F3C2);
    const indigo = Color(0xFF8C8FFF);
    const outline = Color(0xFF2C314E);

    final colorScheme = const ColorScheme.dark(
      primary: gold,
      onPrimary: Color(0xFF1A1B26),
      primaryContainer: Color(0xFF333659),
      onPrimaryContainer: gold,
      secondary: indigo,
      onSecondary: Color(0xFF101325),
      secondaryContainer: Color(0xFF272C4B),
      onSecondaryContainer: Color(0xFFE0E2FF),
      tertiary: Color(0xFF6DD5C3),
      surface: bg,
      surfaceContainerLowest: Color(0xFF0A0C15),
      surfaceContainerLow: surface,
      surfaceContainer: Color(0xFF191D30),
      surfaceContainerHigh: surfaceHigh,
      surfaceContainerHighest: Color(0xFF252A44),
      onSurface: Color(0xFFECEEF8),
      onSurfaceVariant: Color(0xFFA2A8C7),
      outline: Color(0xFF42486E),
      outlineVariant: outline,
      error: Color(0xFFFF7B88),
    );
    return _base(colorScheme);
  }

  static ThemeData _materialDark() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF6C6EF5),
      brightness: Brightness.dark,
    );
    return _base(colorScheme);
  }

  static ThemeData _softLight() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF5658DD),
      brightness: Brightness.light,
    );
    return _base(colorScheme);
  }

  static ThemeData _base(ColorScheme colorScheme) {
    return ThemeData(
      useMaterial3: true,
      brightness: colorScheme.brightness,
      colorScheme: colorScheme,
      visualDensity: VisualDensity.compact,
      scaffoldBackgroundColor: colorScheme.surface,
      cardTheme: CardThemeData(
        elevation: 0,
        color: colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerLowest,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colorScheme.surfaceContainerLowest,
        indicatorColor: colorScheme.secondaryContainer,
        selectedIconTheme: IconThemeData(
          color: colorScheme.onSecondaryContainer,
        ),
        unselectedIconTheme: IconThemeData(color: colorScheme.onSurfaceVariant),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
