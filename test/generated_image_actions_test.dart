import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

class _Memory extends StorageService {
  AppPersistedState last = const AppPersistedState();
  @override
  Future<void> save(AppPersistedState state) async {
    last = state;
  }
}

class _Images extends NovelAiImageService {
  @override
  Future<List<GeneratedImageResult>> generate({
    required String token,
    required GenerationConfig config,
    StudioImages images = const StudioImages(),
  }) async => [
    GeneratedImageResult(
      bytes: Uint8List.fromList([1, 2, 3]),
      seed: 7,
      createdAt: DateTime.utc(2026),
      modelId: 'fixture',
      width: 1,
      height: 1,
      prompt: 'test',
      negativePrompt: '',
    ),
  ];
}

class _Drive extends GoogleDriveService {
  final download = Completer<Uint8List>();
  int downloads = 0;
  @override
  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadFileBytes({
    required GoogleDriveConfig config,
    required String fileId,
  }) async {
    downloads++;
    return (bytes: await download.future, updatedConfig: config);
  }

  final upload = Completer<String>();
  final deletes = <String>[];
  bool fail = false;
  void Function()? afterTrash;
  @override
  Future<({String fileId, String fileName, GoogleDriveConfig updatedConfig})>
  uploadPng({
    required GoogleDriveConfig config,
    required String relativePath,
    required Uint8List bytes,
  }) async => (
    fileId: await upload.future,
    fileName: 'same.png',
    updatedConfig: config,
  );

  @override
  Future<({List<DriveCloudImage> images, GoogleDriveConfig updatedConfig})>
  listCloudImages({required GoogleDriveConfig config, int limit = -1}) async =>
      (images: [_image('unrelated')], updatedConfig: config);

  @override
  Future<GoogleDriveConfig> deleteFile({
    required GoogleDriveConfig config,
    required String fileId,
    bool permanent = false,
  }) async {
    expect(permanent, isFalse);
    deletes.add(fileId);
    if (fail) throw const GoogleDriveException('failed');
    afterTrash?.call();
    return config;
  }
}

