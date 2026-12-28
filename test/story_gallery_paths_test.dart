import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/image_archive.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/story_assets.dart';
import 'package:path/path.dart' as p;

class _Disk extends StorageService {
  _Disk({required super.customFilePath});
  bool full = false;
  Future<void> Function()? beforeSave;

  @override
  Future<void> save(AppPersistedState state) async {
    await beforeSave?.call();
    if (full) throw const FileSystemException('disk full');
    await super.save(state);
  }
}

class _Archive extends ImageArchiveService {
  _Archive(this.root);
  final String root;
  @override
  Future<String> resolveDefaultRootDir() async => root;
}

class _Images extends NovelAiImageService {
  _Images(this.png);
  final Uint8List png;
  @override
  Future<List<GeneratedImageResult>> generate({
    required String token,
    required GenerationConfig config,
    StudioImages images = const StudioImages(),
  }) async => [
    GeneratedImageResult(
      bytes: png,
      seed: 1,
      createdAt: DateTime.utc(2026),
      modelId: 'fixture',
      width: 16,
      height: 16,
      prompt: 'scene',
      negativePrompt: '',
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final png = File(
    p.join(
      'macos',
      'Runner',
      'Assets.xcassets',
      'AppIcon.appiconset',
      'app_icon_16.png',
    ),
  ).readAsBytesSync();
  late Directory temp;
  late String root;
  late _Disk disk;
  AppController? app;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('nai-story-paths-');
    root = p.join(temp.path, 'gallery');
    disk = _Disk(customFilePath: p.join(temp.path, 'state.json'));
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    disk.full = false;
    disk.beforeSave = null;
    await app?.saveNow();
    app?.dispose();
    app = null;
    await temp.delete(recursive: true);
  });

  Future<AppController> open([List<StoryDocument>? stories]) async {
    if (stories != null) await disk.save(AppPersistedState(stories: stories));
    final c = AppController(
      storage: disk,
      archiveService: _Archive(root),
      imageService: _Images(png),
    );
    app = c;
    await c.initialize();
    return c;
  }

  Future<File> image(String folder) async {
    final file = File(p.join(root, folder, 'scene.png'));
    await file.parent.create(recursive: true);
    return file.writeAsBytes(png, flush: true);
  }

  StoryDocument story(String id, String path, {bool coverOnly = false}) =>
      StoryDocument(
        id: id,
        title: id,
        content: 'legacy',
        coverImagePath: path,
        illustrations: [
          if (!coverOnly)
            StoryIllustration(id: 'illustration', imagePath: path),
        ],
      );

  test(
    'linked cover and illustration are durable before the original disappears',
    () async {
      final original = await image('one');
      final c = await open();
      final attached = c.attachImageToStory(
        storyId: c.activeStory.id,
        imagePath: original.path,
        setAsCover: true,
        caption: '图一',
        alsoAddToStoryCollection: false,
      )!;
      expect(await c.saveNow(), isTrue);
      final saving = Completer<void>();
      final unblock = Completer<void>();
      disk.beforeSave = () async {
        disk.beforeSave = null;
        saving.complete();
        await unblock.future;
      };
      final deletion = c.deleteGalleryImage(original.path);
      await saving.future;
      try {
        expect(original.existsSync(), isTrue);
        await expectLater(
          c.deleteGalleryImage(original.path),
          throwsA(isA<GoogleDriveException>()),
        );
        expect(
          c.attachImageToStory(
            storyId: c.activeStory.id,
            imagePath: original.path,
          ),
          isNull,
        );
      } finally {
        unblock.complete();
      }
      await deletion;
      expect(original.existsSync(), isFalse);
      final doc = (await disk.load()).stories.firstWhere(
        (s) => s.id == c.activeStory.id,
      );
      final saved = doc.illustrations.single;
      expect(saved.id, attached.id);
      expect(saved.caption, '图一');
      expect(saved.assetHash, StoryAssets.hash(png));
      expect(doc.coverImagePath, saved.imagePath);
      expect(doc.coverIllustrationId, attached.id);
      expect(File(saved.imagePath).readAsBytesSync(), png);
      expect(await StoryAssets(disk).read(saved), png);
      await expectLater(
        c.deleteGalleryImage(saved.imagePath),
        throwsA(isA<GoogleDriveException>()),
      );
      expect(File(saved.imagePath).readAsBytesSync(), png);
    },
  );

