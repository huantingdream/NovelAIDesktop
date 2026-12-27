import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/studio_page.dart';
import 'package:novel_ai_desktop/shared/widgets/image_actions.dart';
import 'package:path/path.dart' as p;

const _entry = LorebookEntry(
  id: 'traveler',
  name: 'Asha',
  keys: ['Asha'],
  content: 'A traveler in a blue coat.',
);

class _Storage extends StorageService {
  final directory = Directory.systemTemp.createTempSync('studio_lore_test_');
  bool fail = false;
  VoidCallback? onSave;

  @override
  Future<void> save(AppPersistedState state) async {}

  @override
  Future<Directory> storyAssetDirectory() async {
    if (fail) throw const FileSystemException('No space');
    onSave?.call();
    return directory;
  }
}

class _Controller extends AppController {
  _Controller(this.disk, bool saved)
    : selectedResult = GeneratedImageResult(
        bytes: File(
          p.join(
            'macos',
            'Runner',
            'Assets.xcassets',
            'AppIcon.appiconset',
            'app_icon_16.png',
          ),
        ).readAsBytesSync(),
        seed: 723,
        createdAt: DateTime.utc(2026, 1, 1),
        modelId: 'test',
        width: 16,
        height: 16,
        prompt: 'Asha',
        negativePrompt: '',
        savedPath: saved ? 'gallery.png' : null,
      ),
      super(storage: disk);
  final _Storage disk;
  @override
  final GeneratedImageResult selectedResult;
  @override
  List<GeneratedImageResult> get sessionResults => [selectedResult];
}

Future<_Controller> _open(
  WidgetTester tester, {
  bool saved = false,
  bool portrait = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(320, 660)
      : const Size(1280, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller(_Storage(), saved);
  addTearDown(() {
    c.dispose();
    c.disk.directory.deleteSync(recursive: true);
  });
  c.setLanguage(
    DesktopPlatform.isIOS || DesktopPlatform.isWindows
        ? AppLanguage.zh
        : AppLanguage.en,
  );
  c.updateActiveStory(
    const StoryDocument(
      id: 'book',
      title: 'North',
      content: 'A long walk.',
      lorebook: [_entry],
    ),
    immediatePersist: true,
  );
  if (portrait) {
    c.sendLorebookEntryToImageStudio(_entry);
    c.consumePendingAiSourceText();
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => StudioPage(controller: c),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _zoom(WidgetTester tester, AppController c) async {
  if (DesktopPlatform.isMobile) {
    await tester.tap(find.byType(InteractiveViewer).first);
  } else {
    final zoom = find.byTooltip(c.strings.t('全屏放大', 'Zoom'));
    await tester.ensureVisible(zoom);
    await tester.tap(zoom);
  }
  await tester.pumpAndSettle();
  expect(find.byType(ImagePreviewFrame), findsOneWidget);
}

Finder _attach(AppController c) =>
    find.text(c.strings.t('关联立绘', 'Attach portrait')).last;

Future<void> _waitForSave(WidgetTester tester, _Controller c) async {
  for (var i = 0; i < 100 && c.activeStory.illustrations.isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  final image = c.activeStory.illustrations.single;
  expect(image.loreEntryId, _entry.id);
  expect(image.chapterId, isEmpty);
  expect(c.activeStory.coverIllustration, isNull);
  expect(c.activeStory.content, 'A long walk.');
  expect(File(image.imagePath).readAsBytesSync(), c.selectedResult.bytes);
  expect(tester.takeException(), isNull);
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
  for (final zoom in [false, true]) {
    testWidgets(
      'Unsaved result attaches to the character from ${zoom ? "zoom" : "canvas"}',
      (tester) async {
        final c = await _open(tester);
        expect(c.selectedResult.savedPath, isNull);
        if (zoom) await _zoom(tester, c);
        final surface = zoom
            ? find.byType(ImagePreviewFrame)
            : find.byType(StudioPage);
        for (final name in ['Asha', 'North']) {
          expect(
            find.descendant(of: surface, matching: find.textContaining(name)),
            findsOneWidget,
          );
        }
        await tester.tap(_attach(c).hitTestable());
        await _waitForSave(tester, c);
        expect(find.byType(ImagePreviewFrame), findsNothing);
        expect(c.pendingStoryIllustration, isNull);
        await tester.tap(find.byType(SnackBarAction));
        await tester.pumpAndSettle();
        expect(c.studioMode, StudioWorkspaceMode.story);
        expect(c.activeStory.id, 'book');
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets('A stale preview cannot attach to the body after cancellation', (
    tester,
  ) async {
    final c = await _open(tester, saved: true);
    await _zoom(tester, c);
    c.clearPendingStoryIllustration();
    await tester.pumpAndSettle();
    await tester.tap(_attach(c));
    await tester.pumpAndSettle();
    expect(c.activeStory.illustrations, isEmpty);
    expect(find.textContaining('task changed'), findsOneWidget);
    expect(find.byType(ImagePreviewFrame), findsOneWidget);
  });

  testWidgets('Missing entry and failed save both leave prose untouched', (
    tester,
  ) async {
    final c = await _open(tester, saved: true);
    final task = c.pendingStoryIllustration;
    c.disk.fail = true;
    await tester.tap(_attach(c));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not save'), findsOneWidget);
    expect(c.pendingStoryIllustration, same(task));
    expect(c.activeStory.illustrations, isEmpty);
    c.disk.fail = false;
    c.updateActiveStory(
      c.activeStory.copyWith(lorebook: []),
      immediatePersist: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(_attach(c));
    await tester.pumpAndSettle();
    expect(find.textContaining('no longer available'), findsOneWidget);
    expect(c.activeStory.illustrations, isEmpty);
    expect(c.pendingStoryIllustration, same(task));
  });

  testWidgets('Finishing an attachment does not clear a newer task', (
    tester,
  ) async {
    final c = await _open(tester, saved: true);
    final previous = c.pendingStoryIllustration;
    c.disk.onSave = () {
      c.sendLorebookEntryToImageStudio(_entry);
      c.consumePendingAiSourceText();
    };
    await tester.tap(_attach(c));
    await _waitForSave(tester, c);
    expect(c.pendingStoryIllustration, isNot(same(previous)));
    expect(c.pendingStoryIllustration?.loreEntryId, _entry.id);
  });

  testWidgets(
    'Saved images still attach normally and at the requested chapter offset',
    (tester) async {
      final c = await _open(tester, saved: true, portrait: false);
      await tester.tap(find.byTooltip('Attach to Story'));
      await tester.pumpAndSettle();
      expect(c.activeStory.illustrations.single.imagePath, 'gallery.png');
      final chapterId = c.activeStory.book.chapters.single.id;
      c.sendStoryExcerptToImageStudio(
        'walk',
        chapterId: chapterId,
        offset: 3,
        setAsCover: true,
      );
      c.consumePendingAiSourceText();
      await tester.pumpAndSettle();
      if (DesktopPlatform.isMobile) {
        await tester.tap(find.text('Studio'));
        await tester.pumpAndSettle();
      }
      await _zoom(tester, c);
      await tester.tap(find.text('Attach to Story'));
      await tester.pumpAndSettle();
      final picture = c.activeStory.coverIllustration!;
      expect(picture.isPortrait, isFalse);
      expect(picture.chapterId, chapterId);
      expect(picture.excerpt, 'walk');
      expect(picture.offset, 3);
      expect(c.pendingStoryIllustration, isNull);
    },
  );
}
