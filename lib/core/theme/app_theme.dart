import 'package:material_ui/material_ui.dart';

enum AppThemePreset {
  obsidian(
    zhLabel: 'Obsidian 曜黑',
    enLabel: 'Obsidian',
    zhDesc: 'Linear 风格极简深碳',
    enDesc: 'Linear-inspired crisp carbon dark',
    previewBg: Color(0xFF0C0D12),
    previewAccent: Color(0xFF7C8CFF),
  ),
  atelierGold(
    zhLabel: 'Atelier 靛金',
    enLabel: 'Atelier Gold',
    zhDesc: '深邃午夜与香槟暖金',
    enDesc: 'Midnight indigo & champagne gold',
    previewBg: Color(0xFF0E101A),
    previewAccent: Color(0xFFF0DC9C),
  ),
  porcelain(
    zhLabel: 'Porcelain 纸白',
    enLabel: 'Porcelain',
    zhDesc: '通透极简浅色工作台',
    enDesc: 'Clean alabaster light workspace',
    previewBg: Color(0xFFF6F7FA),
    previewAccent: Color(0xFF4F46E5),
  ),
  sakura(
    zhLabel: 'Sakura 樱雾',
    enLabel: 'Sakura Mist',
    zhDesc: '柔和微粉编辑室美学',
    enDesc: 'Soft editorial rose-ivory light',
    previewBg: Color(0xFFFAF5F7),
    previewAccent: Color(0xFFD95B84),
  ),
  matcha(
    zhLabel: 'Matcha 松烟',
    enLabel: 'Matcha Slate',
    zhDesc: '沉静护眼暗绿画室',
    enDesc: 'Calm slate-emerald dark studio',
    previewBg: Color(0xFF0D1412),
    previewAccent: Color(0xFF6CD6A8),
  );

  const AppThemePreset({
    required this.zhLabel,
    required this.enLabel,
    required this.zhDesc,
    required this.enDesc,
    required this.previewBg,
    required this.previewAccent,
  });

  final String zhLabel;
  final String enLabel;
  final String zhDesc;
  final String enDesc;
  final Color previewBg;
  final Color previewAccent;

  static AppThemePreset fromString(String? raw) {
    if (raw == 'indigoGold') return AppThemePreset.atelierGold;
    if (raw == 'materialDark') return AppThemePreset.obsidian;
    if (raw == 'softLight') return AppThemePreset.porcelain;
    return AppThemePreset.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => AppThemePreset.obsidian,
    );
  }
}

/// Semantic surface tokens for clean non-boxy modern desktop layering.
class StudioPalette extends ThemeExtension<StudioPalette> {
  const StudioPalette({
    required this.canvasBg,
    required this.sidebarBg,
    required this.panelBg,
    required this.elevatedBg,
    required this.inputBg,
    required this.hairline,
    required this.hoverBg,
    required this.accentSoft,
    required this.mutedText,
    required this.dotColor,
  });

  final Color canvasBg;
  final Color sidebarBg;
  final Color panelBg;
  final Color elevatedBg;
  final Color inputBg;
  final Color hairline;
  final Color hoverBg;
  final Color accentSoft;
  final Color mutedText;
  final Color dotColor;

  static StudioPalette of(BuildContext context) {
    return Theme.of(context).extension<StudioPalette>()!;
  }

  @override
  StudioPalette copyWith({
    Color? canvasBg,
    Color? sidebarBg,
    Color? panelBg,
    Color? elevatedBg,
    Color? inputBg,
    Color? hairline,
    Color? hoverBg,
    Color? accentSoft,
    Color? mutedText,
    Color? dotColor,
  }) {
    return StudioPalette(
      canvasBg: canvasBg ?? this.canvasBg,
      sidebarBg: sidebarBg ?? this.sidebarBg,
      panelBg: panelBg ?? this.panelBg,
      elevatedBg: elevatedBg ?? this.elevatedBg,
      inputBg: inputBg ?? this.inputBg,
      hairline: hairline ?? this.hairline,
      hoverBg: hoverBg ?? this.hoverBg,
      accentSoft: accentSoft ?? this.accentSoft,
      mutedText: mutedText ?? this.mutedText,
      dotColor: dotColor ?? this.dotColor,
    );
  }