  test(
    'batch promotes all shared references and old covers, not namesakes',
    () async {
      final a = await image('one');
      final b = await image('two');
      final unrelated = await image('three');
      final c = await open([
        story('a', a.path),
        story('b', a.path),
        story('c', b.path, coverOnly: true),
        story('d', unrelated.path),
      ]);
      expect(await c.deleteGalleryImagesBatch([a.path, b.path, b.path]), 2);
      expect(a.existsSync() || b.existsSync(), isFalse);
      final books = (await disk.load()).stories;
      final managed = p.join(
        (await disk.storyAssetDirectory()).path,
        '${StoryAssets.hash(png)}.png',
      );
      expect(books.map((s) => s.coverImagePath), [
        managed,
        managed,
        managed,
        unrelated.path,
      ]);
      expect(books.last.illustrations.single.imagePath, unrelated.path);
      expect(unrelated.readAsBytesSync(), png);
      expect(File(managed).readAsBytesSync(), png);
    },
  );

  test('disk failure refuses the entire batch, and a retry succeeds', () async {
    final a = await image('unlinked');
    final b = await image('linked');
    final c = await open([story('b', b.path)]);
    disk.full = true;
    await expectLater(
      c.deleteGalleryImagesBatch([a.path, b.path]),
      throwsA(isA<GoogleDriveException>()),
    );
    expect(c.activeStory.coverImagePath, b.path);
    expect(a.readAsBytesSync(), png);
    expect(b.readAsBytesSync(), png);
    disk.full = false;
    expect(await c.deleteGalleryImagesBatch([a.path, b.path]), 2);
    expect(File(c.activeStory.coverImagePath).readAsBytesSync(), png);
  });

  test('generated result deletion retains attached originals, even after a failed save', () async {
    final c = await open();
    final result = (await c.generateImages()).single;
    final path = await c.ensureGeneratedImageSaved(result);
    final id = c.activeStory.id;
    c.attachImageToStory(storyId: id, imagePath: path, setAsCover: true);
    expect(await c.saveNow(), isTrue);
    disk.full = true;
    await expectLater(
      c.deleteGeneratedImage(result),
      throwsA(isA<GoogleDriveException>()),
    );
    expect(File(path).readAsBytesSync(), png);
    disk.full = false;
    await c.deleteGeneratedImage(result);
    expect(File(path).existsSync(), isFalse);
    final saved = (await disk.load()).stories.firstWhere((s) => s.id == id);
    expect(File(saved.coverImagePath).readAsBytesSync(), png);
    expect(saved.illustrations.single.assetHash, StoryAssets.hash(png));
  });

  test('unreadable picture aborts a batch before any unlink', () async {
    final a = await image('first');
    final b = await image('second');
    await b.writeAsBytes([0, 1]);
    final c = await open([story('a', a.path), story('b', b.path)]);
    await expectLater(
      c.deleteGalleryImagesBatch([a.path, b.path]),
      throwsA(isA<GoogleDriveException>()),
    );
    expect(a.readAsBytesSync(), png);
    expect(b.readAsBytesSync(), [0, 1]);
    expect(c.activeStory.coverImagePath, a.path);
  });

  test(
    'case variants are rebound only when the volume resolves the same image',
    () async {
      final original = await image('real');
      final other = File(p.join(root, 'Real', p.basename(original.path)));
      final same = await other.exists();
      if (!same) await image('Real');
      final c = await open([story('case', other.path)]);
      await c.deleteGalleryImage(original.path);
      expect(original.existsSync(), isFalse);
      final doc = (await disk.load()).stories.single;
      expect(doc.coverImagePath == other.path, !same);
      expect(doc.illustrations.single.imagePath, doc.coverImagePath);
      expect(File(doc.coverImagePath).readAsBytesSync(), png);
    },
  );

