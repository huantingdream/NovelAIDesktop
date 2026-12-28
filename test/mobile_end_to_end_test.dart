import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/file_transfer_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/account/account_usage_page.dart';
import 'package:novel_ai_desktop/features/gallery/gallery_page.dart';
import 'package:novel_ai_desktop/features/library/library_manager_page.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/features/shell/desktop_shell.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';
import 'package:novel_ai_desktop/features/studio/studio_page.dart';
import 'package:novel_ai_desktop/shared/widgets/character_stage_2d.dart';
import 'package:novel_ai_desktop/shared/widgets/interactive_guide_dialog.dart';
import 'package:path/path.dart' as p;

final Uint8List _kTinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Widget _mobileHost(AppController c, WidgetBuilder builder) {
  return MaterialApp(
    theme: AppTheme.build(AppThemePreset.obsidian),
    home: ListenableBuilder(
      listenable: c,
      builder: (ctx, _) => Scaffold(body: builder(ctx)),
    ),
  );
}

Future<void> _waitForExport(WidgetTester tester, String title) async {
  // File callbacks run on the real event loop, while their continuations
  // need a widget pump. A settled frame alone does not mean the file is ready.
  final elapsed = Stopwatch()..start();
  final sheet = find.text(title);
  while (sheet.evaluate().isEmpty) {
    await tester.pump();
    if (sheet.evaluate().isNotEmpty) break;
    if (elapsed.elapsed >= const Duration(seconds: 5)) {
      final messages = tester
          .widgetList<SnackBar>(find.byType(SnackBar))
          .map((bar) => bar.content.toString());
      fail('Expected export sheet "$title". Feedback: ${messages.join(', ')}');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  await tester.pumpAndSettle();
}

Future<void> _finishMobile(
  WidgetTester tester,
  AppController controller,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  try {
    // Unmount first, then wait for the real write queue before removing files.
    final saved = await tester.runAsync(controller.saveNow);
    await tester.pump();
    expect(saved, isTrue);
  } finally {
    controller.dispose();
  }
}

// StateJournal chains writes across service instances. Keep the real I/O
// queue outside individual widget tests' short-lived fake clocks.
class _ArchiveTestStorage extends StorageService {
  _ArchiveTestStorage(this.ioZone, Directory dir)
    : super(customFilePath: p.join(dir.path, 'state.json'));
  final Zone ioZone;
  late Future<void> saved;

  @override
  Future<void> save(AppPersistedState state) =>
      saved = ioZone.run(() => super.save(state));
}

void main() {
  final ioZone = Zone.current;
  _ArchiveTestStorage storageAt(Directory dir) =>
      ioZone.run(() => _ArchiveTestStorage(ioZone, dir));

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  group('FileTransferService & mobile storage guards', () {
    test('all XTypeGroups include extensions, mimeTypes, and iOS UTIs', () {
      for (final group in [
        FileTransferService.pngTypeGroup,
        FileTransferService.jsonTypeGroup,
        FileTransferService.storyTextTypeGroup,
      ]) {
        expect(group.extensions, isNotNull);
        expect(group.extensions, isNotEmpty);
        expect(group.mimeTypes, isNotNull);
        expect(group.mimeTypes, isNotEmpty);
        expect(group.uniformTypeIdentifiers, isNotNull);
        expect(group.uniformTypeIdentifiers, isNotEmpty);
      }
    });

    test('saveTextFile saves to app storage on Android and iOS', () async {
      final tmp = await Directory.systemTemp.createTemp('nai_mobile_save_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = platform;
        final res = await FileTransferService.saveTextFile(
          suggestedName: 'my:story/chapter?.md',
          acceptedTypeGroups: const [FileTransferService.storyTextTypeGroup],
          content: '# Hello Mobile\nBody text',
          fallbackRootDir: tmp.path,
          mobileSubdir: 'Stories',
        );
        expect(res, isNotNull);
        expect(res!.savedToAppStorage, isTrue);
        expect(await File(res.path).exists(), isTrue);
        expect(
          await File(res.path).readAsString(),
          '# Hello Mobile\nBody text',
        );
      }
      debugDefaultTargetPlatformOverride = null;
    });

    test(
      'AppController sanitizes Android content:// URIs in saveRootDir',
      () async {
        final tmp = await Directory.systemTemp.createTemp('nai_mobile_uri_');
        addTearDown(() async {
          if (await tmp.exists()) await tmp.delete(recursive: true);
        });
        final storage = storageAt(tmp);
        final c = AppController(storage: storage);
        addTearDown(c.dispose);
        c.updateArchiveConfig(
          const ArchiveConfig(
            saveRootDir:
                'content://com.android.externalstorage.documents/tree/primary',
          ),
        );
        expect(c.archive.saveRootDir, isEmpty);
        await storage.saved;
        expect((await storage.load()).archive.saveRootDir, isEmpty);
        expect(
          FileTransferService.isContentUri(c.effectiveSaveRootDir),
          isFalse,
        );
      },
    );
  });

  group('Mobile Studio E2E (320x700 ultra-narrow Android)', () {
    testWidgets(
      'mobile Studio empty canvas, 2D multi-character stage, params, and Story->AI bridge',
      (tester) async {
        tester.view.physicalSize = const Size(320, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tmp = await tester.runAsync(
          () => Directory.systemTemp.createTemp('nai_mob_studio_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tmp != null && await tmp.exists()) {
              await tmp.delete(recursive: true);
            }
          });
        });
        final c = AppController(storage: storageAt(tmp!));

        await tester.pumpWidget(
          _mobileHost(c, (_) => StudioPage(controller: c)),
        );
        await tester.pumpAndSettle();

        // Mobile empty canvas shows touch-friendly hints, not desktop shortcuts
        expect(find.text('词库轻点即用'), findsOneWidget);
        expect(find.text('Ctrl↵'), findsNothing);

        // Switch to Multi-Character tab, add a role, enable 2D Coords
        await tester.tap(find.text('多角色'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('添加角色'));
        await tester.tap(find.text('添加角色'));
        await tester.pumpAndSettle();
        expect(c.config.characters.length, 1);

        await tester.ensureVisible(find.text('开启 2D 站位拖拽'));
        await tester.tap(find.text('开启 2D 站位拖拽'));
        await tester.pumpAndSettle();
        expect(c.config.useCoords, isTrue);
        expect(find.byType(CharacterStage2D), findsOneWidget);

        // Tap on the 2D stage to verify touch positioning works
        final stageFinder = find.byType(CharacterStage2D);
        await tester.ensureVisible(stageFinder);
        await tester.pumpAndSettle();
        final topLeft = tester.getTopLeft(stageFinder);
        await tester.tapAt(topLeft + const Offset(30, 50));
        await tester.pumpAndSettle();

        // Switch to Params sub-tab
        await tester.tap(find.text('参数设置'));
        await tester.pumpAndSettle();
        expect(find.text('立即生图'), findsOneWidget);

        // Story -> Image Studio bridge auto-opens AI Converter tab on mobile!
        c.sendStoryExcerptToImageStudio('雨夜霓虹街角的白发剑士');
        await tester.pumpAndSettle();
        expect(find.text('雨夜霓虹街角的白发剑士'), findsOneWidget);

        // Tapping "前往设置配置 AI" routes straight to Settings AI tab (index 2)
        await tester.tap(find.text('前往设置配置 AI'));
        await tester.pumpAndSettle();
        expect(c.destination, AppDestination.settings);
        expect(c.settingsTabIndex, 2);
        await _finishMobile(tester, c);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  });

  group('Mobile Library Manager E2E (320x700 iOS)', () {
    testWidgets(
      'batch toolbar, snippet editor, and preset editor render cleanly without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(320, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tmp = await tester.runAsync(
          () => Directory.systemTemp.createTemp('nai_mob_lib_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tmp != null && await tmp.exists()) {
              await tmp.delete(recursive: true);
            }
          });
        });
        final c = AppController(storage: storageAt(tmp!));
        c.upsertSnippet(
          const Snippet(
            id: 'sn-mob-1',
            name: '手机测试词块',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'watercolor, soft glow',
          ),
        );
        c.upsertPreset(
          const Preset(
            id: 'pr-mob-1',
            name: '手机测试预设',
            group: '常用',
            prompt: '1girl, starry sky',
            width: 832,
            height: 1216,
          ),
        );

        await tester.pumpWidget(
          _mobileHost(c, (_) => LibraryManagerPage(controller: c)),
        );
        await tester.pumpAndSettle();

        // Toggle Batch Mode on 320px phone
        await tester.tap(find.text('批量整理'));
        await tester.pumpAndSettle();
        expect(find.text('批量移分类'), findsOneWidget);
        expect(find.text('批量删除'), findsOneWidget);

        // Exit batch mode and tap snippet to open Editor pane
        await tester.tap(find.text('批量整理'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('手机测试词块'));
        await tester.pumpAndSettle();
        expect(find.text('编辑词块'), findsOneWidget);

        // Switch to Presets tab and open Preset Editor (2x2 W/H/Steps/CFG)
        expect(find.textContaining('预设管理').hitTestable(), findsOneWidget);
        await tester.tap(find.textContaining('预设管理'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('手机测试预设'));
        await tester.pumpAndSettle();
        expect(find.text('编辑预设详情'), findsOneWidget);
        await _finishMobile(tester, c);
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  });

  group('Mobile Gallery E2E (360x780 Android)', () {
    testWidgets(
      'custom album management button, batch organize, and instant lightbox work on mobile',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tmp = await tester.runAsync(
          () => Directory.systemTemp.createTemp('nai_mob_gal_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tmp != null && await tmp.exists()) {
              await tmp.delete(recursive: true);
            }
          });
        });

        final outDir = p.join(tmp!.path, 'Output');
        await tester.runAsync(() async {
          await Directory(outDir).create(recursive: true);
          await File(p.join(outDir, 'pic_1.png')).writeAsBytes(_kTinyPngBytes);
          await File(p.join(outDir, 'pic_2.png')).writeAsBytes(_kTinyPngBytes);
        });

        final c = AppController(storage: storageAt(tmp));
        c.updateArchiveConfig(ArchiveConfig(saveRootDir: outDir));
        await tester.runAsync(() => c.refreshGallery());
        final album = c.upsertGalleryCollection(
          const GalleryCollection(id: '', name: '壁纸精选'),
        );

        await tester.pumpWidget(
          _mobileHost(c, (_) => GalleryPage(controller: c)),
        );
        await tester.pumpAndSettle();

        // Select custom album -> single-tap "管理" button appears right beside it
        await tester.ensureVisible(find.textContaining(album.name));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining(album.name));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('管理'));
        await tester.pumpAndSettle();
        expect(find.text('管理'), findsOneWidget);

        // Tap "管理" to open rename/delete sheet
        await tester.tap(find.text('管理'));
        await tester.pumpAndSettle();
        expect(find.text('重命名 / 修改颜色图标'), findsOneWidget);
        expect(find.text('删除分类（不删图片）'), findsOneWidget);
        Navigator.of(tester.element(find.text('重命名 / 修改颜色图标'))).pop();
        await tester.pumpAndSettle();

        // Toggle back to All and tap first image -> opens Lightbox immediately
        await tester.ensureVisible(find.textContaining('全部 ('));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('全部 ('));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Image).first);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PageView), findsOneWidget);
        expect(find.textContaining('1 / 2'), findsOneWidget);
        // Finish queued state writes and file image reads before Windows
        // removes the test directory.
        await _finishMobile(tester, c);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  });

  group('Mobile Story Studio E2E (320x700 Android)', () {
    testWidgets(
      'mobile Story shelf, inspector, outline, snapshots, typography, paste import, and export sheet',
      (tester) async {
        tester.view.physicalSize = const Size(320, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tmp = await tester.runAsync(
          () => Directory.systemTemp.createTemp('nai_mob_story_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tmp != null && await tmp.exists()) {
              await tmp.delete(recursive: true);
            }
          });
        });
        final outDir = p.join(tmp!.path, 'Output');
        final c = AppController(storage: storageAt(tmp));
        c.updateArchiveConfig(ArchiveConfig(saveRootDir: outDir));

        await tester.pumpWidget(
          _mobileHost(c, (_) => StoryStudioPage(controller: c)),
        );
        await tester.pumpAndSettle();

        // Beginner guide defaults to collapsed on mobile so writing space is clear
        expect(find.text('NovelAI 写文新手 3 步上手'), findsNothing);

        // Open mobile shelf bottom sheet
        await tester.tap(find.byTooltip('故事书架'));
        await tester.pumpAndSettle();
        expect(find.text('故事书架'), findsOneWidget);
        Navigator.of(tester.element(find.text('故事书架'))).pop();
        await tester.pumpAndSettle();

        // Open mobile inspector bottom sheet (Memory / Lorebook / Model)
        await tester.tap(find.byTooltip('记忆、设定集与模型'));
        await tester.pumpAndSettle();
        expect(find.text('记忆与文风'), findsOneWidget);
        Navigator.of(tester.element(find.text('记忆与文风'))).pop();
        await tester.pumpAndSettle();

        // Open ⋮ menu -> Snapshots dialog at 320px width
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('版本快照'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存快照'));
        await tester.pumpAndSettle();
        expect(c.activeStory.snapshots.length, 1);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();

        // Open ⋮ menu -> Typography dialog at 320px width
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Aa 字体与排版'));
        await tester.pumpAndSettle();
        expect(find.text('阅读与写作排版设置'), findsOneWidget);
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();

        // Open ⋮ menu -> Paste Text Import
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('粘贴文本导入新故事'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).last,
          '# 手机粘贴故事\n这是第一段内容。',
        );
        await tester.tap(find.text('导入为新故事'));
        await tester.pumpAndSettle();
        expect(c.activeStory.title, '手机粘贴故事');

        // Open ⋮ menu -> Export Markdown -> writes to app storage & shows export sheet
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('导出 Markdown'));
        await _waitForExport(tester, '故事 Markdown 已导出');
        expect(find.text('故事 Markdown 已导出'), findsOneWidget);
        expect(find.text('复制全文'), findsOneWidget);
        expect(find.text('系统分享 / 发送'), findsOneWidget);
        final exportedMd = File(p.join(outDir, 'Stories', '手机粘贴故事.md'));
        expect(exportedMd.existsSync(), isTrue);
        expect(exportedMd.readAsStringSync(), contains('# 手机粘贴故事'));
        await _finishMobile(tester, c);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  });

  group('Mobile Account, Settings & Interactive Guide (320x700 Android)', () {
    testWidgets(
      'Account, all 4 Settings tabs, backup paste/export, AI editor, and Mobile Guide work with zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(320, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tmp = await tester.runAsync(
          () => Directory.systemTemp.createTemp('nai_mob_settings_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tmp != null && await tmp.exists()) {
              await tmp.delete(recursive: true);
            }
          });
        });
        final outDir = p.join(tmp!.path, 'Output');
        final c = AppController(storage: storageAt(tmp));
        c.updateArchiveConfig(ArchiveConfig(saveRootDir: outDir));

        // 1. Account Usage page on 320px phone
        await tester.pumpWidget(
          _mobileHost(c, (_) => AccountUsagePage(controller: c)),
        );
        await tester.pumpAndSettle();
        expect(find.text('故事写文概览与文本模型权益'), findsOneWidget);

        // 2. Settings page across all 4 tabs
        await tester.pumpWidget(
          _mobileHost(c, (_) => SettingsPage(controller: c)),
        );
        await tester.pumpAndSettle();
        expect(find.text('界面主题与语言'), findsOneWidget);

        // Tab 1: Save & Drive (mobile hides desktop Choose Folder / Open)
        await tester.ensureVisible(find.text('存图与 Drive'));
        await tester.tap(find.text('存图与 Drive'));
        await tester.pumpAndSettle();
        expect(find.text('选择目录'), findsNothing);
        expect(find.text('复制路径'), findsOneWidget);

        // Tab 2: AI Providers + Add AI Provider dialog at 320px
        await tester.ensureVisible(find.text('AI 接口'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('AI 接口'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('新增接口'));
        await tester.pumpAndSettle();
        expect(find.text('新增 AI 接口配置'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();

        // Tab 3: Network & Backup -> Mobile Export Sheet & Paste JSON Import
        await tester.ensureVisible(find.text('网络与迁移'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('网络与迁移'));
        await tester.pumpAndSettle();
        for (final label in ['导出配置备份 JSON', '导出故事备份 JSON']) {
          await tester.ensureVisible(find.text(label));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label));
          await _waitForExport(tester, '备份 JSON 已导出');
          expect(find.text('备份 JSON 已导出'), findsOneWidget);
          expect(find.text('复制全文'), findsOneWidget);
          final path = tester
              .widget<SelectableText>(
                find.descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(SelectableText),
                ),
              )
              .data!;
          expect(p.dirname(path), p.join(outDir, 'Backups'));
          final backup = jsonDecode(File(path).readAsStringSync());
          final stories = label == '导出故事备份 JSON';
          expect(
            backup['kind'],
            stories ? 'novelai-stories' : 'novelai-assistant',
          );
          expect(backup.containsKey('stories'), stories);
          Navigator.of(tester.element(find.text('备份 JSON 已导出'))).pop();
          await tester.pumpAndSettle();
        }
        // Paste JSON backup import
        final backupJson = c.exportBackupJson();
        await tester.ensureVisible(find.text('粘贴 JSON 导入'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('粘贴 JSON 导入'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, backupJson);
        await tester.tap(find.text('解析并导入'));
        await tester.pumpAndSettle();

        // 3. Mobile DesktopShell + InteractiveGuideDialog on 320x700
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(AppThemePreset.obsidian),
            home: DesktopShell(controller: c),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.help_outline_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(InteractiveGuideDialog), findsOneWidget);
        expect(find.text('移动端使用与操作指南'), findsOneWidget);
        await tester.tap(find.text('下一条'));
        await tester.pumpAndSettle();
        expect(find.text('画廊自定义分类与左右滑图'), findsOneWidget);
        await _finishMobile(tester, c);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  });
}
