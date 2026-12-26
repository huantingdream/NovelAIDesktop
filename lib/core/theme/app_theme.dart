import 'package:material_ui/material_ui.dart';

import '../models/story_models.dart';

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

abstract final class StudioFonts {
  static const String ui = 'Inter';
  static const String mono = 'JetBrainsMono';
  static const List<String> cjkFallback = [
    'PingFang SC',
    'Hiragino Sans GB',
    'Heiti SC',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'sans-serif',
  ];

  static const List<String> cjkSerifFallback = [
    'Songti SC',
    'STSong',
    'SimSun',
    'Noto Serif CJK SC',
    'Noto Serif SC',
    'Georgia',
    'serif',
  ];

  static TextStyle monoStyle({
    double size = 12,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double height = 1.45,
  }) {
    return TextStyle(
      fontFamily: mono,
      fontFamilyFallback: cjkFallback,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  /// CJK-friendly reading/editing prose style that avoids Inter/CJK baseline
  /// and punctuation clashes in long-form Chinese & bilingual writing.
  static TextStyle storyStyle({
    required StoryFontPreset preset,
    double size = 16.0,
    double height = 1.85,
    FontWeight weight = FontWeight.w400,
    FontStyle fontStyle = FontStyle.normal,
    Color? color,
    double? letterSpacing,
  }) {
    return switch (preset) {
      StoryFontPreset.systemSans => TextStyle(
        fontFamily: 'PingFang SC',
        fontFamilyFallback: const [
          'Hiragino Sans GB',
          'Microsoft YaHei UI',
          'Microsoft YaHei',
          'Noto Sans CJK SC',
          'Noto Sans SC',
          ui,
          'sans-serif',
        ],
        fontSize: size,
        height: height,
        fontWeight: weight,
        fontStyle: fontStyle,
        color: color,
        letterSpacing: letterSpacing ?? 0.15,
      ),
      StoryFontPreset.bookSerif => TextStyle(
        fontFamily: 'Songti SC',
        fontFamilyFallback: const [
          'STSong',
          'SimSun',
          'Noto Serif CJK SC',
          'Noto Serif SC',
          'Georgia',
          ...cjkFallback,
        ],
        fontSize: size,
        height: height,
        fontWeight: weight,
        fontStyle: fontStyle,
        color: color,
        letterSpacing: letterSpacing ?? 0.2,
      ),
      StoryFontPreset.modernInter => TextStyle(
        fontFamily: ui,
        fontFamilyFallback: cjkFallback,
        fontSize: size,
        height: height,
        fontWeight: weight,
        fontStyle: fontStyle,
        color: color,
        letterSpacing: letterSpacing ?? 0.1,
      ),
    };
  }

  static StrutStyle storyStrut({
    required StoryFontPreset preset,
    double size = 16.0,
    double height = 1.85,
  }) {
    final s = storyStyle(preset: preset, size: size, height: height);
    return StrutStyle(
      fontFamily: s.fontFamily,
      fontFamilyFallback: s.fontFamilyFallback,
      fontSize: size,
      height: height,
      leadingDistribution: TextLeadingDistribution.even,
    );
  }
}

/// Semantic surface tokens for refined modern desktop layering.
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
  static final Map<AppThemePreset, ThemeData> _cache = {};

  static ThemeData build(AppThemePreset preset) {
    return _cache.putIfAbsent(preset, () => _buildPreset(preset));
  }

  static ThemeData _buildPreset(AppThemePreset preset) {
    return switch (preset) {
      AppThemePreset.obsidian => _build(
        brightness: Brightness.dark,
        primary: const Color(0xFF7C8CFF),
        onPrimary: const Color(0xFF0A0D1A),
        secondary: const Color(0xFF56C9A8),
        error: const Color(0xFFFF6B7A),
        palette: const StudioPalette(
          canvasBg: Color(0xFF090A0E),
          sidebarBg: Color(0xFF0D0F14),
          panelBg: Color(0xFF11131A),
          elevatedBg: Color(0xFF171A23),
          inputBg: Color(0xFF0D0F15),
          hairline: Color(0xFF212533),
          hoverBg: Color(0xFF1D212E),
          accentSoft: Color(0x227C8CFF),
          mutedText: Color(0xFF838BA3),
          dotColor: Color(0xFF1E2230),
        ),
        onSurface: const Color(0xFFE9ECF5),
      ),
      AppThemePreset.atelierGold => _build(
        brightness: Brightness.dark,
        primary: const Color(0xFFF0DC9C),
        onPrimary: const Color(0xFF1A160B),
        secondary: const Color(0xFF939BFF),
        error: const Color(0xFFFF7A8A),
        palette: const StudioPalette(
          canvasBg: Color(0xFF0A0C14),
          sidebarBg: Color(0xFF0F121F),
          panelBg: Color(0xFF131727),
          elevatedBg: Color(0xFF1B2036),
          inputBg: Color(0xFF0E111E),
          hairline: Color(0xFF262C46),
          hoverBg: Color(0xFF202640),
          accentSoft: Color(0x20F0DC9C),
          mutedText: Color(0xFF939BBD),
          dotColor: Color(0xFF222842),
        ),
        onSurface: const Color(0xFFF0F2FA),
      ),
      AppThemePreset.porcelain => _build(
        brightness: Brightness.light,
        primary: const Color(0xFF4F46E5),
        onPrimary: Colors.white,
        secondary: const Color(0xFF0D9488),
        error: const Color(0xFFDC2626),
        palette: const StudioPalette(
          canvasBg: Color(0xFFF2F4F8),
          sidebarBg: Color(0xFFF8F9FC),
          panelBg: Color(0xFFFFFFFF),
          elevatedBg: Color(0xFFF5F6FA),
          inputBg: Color(0xFFF7F8FB),
          hairline: Color(0xFFE4E7EF),
          hoverBg: Color(0xFFEBEEF5),
          accentSoft: Color(0x164F46E5),
          mutedText: Color(0xFF6B7280),
          dotColor: Color(0xFFD6DBE6),
        ),
        onSurface: const Color(0xFF141824),
      ),
      AppThemePreset.sakura => _build(
        brightness: Brightness.light,
        primary: const Color(0xFFD65480),
        onPrimary: Colors.white,
        secondary: const Color(0xFF7B6CE0),
        error: const Color(0xFFDC2626),
        palette: const StudioPalette(
          canvasBg: Color(0xFFF7F1F3),
          sidebarBg: Color(0xFFFCF7F9),
          panelBg: Color(0xFFFFFFFF),
          elevatedBg: Color(0xFFFBF3F6),
          inputBg: Color(0xFFFAF2F5),
          hairline: Color(0xFFEEDBE2),
          hoverBg: Color(0xFFF5E6EC),
          accentSoft: Color(0x16D65480),
          mutedText: Color(0xFF836874),
          dotColor: Color(0xFFE7CDD6),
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
          canvasBg: Color(0xFF090F0D),
          sidebarBg: Color(0xFF0E1613),
          panelBg: Color(0xFF121C18),
          elevatedBg: Color(0xFF192621),
          inputBg: Color(0xFF0D1512),
          hairline: Color(0xFF21332C),
          hoverBg: Color(0xFF1D2E28),
          accentSoft: Color(0x206CD6A8),
          mutedText: Color(0xFF88A398),
          dotColor: Color(0xFF1E3029),
        ),
        onSurface: const Color(0xFFEAF4EF),
      ),
    };
  }

  /// Refined compact desktop typography scale (matching Linear / Figma / macOS).
  static TextTheme _desktopTextTheme(Color fg, Color muted) {
    TextStyle s(
      double size, {
      FontWeight weight = FontWeight.w400,
      Color? color,
      double? height,
      double? letterSpacing,
    }) {
      return TextStyle(
        fontFamily: StudioFonts.ui,
        fontFamilyFallback: StudioFonts.cjkFallback,
        fontSize: size,
        fontWeight: weight,
        color: color ?? fg,
        height: height,
        letterSpacing: letterSpacing,
      );
    }

    return TextTheme(
      headlineMedium: s(19, weight: FontWeight.w700, letterSpacing: -0.3),
      headlineSmall: s(17, weight: FontWeight.w700, letterSpacing: -0.25),
      titleLarge: s(15, weight: FontWeight.w700, letterSpacing: -0.2),
      titleMedium: s(13.5, weight: FontWeight.w600, letterSpacing: -0.15),
      titleSmall: s(12.5, weight: FontWeight.w600, letterSpacing: -0.1),
      bodyLarge: s(13, weight: FontWeight.w400, height: 1.45),
      bodyMedium: s(12.5, weight: FontWeight.w400, height: 1.45),
      bodySmall: s(11.5, weight: FontWeight.w400, color: muted, height: 1.4),
      labelLarge: s(12, weight: FontWeight.w600),
      labelMedium: s(11.5, weight: FontWeight.w500),
      labelSmall: s(10.5, weight: FontWeight.w500, color: muted),
    );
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
      secondaryContainer: secondary.withValues(alpha: isDark ? 0.16 : 0.12),
      onSecondaryContainer: isDark ? secondary : onSurface,
      tertiary: secondary,
      onTertiary: onPrimary,
      error: error,
      onError: Colors.white,
      errorContainer: error.withValues(alpha: 0.14),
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

    final textTheme = _desktopTextTheme(onSurface, palette.mutedText);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: StudioFonts.ui,
      fontFamilyFallback: StudioFonts.cjkFallback,
      textTheme: textTheme,
      colorScheme: colorScheme,
      extensions: [palette],
      visualDensity: VisualDensity.compact,
      scaffoldBackgroundColor: palette.canvasBg,
      splashFactory: NoSplash.splashFactory,
      hoverColor: palette.hoverBg.withValues(alpha: 0.55),
      highlightColor: palette.hoverBg.withValues(alpha: 0.7),
      focusColor: palette.hoverBg.withValues(alpha: 0.45),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return palette.hoverBg;
            }
            if (states.contains(WidgetState.hovered)) {
              return palette.hoverBg.withValues(alpha: 0.65);
            }
            return palette.hoverBg.withValues(alpha: 0.0);
          }),
          animationDuration: Duration.zero,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: palette.panelBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: palette.hairline, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.inputBg,
        isDense: true,
        labelStyle: TextStyle(fontSize: 11, color: palette.mutedText),
        hintStyle: TextStyle(
          fontSize: 11.5,
          color: palette.mutedText.withValues(alpha: 0.65),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: palette.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: palette.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: primary, width: 1.25),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      dividerTheme: DividerThemeData(
        color: palette.hairline,
        thickness: 1,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          textStyle: textTheme.labelLarge,
          minimumSize: const Size(0, 32),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          textStyle: textTheme.labelMedium,
          minimumSize: const Size(0, 30),
          side: BorderSide(color: palette.hairline),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          textStyle: textTheme.labelMedium,
          minimumSize: const Size(0, 28),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.elevatedBg,
        selectedColor: palette.accentSoft,
        checkmarkColor: primary,
        labelStyle: textTheme.labelSmall?.copyWith(color: onSurface),
        side: BorderSide(color: palette.hairline),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 2.5,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
        activeTrackColor: primary,
        inactiveTrackColor: palette.hairline,
        thumbColor: primary,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 350),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        textStyle: const TextStyle(
          fontFamily: StudioFonts.ui,
          fontFamilyFallback: StudioFonts.cjkFallback,
          fontSize: 11,
          color: Colors.white,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFF1C202E),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF2E344B)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.panelBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: palette.hairline),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        actionOverflowThreshold: 0.45,
        actionTextColor: const Color(0xFFBED1FF),
        elevation: 5,
        backgroundColor: isDark
            ? const Color(0xFF1E2233)
            : const Color(0xFF1A1E2B),
        contentTextStyle: const TextStyle(
          fontFamily: StudioFonts.ui,
          fontFamilyFallback: StudioFonts.cjkFallback,
          color: Colors.white,
          fontSize: 12,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0x24FFFFFF)),
        ),
      ),
    );
  }
}