  test(
    'removing a real file preserves legacy covers and pictures using links',
    () async {
      final original = await image('real');
      final alias = await Link(p.join(root, 'alias'))
          .create(original.parent.path);
      final viaDir = p.join(alias.path, p.basename(original.path));
      final viaFile = await Link(p.join(root, 'old.png')).create(original.path);
      final c = await open([
        story('alias', viaDir),
        story('cover', viaFile.path, coverOnly: true),
      ]);
      await c.deleteGalleryImage(original.path);
      expect(original.existsSync(), isFalse);
      final docs = (await disk.load()).stories;
      final saved = docs.first.illustrations.single;
      expect(saved.assetHash, StoryAssets.hash(png));
      expect(docs.map((s) => s.coverImagePath), everyElement(saved.imagePath));
      expect(File(saved.imagePath).readAsBytesSync(), png);
    },
    skip: Platform.isWindows,
  );

  test(
    'an alias cannot be used to delete a linked real gallery source',
    () async {
      final original = await image('real');
      final alias = await Link(p.join(root, 'alias'))
          .create(original.parent.path);
      final c = await open([story('real', original.path)]);
      await expectLater(
        c.deleteGalleryImage(p.join(alias.path, p.basename(original.path))),
        throwsA(isA<GoogleDriveException>()),
      );
      expect(original.readAsBytesSync(), png);
      expect(c.activeStory.coverImagePath, original.path);
    },
    skip: Platform.isWindows,
  );

  test(
    'linked directories and destination links cannot redirect a story copy',
    () async {
      final a = await image('real');
      final alias = await Link(p.join(root, 'alias')).create(a.parent.path);
      final duplicate = p.join(alias.path, p.basename(a.path));
      final c = await open([story('alias', duplicate), story('real', a.path)]);
      await expectLater(
        c.deleteGalleryImage(duplicate),
        throwsA(isA<GoogleDriveException>()),
      );
      final assets = await disk.storyAssetDirectory();
      await assets.create(recursive: true);
      final link = await Link(
        p.join(assets.path, '${StoryAssets.hash(png)}.png'),
      ).create(a.path);
      await expectLater(
        c.deleteGalleryImage(a.path),
        throwsA(isA<GoogleDriveException>()),
      );
      expect(link.existsSync(), isTrue);
      expect(a.readAsBytesSync(), png);
    },
    skip: Platform.isWindows,
  );

  test(
    'iOS update recovers verified assets and exact sandbox-relative paths only',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      String sandbox(String uuid) => p.join(
        temp.path,
        'Containers',
        'Data',
        'Application',
        uuid,
        'Documents',
        'NovelAI',
        'Output',
      );
      root = sandbox('CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC');
      final oldRoot = sandbox('DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD');
      final local = await image('kept');
      final original = await StoryAssets(disk).save(png);
      final managed = p.join(
        temp.path,
        'old',
        'StoryAssets',
        p.basename(original.path),
      );
      final badName = '${List.filled(64, '0').join()}.png';
      final bad = p.join(temp.path, 'old', 'StoryAssets', badName);
      await File(p.join(p.dirname(original.path), badName)).writeAsBytes(png);
      final namesake = p.join(oldRoot, 'other', 'scene.png');
      final foreign = p.join(
        temp.path,
        'Documents',
        'NovelAI',
        'Output',
        'kept',
        'scene.png',
      );
      final c = await open([
        story('managed', managed),
        story('gallery', p.join(oldRoot, 'kept', 'scene.png')),
        story('other', namesake),
        story('foreign', foreign),
        story('bad', bad),
      ]);
      expect(c.activeStory.coverImagePath, original.path);
      final docs = (await disk.load()).stories;
      expect(docs.first.illustrations.single.assetHash, original.hash);
      expect(docs[1].illustrations.single.imagePath, local.path);
      expect(docs.map((s) => s.coverImagePath), [
        original.path,
        local.path,
        namesake,
        foreign,
        bad,
      ]);
    },
    skip: Platform.isWindows,
  );
}
