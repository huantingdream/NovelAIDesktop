import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';

import 'package:novel_ai_desktop/features/story/story_studio_page.dart';

class _Memory extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });

  testWidgets(
    'Set a custom chapter target, mark a volume finale and open the next volume in one undoable step',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = DesktopPlatform.isMobile
          ? const Size(390, 844)
          : const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final c = AppController(storage: _Memory());
      addTearDown(c.dispose);
      if (DesktopPlatform.isMacOS || DesktopPlatform.isIOS) {
        c.setLanguage(AppLanguage.en);
      }
      final t = c.strings.t;
      const chapter = StoryChapter(
        id: 'port',
        title: '港口',
        volumeId: 'v1',
        text: '雾里的灯忽然亮了，守塔人却还在她身边。',
      );
      c.importStoryBook(
        '海潮',
        const StoryBook(
          volumes: [StoryVolume(id: 'v1', title: '潮声')],
          chapters: [chapter],
        ),
      );
      c.selectChapter('port');
      c.updateStoryConfig(c.storyConfig.copyWith(chapterTarget: 3000));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: ListenableBuilder(
            listenable: c,
            builder: (_, _) => Scaffold(body: StoryStudioPage(controller: c)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final next = find.byKey(const ValueKey('chapter-target-next'));
      expect(next, findsNothing);
      await _tap(
        tester,
        find.byTooltip(t('章节摘要与设置', 'Chapter summary and settings')),
      );
      final field = find.byKey(const ValueKey('chapter-target-override'));
      await _tap(
        tester,
        find.descendant(of: field, matching: find.byType(DropdownButton<int>)),
      );
      await _tap(tester, find.text(t('自定义…', 'Custom…')).last);
      final input = find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.byType(TextFormField),
      );
      await tester.enterText(input, '0');
      await _tap(tester, find.text(t('确定', 'OK')));
      expect(input, findsOneWidget);
      await tester.enterText(input, '15');
      await _tap(tester, find.text(t('确定', 'OK')));
      await _tap(tester, find.byKey(const ValueKey('chapter-closes-volume')));
      await _tap(tester, find.text(t('保存', 'Save')));
      expect(c.storyConfig.chapterTarget, 3000);
      final edited = c.activeStory.book.chapters.single;
      expect(edited.targetChars, 15);
      expect(edited.closesVolume, isTrue);
      expect(c.activeStory.content, chapter.text);
      expect(
        find.text(t('已达目标 · 开下一卷', 'Goal reached · New volume')),
        findsOneWidget,
      );
      await _tap(tester, next);
      final draft = c.activeStory.book;
      expect(draft.volumes, hasLength(2));
      expect(draft.chapters, hasLength(2));
      expect(draft.chapters.first.text.trim(), chapter.text);
      expect(draft.chapters.last.volumeId, draft.volumes.last.id);
      expect(draft.chapters.last.targetChars, isNull);
      expect(draft.chapters.last.closesVolume, isFalse);
      expect(c.activeChapterId, draft.chapters.last.id);
      expect(next, findsNothing);
      c.selectChapter(chapter.id);
      await tester.pumpAndSettle();
      await _tap(tester, next);
      expect(c.activeChapterId, draft.chapters.last.id);
      expect(c.activeStory.book.volumes, hasLength(2));
      c.undoLastStoryContinuation();
      await tester.pumpAndSettle();
      expect(c.activeChapterId, chapter.id);
      expect(c.activeStory.book.volumes, hasLength(1));
      expect(c.activeStory.content, chapter.text);
      c.changeBook(
        c.activeStory.book.replaceChapter(edited.copyWith(closesVolume: false)),
        chapter.id,
      );
      await tester.pumpAndSettle();
      await _tap(tester, next);
      expect(c.activeStory.book.volumes, hasLength(1));
      expect(c.activeStory.book.chapters.last.volumeId, 'v1');
      expect(c.activeStory.book.chapters, hasLength(2));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