DriveCloudImage _image(String id) => DriveCloudImage(
  id: id,
  name: 'same.png',
  folderPath: '',
  size: 3,
  modifiedAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const config = GoogleDriveConfig(
    rootFolderId: 'root',
    accountEmail: 'a@example.test',
    accessToken: 'fixture',
    uploadImages: true,
  );
  late _Drive drive;
  late _Memory memory;
  late AppController c;
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('nai-result-');
    drive = _Drive();
    memory = _Memory();
    c = AppController(
      storage: memory,
      driveService: drive,
      imageService: _Images(),
    );
    c.updateArchiveConfig(
      ArchiveConfig(
        saveRootDir: root.path,
        dirTemplate: '',
        fileTemplate: 'same',
      ),
    );
  });
  tearDown(() async {
    c.dispose();
    await root.delete(recursive: true);
  });

  test(
    'copy and preview share the in-flight original without a second download',
    () async {
      c.updateDriveConfig(config);
      final preview = c.loadCloudImageBytes(_image('original'));
      final copy = c.loadCloudImageBytesById('original');
      expect(c.isLoadingCloudImage('original'), isTrue);
      expect(drive.downloads, 1);
      final bytes = Uint8List.fromList([1, 2, 3]);
      drive.download.complete(bytes);
      expect(await copy, same(bytes));
      expect(await preview, same(bytes));
      expect(c.isLoadingCloudImage('original'), isFalse);
    },
  );

  test(
    'trashing a pending download prevents a stale copy and cache entry',
    () async {
      c.updateDriveConfig(config);
      final pending = c.loadCloudImageBytesById('removed');
      await c.deleteCloudImage(_image('removed'));
      drive.download.complete(Uint8List.fromList([1, 2, 3]));
      expect(await pending, isNull);
      expect(c.cachedCloudImageBytes('removed'), isNull);
    },
  );

  test(
    'batch trash de-duplicates IDs and stops when Drive accounts change',
    () async {
      c.updateDriveConfig(config);
      drive.afterTrash = () => c.updateDriveConfig(
        config.copyWith(accountEmail: 'other@example.test'),
      );
      final removed = await c.trashCloudImages([
        _image('a'),
        _image('a'),
        _image('b'),
      ]);
      expect(removed, {'a'});
      expect(drive.deletes, ['a']);
    },
  );

  test(
    'manual save is shared, preserves same-name files and selection',
    () async {
      final first = (await c.generateImages()).single;
      c.updateArchiveConfig(c.archive.copyWith(autoSave: false));
      final second = (await c.generateImages()).single;
      expect(second.savedPath, isNull);
      final paths = await Future.wait([
        c.ensureGeneratedImageSaved(second),
        c.ensureGeneratedImageSaved(second),
      ]);
      expect(paths.first, paths.last);
      expect(paths.first, isNot(first.savedPath));
      expect(c.archive.autoSave, isFalse);
      expect(c.selectedResult!.savedPath, paths.first);
      expect(c.currentGeneratedImage(second), same(c.selectedResult));
      expect(c.currentGeneratedImage(first), same(first));
      expect(c.hasGeneratedCloudCopy(second), isFalse);
      expect(await c.ensureGeneratedImageSaved(second), paths.first);
      expect(root.listSync(), hasLength(2));
      c.toggleFavoriteImage(paths.first);
      c.upsertGalleryCollection(
        const GalleryCollection(id: 'one', name: 'One'),
      );
      final key = c.galleryKeyForLocalPath(paths.first);
      c.toggleImageCollection(key, 'one');
      c.selectSessionResult(1);
      await c.deleteGeneratedImage(second);
      expect(c.isFavoriteImage(paths.first), isFalse);
      expect(c.collectionIdsForImageKey(key), isEmpty);
      expect(c.selectedResult, same(first));
      expect(c.selectedResultIndex, 0);
      expect(File(first.savedPath!).existsSync(), isTrue);
      expect(File(paths.first).existsSync(), isFalse);
    },
  );

  test('a gallery delete detaches the old file before an identical result reuses its path', () async {
    final old = (await c.generateImages()).single;
    await c.deleteGalleryImage(old.savedPath!);
    expect(c.selectedResult!.savedPath, isNull);
    final fresh = (await c.generateImages()).single;
    expect(fresh.savedPath, old.savedPath);
    c.toggleFavoriteImage(fresh.savedPath!);
    await c.deleteGeneratedImage(old);
    expect(c.sessionResults.single, same(fresh));
    expect(c.isFavoriteImage(fresh.savedPath!), isTrue);
    expect(File(fresh.savedPath!).existsSync(), isTrue);
  });

  test(
    'two simultaneous saves reserve different paths even with a fixed template',
    () async {
      c.updateArchiveConfig(c.archive.copyWith(autoSave: false));
      final a = (await c.generateImages()).single;
      final b = (await c.generateImages()).single;
      final saved = await Future.wait([
        c.ensureGeneratedImageSaved(a),
        c.ensureGeneratedImageSaved(b),
      ]);
      expect(saved.toSet(), hasLength(2));
      expect(root.listSync(), hasLength(2));
      await c.deleteGeneratedImage(a);
      expect(File(saved.first).existsSync(), isFalse);
      expect(File(saved.last).existsSync(), isTrue);
    },
  );

  test(
    'concurrent deletes wait for the exact receipt, not a name/size match',
    () async {
      c.updateDriveConfig(config);
      final image = (await c.generateImages()).single;
      expect(c.hasGeneratedCloudCopy(image), isTrue);
      final a = c.deleteGeneratedImage(image);
      final b = c.deleteGeneratedImage(image);
      await Future<void>.delayed(Duration.zero);
      expect(drive.deletes, isEmpty);
      expect(File(image.savedPath!).existsSync(), isTrue);
      drive.upload.complete('receipt');
      await Future.wait([a, b]);
      expect(drive.deletes, ['receipt']);
      expect(c.sessionResults, isEmpty);
      expect(c.cachedCloudImageBytes('receipt'), isNull);
      expect(File(image.savedPath!).existsSync(), isFalse);
      expect(c.hasGeneratedCloudCopy(image), isFalse);
    },
  );

  test(
    'account switch during upload and Drive failure both keep the local copy',
    () async {
      c.updateDriveConfig(config);
      final image = (await c.generateImages()).single;
      c.updateDriveConfig(config.copyWith(accountEmail: 'b@example.test'));
      drive.upload.complete('receipt');
      await expectLater(
        c.deleteGeneratedImage(image),
        throwsA(isA<GoogleDriveException>()),
      );
      expect(drive.deletes, isEmpty);
      c.updateDriveConfig(config);
      drive.fail = true;
      await expectLater(
        c.deleteGeneratedImage(image),
        throwsA(isA<GoogleDriveException>()),
      );
      expect(c.sessionResults.single, same(image));
      expect(File(image.savedPath!).existsSync(), isTrue);
      drive.fail = false;
      await c.deleteGeneratedImage(image);
      expect(drive.deletes, ['receipt', 'receipt']);
      expect(c.sessionResults, isEmpty);
    },
  );

  test('a replacement before or during trash is kept, retry skips already removed Drive file', () async {
    c.updateDriveConfig(config);
    drive.upload.complete('receipt');
    final image = (await c.generateImages()).single;
    final file = File(image.savedPath!);
    void replace() => file.writeAsBytesSync([4, 5, 6]);
    replace();
    await expectLater(
      c.deleteGeneratedImage(image),
      throwsA(isA<GoogleDriveException>()),
    );
    expect(drive.deletes, isEmpty);
    file.writeAsBytesSync(image.bytes);
    drive.afterTrash = replace;
    await expectLater(
      c.deleteGeneratedImage(image),
      throwsA(isA<GoogleDriveException>()),
    );
    expect(file.readAsBytesSync(), [4, 5, 6]);
    expect(c.hasGeneratedCloudCopy(image), isFalse);
    expect(c.sessionResults, hasLength(1));
    file.deleteSync();
    await c.deleteGeneratedImage(image);
    expect(drive.deletes, ['receipt']);
    expect(c.sessionResults, isEmpty);
  });

  test(
    'gallery cloud deletion clears cloud favorite only and is not repeated',
    () async {
      c.updateDriveConfig(config);
      drive.upload.complete('receipt');
      final image = (await c.generateImages()).single;
      final cloud = _image('receipt');
      c.toggleFavoriteImage(image.savedPath!);
      c.toggleCloudFavorite(cloud);
      expect(c.isCloudFavorite(cloud), isTrue);
      expect(memory.last.favoriteImagePaths, contains('cloud:receipt'));
      await c.deleteCloudImage(cloud);
      expect(c.isCloudFavorite(cloud), isFalse);
      expect(c.isFavoriteImage(image.savedPath!), isTrue);
      expect(File(image.savedPath!).existsSync(), isTrue);
      await c.deleteGeneratedImage(image);
      expect(drive.deletes, ['receipt']);
    },
  );

  test(
    'unconfirmed upload blocks deletion, dismiss leaves files alone',
    () async {
      c.updateDriveConfig(config);
      final image = (await c.generateImages()).single;
      drive.upload.completeError(const GoogleDriveException('timeout'));
      await expectLater(
        c.deleteGeneratedImage(image),
        throwsA(isA<GoogleDriveException>()),
      );
      expect(c.isGeneratedUploadUnconfirmed(image), isTrue);
      expect(c.hasGeneratedCloudCopy(image), isTrue);
      c.dismissGeneratedImage(image);
      expect(c.sessionResults, isEmpty);
      expect(File(image.savedPath!).existsSync(), isTrue);
      expect(drive.deletes, isEmpty);
    },
  );
}
