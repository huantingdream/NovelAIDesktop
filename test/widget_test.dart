import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';

void main() {
  testWidgets(
    'Single-screen Studio integrates Library (Snippets/AI/Presets), Canvas, Prompt Dock & Inspector, and navigates 4 tabs',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = AppController();
      addTearDown(controller.dispose);
      controller.upsertSnippet(
        const Snippet(
          id: 's1',
          name: '赛璐璐光影',
          category: '画风',
          target: SnippetTarget.positive,
          content: 'cel shading, volumetric light',
        ),
      );
      controller.upsertSnippet(
        const Snippet(
          id: 's-char',
          name: '银发女仆',
          category: '角色词',
          target: SnippetTarget.character,
          content: '1girl, silver hair, maid outfit',
        ),
      );

      await tester.pumpWidget(NovelAiDesktopApp(controller: controller));

      // Verify Studio 3-column layout is live on first screen
      expect(find.text('创作画布就绪'), findsOneWidget);
      expect(find.text('正向提示词'), findsOneWidget);
      expect(find.text('生图参数'), findsOneWidget);
      expect(find.text('赛璐璐光影'), findsOneWidget);

      // Single-click positive snippet routes to Positive Prompt
      await tester.tap(find.text('赛璐璐光影'));
      await tester.pumpAndSettle();
      expect(controller.config.prompt, contains('cel shading'));

      // Single-click character snippet respects SnippetTarget.character -> Characters
      // and creates a dedicated titled Character PromptBlock!
      await tester.tap(find.text('银发女仆'));
      await tester.pumpAndSettle();
      expect(controller.config.characters, isNotEmpty);
      expect(
        controller.config.characters.first.prompt,
        contains('maid outfit'),
      );
      expect(controller.characterPromptBlocks(0), hasLength(1));
      expect(controller.characterPromptBlocks(0).first.title, '银发女仆');

      // Switch Left Library tabs inside Studio: AI -> Presets -> Snippets
      await tester.tap(find.text('AI 转换'));
      await tester.pumpAndSettle();
      expect(controller.libraryTabIndex, 1);

      await tester.tap(find.text('预设'));
      await tester.pumpAndSettle();
      expect(controller.libraryTabIndex, 2);

      // Switch Bottom Prompt Dock tabs: Negative -> Characters
      await tester.tap(find.text('负面词'));
      await tester.pumpAndSettle();
      expect(find.text('整理去重'), findsOneWidget);

      await tester.tap(find.text('多角色'));
      await tester.pumpAndSettle();
      expect(find.text('添加角色'), findsOneWidget);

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

      // Navigate across all 5 top-level destinations
      await tester.tap(find.text('词库'));
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.library);
      expect(find.text('分类与子分组'), findsOneWidget);

      await tester.tap(find.text('画廊'));
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.gallery);
      expect(find.text('外部 PNG 读图导参'), findsOneWidget);

      await tester.tap(find.text('用量'));
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.account);
      expect(find.text('登录 NovelAI 账号'), findsOneWidget);

      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.settings);
      expect(find.text('界面主题与语言'), findsOneWidget);
    },
  );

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
