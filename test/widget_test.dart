import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/character_prompts_panel.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';
import 'package:novel_ai_desktop/shared/widgets/tier_badge.dart';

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
      final characterSnippet = find.descendant(
        of: find.byType(StudioLibraryPanel),
        matching: find.text('银发女仆'),
      );
      await tester.tap(characterSnippet);
      await tester.pumpAndSettle();
      expect(find.byType(CharacterPromptsPanel), findsOneWidget);
      expect(controller.config.characters, isNotEmpty);
      expect(
        controller.config.characters.first.prompt,
        contains('maid outfit'),
      );
      expect(controller.characterPromptBlocks(0), hasLength(1));
      expect(controller.characterPromptBlocks(0).first.title, '银发女仆');

      // Clicking "+ 新角色" in the prominent Character Target strip immediately
      // creates & activates Role #2 with non-overlapping 2D coordinates!
      await tester.tap(find.text('+ 新角色'));
      await tester.pumpAndSettle();
      expect(controller.config.characters, hasLength(2));
      expect(controller.activeCharacterIndex, 1);
      expect(controller.config.characters[0].x, 30.0);
      expect(controller.config.characters[1].x, 70.0);

      await tester.tap(characterSnippet);
      await tester.pumpAndSettle();
      expect(controller.config.characters[1].prompt, contains('maid outfit'));

      // Clicking "#1" pill switches active target back to Role #1
      await tester.tap(find.text('#1'));
      await tester.pumpAndSettle();
      expect(controller.activeCharacterIndex, 0);

      // Switch Left Library tabs inside Studio: AI -> Presets -> Snippets
      await tester.tap(find.text('AI 转换'));
      await tester.pumpAndSettle();
      expect(controller.libraryTabIndex, 1);

      await tester.tap(find.text('预设'));
      await tester.pumpAndSettle();
      expect(controller.libraryTabIndex, 2);

      // The desktop editors are visible together and collapse independently.
      expect(find.text('整理去重'), findsOneWidget);
      expect(find.text('添加角色'), findsOneWidget);
      await tester.ensureVisible(find.text('负面词'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('负面词'));
      await tester.pumpAndSettle();
      expect(find.text('整理去重'), findsNothing);
      expect(find.text('添加角色'), findsOneWidget);
      await tester.ensureVisible(find.text('多角色'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('多角色'));
      await tester.pumpAndSettle();
      expect(find.text('添加角色'), findsNothing);
      expect(find.text('正向提示词'), findsOneWidget);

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

  testWidgets('4-tier membership visuals render distinct styles and perks', (
    WidgetTester tester,
  ) async {
    const opusSub = AccountSubscription(
      tier: SubscriptionTier.opus,
      active: true,
      fixedAnlas: 10000,
      purchasedAnlas: 500,
    );
    const scrollSub = AccountSubscription(
      tier: SubscriptionTier.scroll,
      active: true,
      fixedAnlas: 1000,
      purchasedAnlas: 0,
    );
    const tabletSub = AccountSubscription(
      tier: SubscriptionTier.tablet,
      active: true,
      fixedAnlas: 1000,
      purchasedAnlas: 0,
    );
    const expiredOpus = AccountSubscription(
      tier: SubscriptionTier.opus,
      active: false,
      fixedAnlas: 0,
      purchasedAnlas: 120,
    );

    final opusStyle = TierVisualStyle.of(
      SubscriptionTier.opus,
      active: true,
      isDark: true,
    );
    final paperFallback = TierVisualStyle.of(
      SubscriptionTier.opus,
      active: false,
      isDark: true,
    );
    expect(opusStyle.prestigious, isTrue);
    expect(opusStyle.zhTitle, 'Opus 尊享会员');
    expect(paperFallback.prestigious, isFalse);
    expect(paperFallback.zhTitle, 'Paper 免费版');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                TopBarAccountCapsule(
                  isLoggedIn: true,
                  subscription: opusSub,
                  zh: true,
                  onTap: () {},
                ),
                const MembershipTierCard(
                  subscription: opusSub,
                  expiresHint: '有效期至 2027-01-01',
                  zh: true,
                ),
                const MembershipTierCard(
                  subscription: scrollSub,
                  expiresHint: '有效期至 2027-01-01',
                  zh: true,
                ),
                const MembershipTierCard(
                  subscription: tabletSub,
                  expiresHint: '有效期至 2027-01-01',
                  zh: true,
                ),
                const MembershipTierCard(
                  subscription: expiredOpus,
                  expiresHint: '已到期',
                  zh: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('Opus ★ · 10500 Anlas'), findsOneWidget);
    expect(find.text('Opus 尊享会员'), findsOneWidget);
    expect(find.text('旗舰尊享'), findsOneWidget);
    expect(find.text('V4.5及以下无限免费'), findsOneWidget);
    expect(find.text('V5 享自动恢复免费额度'), findsOneWidget);
    expect(find.text('Scroll 高级会员'), findsOneWidget);
    expect(find.text('Tablet 进阶会员'), findsOneWidget);
    expect(find.text('Paper 免费版'), findsOneWidget);
  });

  test('Custom snippet reordering persists deterministic sortOrder', () {
    final controller = AppController();
    addTearDown(controller.dispose);
    controller.upsertSnippet(
      const Snippet(
        id: 'a',
        name: 'A',
        category: '画风',
        target: SnippetTarget.positive,
        content: 'tag_a',
        updatedAt: 100,
      ),
    );
    controller.upsertSnippet(
      const Snippet(
        id: 'b',
        name: 'B',
        category: '画风',
        target: SnippetTarget.positive,
        content: 'tag_b',
        updatedAt: 200,
      ),
    );
    controller.upsertSnippet(
      const Snippet(
        id: 'c',
        name: 'C',
        category: '画风',
        target: SnippetTarget.positive,
        content: 'tag_c',
        updatedAt: 300,
      ),
    );

    final before = List<Snippet>.from(controller.snippetTree.roots)
      ..sort(Snippet.compareCustomOrder);
    expect(before.map((e) => e.id).toList(), ['c', 'b', 'a']);

    // Move 'a' (index 2) to top (index 0)
    controller.reorderSnippets(['c', 'b', 'a'], 2, 0);
    final after = List<Snippet>.from(controller.snippetTree.roots)
      ..sort(Snippet.compareCustomOrder);
    expect(after.map((e) => e.id).toList(), ['a', 'c', 'b']);

    // JSON roundtrip preserves sortOrder
    final decoded = Snippet.fromJson(after.first.toJson());
    expect(decoded.sortOrder, 0);

    // User-defined order starts immediately after the pinned category.
    final initialCats = controller.categories.map((e) => e.name).toList();
    expect(initialCats.length, greaterThanOrEqualTo(3));
    expect(initialCats.first, '角色词');
    controller.reorderCategories(0, 2);
    expect(controller.categories.map((e) => e.name), initialCats);
    controller.reorderCategories(2, 0);
    final reorderedCats = controller.categories.map((e) => e.name).toList();
    expect(reorderedCats, [
      '角色词',
      initialCats[2],
      initialCats[1],
      ...initialCats.skip(3),
    ]);
    expect(controller.defaultSnippetCategoryName, initialCats[2]);
  });
}
