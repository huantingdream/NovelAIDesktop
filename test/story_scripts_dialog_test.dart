import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/story_script.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_scripts_dialog.dart';

class _Local extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

void main() {
  Future<void> open(WidgetTester tester, AppController c) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = DesktopPlatform.isMobile
        ? const Size(320, 620)
        : const Size(1160, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => showStoryScripts(ctx, c),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Create disabled, review permissions, enable, change scope and delete',
    (tester) async {
      final c = AppController(storage: _Local());
      addTearDown(c.dispose);
      if (!DesktopPlatform.isMobile) c.setLanguage(AppLanguage.en);
      final t = c.strings.t;
      await open(tester, c);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Finder key(String id) => find.byKey(ValueKey(id));

      await tap(key('script-create'));
      await tap(key('script-save'));
      final added = c.storyScripts.single;
      expect(added.enabled, isFalse);
      expect(added.storyId, c.activeStory.id);
      expect(added.source, contains("api.v1.hooks.register('onResponse'"));
      final toggle = key('script-enabled-${added.id}');
      await tap(toggle);
      expect(
        find.textContaining(t('读取故事正文', 'read story text')),
        findsOneWidget,
      );
      expect(c.storyScripts.single.enabled, isFalse);
      await tap(find.text(t('取消', 'Cancel')));
      expect(c.storyScripts.single.enabled, isFalse);
      await tap(toggle);
      await tap(key('script-confirm'));
      expect(c.storyScripts.single.enabled, isTrue);
      await tap(find.byTooltip(t('查看与编辑', 'Review and edit')));
      await tester.enterText(key('script-name'), 'All chapters');
      await tap(key('script-scope'));
      await tap(find.text(t('全部故事', 'All stories')).last);
      await tap(key('script-save'));
      final changed = c.storyScripts.single;
      expect(changed.name, 'All chapters');
      expect(changed.storyId, isNull);
      expect(changed.enabled, isFalse);
      expect(changed.id, added.id);
      await tap(find.byTooltip(t('删除脚本', 'Delete script')));
      expect(c.storyScripts, isNotEmpty);
      await tap(key('script-confirm'));
      expect(c.storyScripts, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('A global script cannot exceed the per-story active limit', (
    tester,
  ) async {
    final c = AppController(storage: _Local());
    addTearDown(c.dispose);
    c.saveStoryScript(
      const StoryScript(id: 'pending', name: 'next', source: 'const local=2;'),
    );
    for (var i = 0; i < StoryScript.maxActive; i++) {
      final script = StoryScript(
        id: 'local-$i',
        name: 'Active $i',
        source: 'const local=1;',
        storyId: c.activeStory.id,
      );
      c.saveStoryScript(script);
      c.saveStoryScript(script.copyWith(enabled: true));
    }
    await open(tester, c);
    final toggle = find.byKey(const ValueKey('script-enabled-pending'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(c.storyScripts.first.enabled, isFalse);
    expect(find.textContaining('每篇故事最多同时启用'), findsOneWidget);
    expect(find.byKey(const ValueKey('script-confirm')), findsNothing);
  });

  testWidgets(
    'Manager disables adding and importing at the local script limit',
    (tester) async {
      final c = AppController(storage: _Local());
      addTearDown(c.dispose);
      for (var i = 0; i < StoryScript.maxScripts; i++) {
        c.saveStoryScript(
          StoryScript(id: 'id$i', name: 'test-$i', source: 'const local=1;'),
        );
      }
      await open(tester, c);
      for (final id in ['script-create', 'script-import']) {
        expect(
          tester.widget<ButtonStyleButton>(find.byKey(ValueKey(id))).onPressed,
          isNull,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );
}
