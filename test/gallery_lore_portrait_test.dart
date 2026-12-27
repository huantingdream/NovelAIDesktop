import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/gallery/gallery_page.dart';
import 'package:novel_ai_desktop/shared/widgets/image_actions.dart';
import 'package:path/path.dart' as p;

final _source = File(
  p.join(
    'macos',
    'Runner',
    'Assets.xcassets',
    'AppIcon.appiconset',
    'app_icon_16.png',
  ),
);
final _bytes = _source.readAsBytesSync();
const _entries = [
  LorebookEntry(id: 'one', name: 'Asha', keys: [], content: 'blue'),
  LorebookEntry(id: 'two', name: 'Asha', keys: [], content: 'red'),
];

class _Storage extends StorageService {
  final directory = Directory.systemTemp.createTempSync('gallery_portrait_');
  @override
  Future<void> save(AppPersistedState state) async {}
  @override
  Future<Directory> storyAssetDirectory() async => directory;
}

class _Drive extends GoogleDriveService {
  String? requested;
  bool fail = false;
  Completer<void>? hold;
  @override
  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadStoryAsset({
    required GoogleDriveConfig config,
    required String fileId,
  }) async {
    requested = fileId;
    await hold?.future;
    if (fail) throw const FileSystemException('Image unavailable');
    return (bytes: _bytes, updatedConfig: config);
  }
}

class _Controller extends AppController {
  _Controller(this.disk, this.service)
    : super(storage: disk, driveService: service);
  final _Drive service;
  final _Storage disk;
  @override
  final galleryItems = [
    GalleryItem(
      path: _source.path,
      fileName: 'local.png',
      folderName: 'test',
      modifiedAt: DateTime.utc(2026),
      fileSize: _bytes.length,
    ),
  ];
  @override
  final cloudImages = [
    DriveCloudImage(
      id: 'cloud',
      name: 'cloud.png',
      folderPath: 'test',
      modifiedAt: DateTime.utc(2026),
      size: _bytes.length,
    ),
  ];
  @override
  Future<void> ensureGalleryMetaLoaded(String path) async {}
  @override
  Uint8List? cachedCloudImageBytes(String fileId) => _bytes;
  @override
  Future<Uint8List?> loadCloudImageBytes(DriveCloudImage img) async => _bytes;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

Future<_Controller> _open(WidgetTester tester, {bool cloud = true}) async {
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(360, 740)
      : const Size(1000, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller(_Storage(), _Drive());
  addTearDown(() {
    c.dispose();
    c.disk.directory.deleteSync(recursive: true);
  });
  c.setLanguage(
    DesktopPlatform.isMacOS || DesktopPlatform.isIOS
        ? AppLanguage.en
        : AppLanguage.zh,
  );
  c.updateDriveConfig(
    const GoogleDriveConfig(
      rootFolderId: 'test',
      accessToken: 'mock',
      autoSync: false,
      grantedScope: 'https://www.googleapis.com/auth/drive',
    ),
  );
  for (final title in ['South', 'North']) {
    c.updateActiveStory(
      StoryDocument(id: title, title: title, lorebook: _entries),
      immediatePersist: true,
    );
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => GalleryPage(controller: c),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (cloud) await _tap(tester, find.text('Drive (1)'));
  await _tap(
    tester,
    find.byKey(
      ValueKey(cloud ? 'cloud-tile-cloud' : 'local-tile-${_source.path}'),
    ),
  );
  await _tap(tester, find.text(c.strings.t('配给故事', 'Story')));
  return c;
}

Finder get _confirm => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(FilledButton),
);

Future<void> _choose(
  WidgetTester tester,
  String item, {
  bool story = false,
}) async {
  final fields = find.byType(DropdownButtonFormField<String>);
  await _tap(tester, story ? fields.first : fields.last);
  await _tap(tester, find.text(item).last);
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
  for (final cloud in [false, true]) {
    testWidgets(
      '${cloud ? "Drive" : "Local"} portrait requires a fresh entry when changing books',
      (tester) async {
        final c = await _open(tester, cloud: cloud);
        final t = c.strings.t;
        final cover = find.text(t('同时设为该故事封面', 'Also set as story cover'));
        if (!cloud) await _tap(tester, cover);
        await _tap(
          tester,
          find.text(t('关联到设定集立绘', 'Attach as lorebook portrait')),
        );
        expect(cover, findsNothing);
        expect(tester.widget<FilledButton>(_confirm).onPressed, isNull);
        await _choose(tester, '#1 · Asha');
        expect(tester.widget<FilledButton>(_confirm).onPressed, isNotNull);
        await _choose(tester, 'South', story: true);
        expect(tester.widget<FilledButton>(_confirm).onPressed, isNull);
        await _choose(tester, '#2 · Asha');
        await _tap(tester, _confirm);
        StoryDocument target() => c.stories.firstWhere((s) => s.id == 'South');
        for (var i = 0; i < 100 && target().illustrations.isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        final image = target().illustrations.single;
        expect(image.loreEntryId, 'two');
        expect(image.cloudFileId, cloud ? 'cloud' : '');
        expect(c.service.requested, cloud ? 'cloud' : null);
        expect(File(image.imagePath).readAsBytesSync(), _bytes);
        expect(target().coverIllustration, isNull);
        expect(c.activeStory.id, 'North');
        expect(c.activeStory.illustrations, isEmpty);
        await _tap(tester, find.byType(SnackBarAction));
        expect(c.activeStory.id, 'South');
        expect(c.studioMode, StudioWorkspaceMode.story);
        expect(find.byType(ImagePreviewFrame), findsNothing);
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

  testWidgets(
    'A failed or dismissed download never inserts a regular illustration',
    (tester) async {
      final c = await _open(tester);
      await _tap(tester, find.text('关联到设定集立绘'));
      await _choose(tester, '#2 · Asha');
      c.service.fail = true;
      await _tap(tester, _confirm);
      expect(find.textContaining('无法读取或保存原图'), findsOneWidget);
      expect(c.activeStory.illustrations, isEmpty);
      final hold = c.service.hold = Completer<void>();
      await _tap(tester, _confirm);
      expect(tester.widget<FilledButton>(_confirm).onPressed, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      hold.complete();
      await tester.pumpAndSettle();
      expect(c.activeStory.illustrations, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
