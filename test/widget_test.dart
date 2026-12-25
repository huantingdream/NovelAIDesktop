import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';

void main() {
  testWidgets('Desktop shell navigates across all 5 workspaces cleanly', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = AppController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(NovelAiDesktopApp(controller: controller));

    expect(find.text('正向提示词编排'), findsOneWidget);
    expect(find.text('模型与画布参数'), findsOneWidget);

    // Open interactive guide dialog
    await tester.tap(find.byIcon(Icons.help_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.text('桌面端交互与快捷指南'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byIcon(Icons.close_rounded),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('词块与 AI'));
    await tester.pumpAndSettle();
    expect(controller.destination, AppDestination.workshop);
    expect(find.text('直放工坊'), findsOneWidget);

    await tester.tap(find.text('图片画廊'));
    await tester.pumpAndSettle();
    expect(controller.destination, AppDestination.gallery);
    expect(find.text('外部 PNG 读图导参'), findsOneWidget);

    await tester.tap(find.text('账号与用量'));
    await tester.pumpAndSettle();
    expect(controller.destination, AppDestination.account);
    expect(find.text('登录 NovelAI 账号'), findsOneWidget);

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(controller.destination, AppDestination.settings);
    expect(find.text('界面主题与语言'), findsOneWidget);
  });

  testWidgets('5 curated themes and Chinese/English switching work live', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = AppController();
    addTearDown(controller.dispose);
    controller.selectDestination(AppDestination.settings);

    await tester.pumpWidget(NovelAiDesktopApp(controller: controller));

    expect(controller.themePreset, AppThemePreset.obsidian);
    expect(controller.language, AppLanguage.zh);

    await tester.tap(find.text('Sakura 樱雾'));
    await tester.pumpAndSettle();
    expect(controller.themePreset, AppThemePreset.sakura);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(controller.language, AppLanguage.en);
    expect(find.text('Theme & Language'), findsOneWidget);
  });
}