  @override
  StudioPalette lerp(covariant ThemeExtension<StudioPalette>? other, double t) {
    if (other is! StudioPalette) return this;
    return StudioPalette(
      canvasBg: Color.lerp(canvasBg, other.canvasBg, t)!,
      sidebarBg: Color.lerp(sidebarBg, other.sidebarBg, t)!,
      panelBg: Color.lerp(panelBg, other.panelBg, t)!,
      elevatedBg: Color.lerp(elevatedBg, other.elevatedBg, t)!,
      inputBg: Color.lerp(inputBg, other.inputBg, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      hoverBg: Color.lerp(hoverBg, other.hoverBg, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      mutedText: Color.lerp(mutedText, other.mutedText, t)!,
      dotColor: Color.lerp(dotColor, other.dotColor, t)!,
    );
  }
}

abstract final class AppTheme {
  static ThemeData build(AppThemePreset preset) {
    return switch (preset) {
      AppThemePreset.obsidian => _build(
        brightness: Brightness.dark,
        primary: const Color(0xFF7C8CFF),
        onPrimary: const Color(0xFF0A0D1A),
        secondary: const Color(0xFF56C9A8),
        error: const Color(0xFFFF6B7A),
        palette: const StudioPalette(
          canvasBg: Color(0xFF0A0B0F),
          sidebarBg: Color(0xFF0E1016),
          panelBg: Color(0xFF12141C),
          elevatedBg: Color(0xFF191C26),
          inputBg: Color(0xFF0E1017),
          hairline: Color(0xFF232736),
          hoverBg: Color(0xFF1E2230),
          accentSoft: Color(0x267C8CFF),
          mutedText: Color(0xFF8B92A9),
          dotColor: Color(0xFF222635),
        ),
        onSurface: const Color(0xFFEDF0F7),
      ),
      AppThemePreset.atelierGold => _build(
        brightness: Brightness.dark,
        primary: const Color(0xFFF0DC9C),
        onPrimary: const Color(0xFF1A160B),
        secondary: const Color(0xFF939BFF),
        error: const Color(0xFFFF7A8A),
        palette: const StudioPalette(
          canvasBg: Color(0xFF0B0D16),
          sidebarBg: Color(0xFF101321),
          panelBg: Color(0xFF141829),
          elevatedBg: Color(0xFF1C2138),
          inputBg: Color(0xFF0F1220),
          hairline: Color(0xFF282E4A),
          hoverBg: Color(0xFF222842),
          accentSoft: Color(0x24F0DC9C),
          mutedText: Color(0xFF98A0C2),
          dotColor: Color(0xFF242A45),
        ),
        onSurface: const Color(0xFFF2F3FA),
      ),
      AppThemePreset.porcelain => _build(
        brightness: Brightness.light,
        primary: const Color(0xFF4F46E5),
        onPrimary: Colors.white,
        secondary: const Color(0xFF0D9488),
        error: const Color(0xFFDC2626),
        palette: const StudioPalette(
          canvasBg: Color(0xFFF3F4F8),
          sidebarBg: Color(0xFFF9FAFC),
          panelBg: Color(0xFFFFFFFF),
          elevatedBg: Color(0xFFF5F6FA),
          inputBg: Color(0xFFF7F8FB),
          hairline: Color(0xFFE5E7EF),
          hoverBg: Color(0xFFECEFF6),
          accentSoft: Color(0x1A4F46E5),
          mutedText: Color(0xFF6B7280),
          dotColor: Color(0xFFD8DCE8),
        ),
        onSurface: const Color(0xFF111827),
      ),
      AppThemePreset.sakura => _build(
        brightness: Brightness.light,
        primary: const Color(0xFFD65480),
        onPrimary: Colors.white,
        secondary: const Color(0xFF7B6CE0),
        error: const Color(0xFFDC2626),
        palette: const StudioPalette(
          canvasBg: Color(0xFFF8F2F4),
          sidebarBg: Color(0xFFFDF8FA),
          panelBg: Color(0xFFFFFFFF),
          elevatedBg: Color(0xFFFCF4F7),
          inputBg: Color(0xFFFAF3F6),
          hairline: Color(0xFFEFDCE3),
          hoverBg: Color(0xFFF7E8EE),
          accentSoft: Color(0x1AD65480),
          mutedText: Color(0xFF836874),
          dotColor: Color(0xFFE8CFD8),
        ),
        onSurface: const Color(0xFF23181D),
      ),
      AppThemePreset.matcha => _build(
        brightness: Brightness.dark,
        primary: const Color(0xFF6CD6A8),
        onPrimary: const Color(0xFF0A1A13),
        secondary: const Color(0xFFE9C97E),
        error: const Color(0xFFFF7A85),
        palette: const StudioPalette(
          canvasBg: Color(0xFF0A100E),
          sidebarBg: Color(0xFF0F1714),
          panelBg: Color(0xFF131D19),
          elevatedBg: Color(0xFF1A2823),
          inputBg: Color(0xFF0E1613),
          hairline: Color(0xFF23362F),
          hoverBg: Color(0xFF1E302A),
          accentSoft: Color(0x246CD6A8),
          mutedText: Color(0xFF8CA79C),
          dotColor: Color(0xFF21342D),
        ),
        onSurface: const Color(0xFFEBF5F0),
      ),
    };
  }

  static ThemeData _build({
    required Brightness brightness,
    required Color primary,
    required Color onPrimary,
    required Color secondary,
    required Color error,
    required StudioPalette palette,
    required Color onSurface,
  }) {
    final isDark = brightness == Brightness.dark;
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: palette.accentSoft,
      onPrimaryContainer: primary,
      secondary: secondary,
      onSecondary: isDark ? const Color(0xFF0A1412) : Colors.white,
      secondaryContainer: secondary.withValues(alpha: isDark ? 0.18 : 0.14),
      onSecondaryContainer: isDark ? secondary : onSurface,
      tertiary: secondary,
      onTertiary: onPrimary,
      error: error,
      onError: Colors.white,
      errorContainer: error.withValues(alpha: 0.16),
      onErrorContainer: error,
      surface: palette.canvasBg,
      surfaceContainerLowest: palette.inputBg,
      surfaceContainerLow: palette.panelBg,
      surfaceContainer: palette.panelBg,
      surfaceContainerHigh: palette.elevatedBg,
      surfaceContainerHighest: palette.hoverBg,
      onSurface: onSurface,
      onSurfaceVariant: palette.mutedText,
      outline: palette.hairline,
      outlineVariant: palette.hairline,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      extensions: [palette],
      visualDensity: VisualDensity.compact,
      scaffoldBackgroundColor: palette.canvasBg,
      splashFactory: NoSplash.splashFactory,
      hoverColor: palette.hoverBg.withValues(alpha: 0.6),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: palette.panelBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.hairline, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.inputBg,
        isDense: true,
        labelStyle: TextStyle(fontSize: 12, color: palette.mutedText),
        hintStyle: TextStyle(
          fontSize: 12.5,
          color: palette.mutedText.withValues(alpha: 0.7),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: palette.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: palette.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: primary, width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      ),
      dividerTheme: DividerThemeData(
        color: palette.hairline,
        thickness: 1,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: palette.hairline),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.elevatedBg,
        selectedColor: palette.accentSoft,
        checkmarkColor: primary,
        labelStyle: TextStyle(fontSize: 12, color: onSurface),
        side: BorderSide(color: palette.hairline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
        activeTrackColor: primary,
        inactiveTrackColor: palette.hairline,
        thumbColor: primary,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.panelBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.hairline),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? const Color(0xFF222638)
            : const Color(0xFF1F2430),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 12.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
