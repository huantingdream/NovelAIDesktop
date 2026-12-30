import 'package:material_ui/material_ui.dart';

import '../core/constants/app_constants.dart';
import '../core/l10n/app_strings.dart';
import '../core/theme/app_theme.dart';
import '../features/shell/desktop_shell.dart';
import 'app_controller.dart';

class NovelAiDesktopApp extends StatelessWidget {
  const NovelAiDesktopApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<(AppLanguage, AppThemePreset)>(
      valueListenable: controller.appAppearance,
      child: DesktopShell(controller: controller),
      builder: (context, appearance, home) {
        final (language, preset) = appearance;
        return MaterialApp(
          title: AppConstants.appName,
          debugShowCheckedModeBanner: false,
          locale: language == AppLanguage.zh
              ? const Locale('zh', 'CN')
              : const Locale('en', 'US'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: AppTheme.build(preset),
          themeAnimationDuration: const Duration(milliseconds: 240),
          themeAnimationCurve: Curves.easeOutCubic,
          home: home,
        );
      },
    );
  }
}
