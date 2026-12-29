import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

class _MemStorage extends StorageService {
  AppPersistedState? saved;
  @override
  Future<void> save(AppPersistedState state) async {
    saved = state;
  }
}

/// Minimal valid 1x1 transparent PNG bytes for gallery widget tests.
final List<int> _kTinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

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
    'Mobile Studio Library does not hijack scroll with Draggable, supports 1-tap feedback + inline delete without hover',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final c = AppController(storage: _MemStorage());
      addTearDown(c.dispose);
      for (var i = 0; i < 16; i++) {
        c.upsertSnippet(
          Snippet(
            id: 'snip-$i',
            name: '移动端词块 #$i',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'tag_$i, anime aesthetic',
          ),
        );
      }

      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();

      await tester.tap(find.text('词库 · 预设'));
      await tester.pumpAndSettle();

      // Crucial: No Draggable<DraggedSnippetBundle> on mobile so vertical scroll works freely.
      expect(find.byType(Draggable<DraggedSnippetBundle>), findsNothing);

      // Dragging vertically scrolls the snippet list smoothly instead of dragging a card.
      final listFinder = find.byWidgetPredicate(
        (w) => w is ListView && w.scrollDirection == Axis.vertical,
      );
      final beforeTop = tester.getTopLeft(find.text('移动端词块 #15')).dy;
      await tester.drag(listFinder, const Offset(0, -320));
      await tester.pumpAndSettle();
      final afterFind = find.text('移动端词块 #15');
      if (afterFind.evaluate().isNotEmpty) {
        expect(tester.getTopLeft(afterFind).dy, lessThan(beforeTop));
      }

      // Scroll back to top and tap a snippet -> immediate feedback + jump to Studio action
      await tester.drag(listFinder, const Offset(0, 420));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移动端词块 #15'));
      await tester.pumpAndSettle();
      expect(find.textContaining('已加入'), findsOneWidget);
      expect(find.text('去创作台'), findsOneWidget);

      // Delete snippet directly from visible inline menu without needing hover!
      final menuBtn = find.byTooltip('词块操作').first;
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除词块'));
      await tester.pumpAndSettle();
      expect(c.snippets.length, 15);
      expect(find.text('撤销'), findsOneWidget);

      // Undo restores it cleanly
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(c.snippets.length, 16);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'Mobile Library Manager taps open editor directly and exposes inline delete menu',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final c = AppController(storage: _MemStorage())
        ..upsertSnippet(
          const Snippet(
            id: 'lib-1',
            name: '日系水彩',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'watercolor, soft light',
          ),
        )
        ..selectDestination(AppDestination.library);
      addTearDown(c.dispose);

      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();

      // Tapping snippet card in List pane switches straight into Editor pane
      await tester.tap(find.text('日系水彩'));
      await tester.pumpAndSettle();
      expect(find.text('保存词块'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'Mobile Gallery single-tap opens swipeable PageView lightbox and swipes left/right + categorizes images',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late Directory tmpDir;
      await tester.runAsync(() async {
        tmpDir = await Directory.systemTemp.createTemp('nai_gallery_test_');
        for (final name in ['img_1.png', 'img_2.png', 'img_3.png']) {
          final f = File(p.join(tmpDir.path, name));
          await f.writeAsBytes(_kTinyPngBytes, flush: true);
        }
      });
      addTearDown(() async {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });

      final c = AppController(storage: _MemStorage());
      addTearDown(c.dispose);
      await tester.runAsync(() async {
        c.updateArchiveConfig(ArchiveConfig(saveRootDir: tmpDir.path));
        await c.refreshGallery();
      });
      expect(c.galleryItems.length, 3);

      // Create a custom album and assign img_1
      final album = c.upsertGalleryCollection(
        const GalleryCollection(id: '', name: '精选角色', colorIndex: 2),
      );
      c.assignImagesToCollection([
        c.galleryKeyForLocalPath(c.galleryItems.first.path),
      ], album.id);
      c.selectDestination(AppDestination.gallery);

      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pumpAndSettle();

      // Custom album pill is visible with count 1
      expect(find.text('精选角色 (1)'), findsOneWidget);

      // Single tap first thumbnail opens swipeable PageView lightbox directly!
      await tester.tap(find.byType(Image).first);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsOneWidget);
      expect(find.textContaining('1 / 3'), findsOneWidget);

      // Swipe left -> advances to 2 / 3
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 / 3'), findsOneWidget);

      // Swipe right -> returns to 1 / 3
      await tester.drag(find.byType(PageView), const Offset(320, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 / 3'), findsOneWidget);

      // Deleting the album keeps all 3 local files intact
      c.deleteGalleryCollection(album.id);
      expect(c.galleryCollections, isEmpty);
      expect(c.galleryItems.length, 3);
      // Let the last swipe's asynchronous image reads close their handles.
      await tester.pumpWidget(const SizedBox.shrink());
      for (var frame = 0; frame < 8; frame++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'Desktop Story Studio renders strictly one scrollbar (no duplicate nested Scrollbars) across Edit/Read/Split modes',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final c = AppController(storage: _MemStorage());
      addTearDown(c.dispose);
      c.setStudioMode(StudioWorkspaceMode.story);
      c.updateActiveStory(
        c.activeStory.copyWith(
          content: List.generate(
            40,
            (i) => '## 第 ${i + 1} 章\n\n这是较长的故事正文段落 $i。',
          ).join('\n\n'),
        ),
        bumpContentVersion: true,
      );

      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();

      // Verify NO Scrollbar wraps another Scrollbar anywhere in the Story editor canvas!
      void assertNoNestedScrollbars() {
        final scrollbars = find.byType(RawScrollbar);
        for (final el in scrollbars.evaluate()) {
          final nested = find.descendant(
            of: find.byElementPredicate((e) => identical(e, el)),
            matching: find.byType(RawScrollbar),
          );
          expect(
            nested.evaluate().length,
            1, // only itself, never a nested child RawScrollbar
            reason: 'Found nested duplicate RawScrollbar widgets!',
          );
        }
      }

      assertNoNestedScrollbars();

      await tester.tap(find.text('阅读'));
      await tester.pumpAndSettle();
      assertNoNestedScrollbars();

      await tester.tap(find.text('双栏'));
      await tester.pumpAndSettle();
      assertNoNestedScrollbars();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  test('Story multi-step undo/redo, snapshots, chapter outline, Snippet<->Lorebook bridge, Story<->Gallery illustration link & Drive sync work end-to-end', () {
    final c = AppController(storage: _MemStorage());
    addTearDown(c.dispose);

    // 1. Chapter outline extraction
    final headings = StoryChapterHeading.extract(
      '# 序章\n正文\n## 第一章 星落之夜\n内容\n### 细节',
    );
    expect(headings.map((h) => h.title).toList(), ['序章', '第一章 星落之夜', '细节']);
    expect(headings.map((h) => h.level).toList(), [1, 2, 3]);

    // 2. Multi-step undo / redo & snapshots
    final initial = c.activeStory.content;
    c.applyRewrittenStoryContent('$initial\n第一版改动');
    c.applyRewrittenStoryContent('$initial\n第二版改动');
    final snap = c.createStorySnapshot(label: '分支前存档');
    expect(c.activeStory.snapshots.length, 1);

    c.undoLastStoryContinuation();
    expect(c.activeStory.content, '$initial\n第一版改动');
    expect(c.canRedoStory, isTrue);
    c.redoLastStoryChange();
    expect(c.activeStory.content, '$initial\n第二版改动');
    c.applyRewrittenStoryContent('完全重写的草稿');
    c.restoreStorySnapshot(snap.id);
    expect(c.activeStory.content, '$initial\n第二版改动');

    // 3. Snippet Library <-> Lorebook bidirectional bridge
    c.upsertSnippet(
      const Snippet(
        id: 'char-hero',
        name: '白发剑士',
        category: '角色词',
        target: SnippetTarget.character,
        content: '1boy, white hair, silver armor',
      ),
    );
    final importedLore = c.importSnippetToStoryLorebook(
      c.snippets.firstWhere((s) => s.id == 'char-hero'),
    );
    expect(c.activeStory.lorebook.any((l) => l.id == importedLore.id), isTrue);
    expect(importedLore.content, contains('white hair'));

    final savedBack = c.saveLorebookEntryToSnippets(importedLore);
    expect(c.snippets.any((s) => s.id == savedBack.id), isTrue);

    // 4. Story <-> Image Studio <-> Gallery Collection integration
    c.sendStoryExcerptToImageStudio('银发少女站在雨夜酒馆门口', setAsCover: true);
    expect(c.pendingStoryIllustration, isNotNull);
    expect(c.studioMode, StudioWorkspaceMode.image);
    expect(c.libraryTabIndex, 1);

    final ill = c.attachImageToStory(
      storyId: c.activeStory.id,
      imagePath: '/tmp/scene_01.png',
      caption: '雨夜酒馆',
      setAsCover: true,
    );
    expect(ill, isNotNull);
    expect(c.activeStory.coverImagePath, '/tmp/scene_01.png');
    expect(c.activeStory.illustrations.length, 1);
    // Automatically created "故事插图" gallery album and tagged the image!
    expect(c.galleryCollections.any((col) => col.name == '故事插图'), isTrue);

    // 5. Drive Sync & Portable Backup preserves stories and gallery albums
    final storage = StorageService();
    final backupJson = c.exportBackupJson();
    final driveCfg = const GoogleDriveConfig(
      rootFolderId: 'root',
      deviceId: 'dev-a',
      accessToken: 'tok',
      syncConfig: true,
      syncStats: true,
    );
    expect(backupJson, isNot(contains('"stories"')));
    final plan = DriveSyncPlan(storage, [backupJson, c.exportStoriesJson()]);
    final resolved = plan.resolve(
      AppPersistedState(drive: driveCfg),
      DriveConflictPolicy.merge,
    );
    expect(resolved.state.stories.any((s) => s.id == c.activeStory.id), isTrue);
    expect(
      resolved.state.galleryCollections.any((col) => col.name == '故事插图'),
      isTrue,
    );
    expect(resolved.state.galleryImageCollections, isNotEmpty);
  });
}
