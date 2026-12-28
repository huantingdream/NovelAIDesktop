import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/shared/widgets/feature_guide_dialog.dart';
import 'package:novel_ai_desktop/shared/widgets/interactive_guide_dialog.dart';

class _Local extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

void main() {
  Future<void> open(WidgetTester tester, Size size, Widget home) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(body: home),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-feature-guide')));
    await tester.pumpAndSettle();
    expect(find.byType(FeatureGuideDialog), findsOneWidget);
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(
      find.byKey(const ValueKey('feature-guide-search')),
      query,
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Guide opens directly from settings and uses the platform shortcuts',
    (tester) async {
      final controller = AppController(storage: _Local())
        ..setLanguage(AppLanguage.en);
      addTearDown(controller.dispose);
      await open(
        tester,
        const Size(1440, 900),
        SettingsPage(controller: controller),
      );
      expect(find.text('Generate your first image'), findsOneWidget);
      await search(tester, '生图启动默认项');
      expect(
        find.descendant(
          of: find.byType(FeatureGuideDialog),
          matching: find.text('Image generation defaults'),
        ),
        findsOneWidget,
      );
      await search(tester, '窗口 托盘');
      expect(find.text('Window position, tray and quitting'), findsOneWidget);
      final keys = find.byKey(const ValueKey('guide-keys'));
      // The final section can be outside the list's build cache when
      // another platform initialized the test theme first.
      await tester.scrollUntilVisible(
        keys,
        160,
        scrollable: find
            .ancestor(
              of: find.byKey(const ValueKey('guide-start')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(keys);
      await tester.pumpAndSettle();
      expect(
        find.text('${DesktopPlatform.primaryModifierLabel} + Enter'),
        findsOneWidget,
      );
      expect(find.text('Window position, tray and quitting'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'Narrow guide searches across languages and preserves the quick tour',
    (tester) async {
      await open(
        tester,
        const Size(320, 700),
        const InteractiveGuideDialog(zh: true),
      );
      expect(find.text('第一次生成图片'), findsOneWidget);
      await search(tester, 'naiv4vibebundle');
      expect(find.text('复用 Vibe 文件'), findsOneWidget);
      await search(tester, 'inpainting focus');
      expect(find.text('局部重绘与聚焦'), findsOneWidget);
      await search(tester, 'unknown_guide_topic');
      expect(find.text('没有找到相关说明，请换个关键词。'), findsOneWidget);
      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text('第一次生成图片'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('feature-guide-sections')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('图片工具').last);
      await tester.pumpAndSettle();
      expect(find.text('打开工具与选择原图'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(FeatureGuideDialog),
          matching: find.byIcon(Icons.close_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FeatureGuideDialog), findsNothing);
      expect(find.text('移动端使用与操作指南'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('Search stays available with limited keyboard space', (
    tester,
  ) async {
    await open(
      tester,
      const Size(568, 210),
      const Center(child: FeatureGuideButton(zh: false)),
    );
    await search(tester, 'outpainting');
    expect(find.text('Outpainting'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
