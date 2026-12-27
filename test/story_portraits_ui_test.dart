import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_illustrations.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';
import 'package:path/path.dart' as p;

class _Storage extends StorageService {
  final directory = Directory.systemTemp.createTempSync('story_portraits_ui_');
  @override
  Future<Directory> storyAssetDirectory() async => directory;
  @override
  Future<void> save(AppPersistedState state) async {}
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _waitUntil(WidgetTester tester, bool Function() ready) async {
  // The filesystem and image codec complete outside Flutter's fake clock.
  for (var i = 0; i < 100 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(ready(), isTrue);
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
    'Paste a portrait on the right lore entry, view it and unlink it without adding story art',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = DesktopPlatform.isMobile
          ? const Size(390, 844)
          : const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      const channel = MethodChannel('novelai_desktop/window');
      final messenger = tester.binding.defaultBinaryMessenger;
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      );
      var pastes = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'readImages') return null;
        pastes++;
        return [png];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final disk = _Storage();
      final c = AppController(storage: disk);
      addTearDown(() {
        c.dispose();
        disk.directory.deleteSync(recursive: true);
      });
      c.setLanguage(
        DesktopPlatform.isMacOS || DesktopPlatform.isIOS
            ? AppLanguage.en
            : AppLanguage.zh,
      );
      final t = c.strings.t;
      const body = 'They were both named Iris.';
      final story = c.importStoryText(title: 'Twins', content: body);
      for (final id in ['one', 'two']) {
        c.upsertLorebookEntry(
          LorebookEntry(id: id, name: 'Iris', keys: [id], content: 'Twin $id'),
        );
      }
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
      if (DesktopPlatform.isMobile) {
        await _tap(tester, find.byTooltip(t('记忆、设定集与模型', 'Context & Model')));
      }
      await _tap(tester, find.text(t('设定集 (2)', 'Lore (2)')));
      await _tap(tester, find.byKey(const ValueKey('portrait-add-two')));
      expect(pastes, 0);
      await _tap(
        tester,
        find.widgetWithText(PopupMenuItem<String>, t('粘贴图片', 'Paste image')),
      );
      await _waitUntil(tester, () => c.activeStory.illustrations.isNotEmpty);
      final doc = c.activeStory;
      expect(pastes, 1);
      expect(doc.id, story.id);
      expect(doc.portraitsFor('one'), isEmpty);
      final portrait = doc.portraitsFor('two').single;
      expect(doc.illustrations.single.id, portrait.id);
      expect(p.isWithin(disk.directory.path, portrait.imagePath), isTrue);
      expect(File(portrait.imagePath).readAsBytesSync(), orderedEquals(png));
      expect(doc.coverIllustration, isNull);
      expect(doc.coverIllustrationId, isEmpty);
      expect(doc.coverImagePath, isEmpty);
      expect(doc.content, body);
      expect(storyArtPositions(doc, ''), isEmpty);
      expect(storyStripImages(doc, ''), isEmpty);

      final thumbnail = find.byKey(ValueKey('portrait-${portrait.id}'));
      await _tap(tester, thumbnail);
      final viewer = find.byKey(const ValueKey('story-art-viewer'));
      expect(viewer, findsOneWidget);
      final full = tester.widget<StoryArtImage>(
        find.descendant(of: viewer, matching: find.byType(StoryArtImage)),
      );
      expect(full.image.id, portrait.id);
      expect(full.cacheWidth, isNull);
      final pixels = find.descendant(
        of: viewer,
        matching: find.byType(RawImage),
      );
      await _waitUntil(
        tester,
        () =>
            pixels.evaluate().isNotEmpty &&
            tester.widget<RawImage>(pixels).image != null,
      );
      expect(tester.widget<RawImage>(pixels).image!.width, 1);
      expect(find.byTooltip(t('设为封面', 'Set Cover')), findsNothing);
      expect(find.byTooltip(t('编辑插图', 'Edit illustration')), findsNothing);
      expect(find.byTooltip(t('用于生图参考', 'Use for generation')), findsOneWidget);
      await _tap(tester, find.byTooltip(t('移除关联', 'Remove')));
      expect(viewer, findsNothing);
      expect(thumbnail, findsNothing);
      expect(c.activeStory.illustrations, isEmpty);
      expect(c.activeStory.deletedIllustrations, contains(portrait.id));
      expect(c.activeStory.lorebook, hasLength(2));
      expect(c.activeStory.content, body);
      expect(c.activeStory.coverIllustration, isNull);
      expect(pastes, 1);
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
