import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/image_archive.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _account = GoogleDriveConfig(
  rootFolderId: 'root',
  accountEmail: 'one@example.test',
  accessToken: 'test',
  autoSync: false,
);

class _Store extends StorageService {
  _Store(String root) : super(customFilePath: p.join(root, 'state.json'));
  AppPersistedState state = const AppPersistedState();
  @override
  Future<AppPersistedState> load() async => state;
  @override
  Future<void> save(AppPersistedState next) async => state = next;
}

class _Drive extends GoogleDriveService {
  final data = {
    'a': [1, 2, 3],
    'b': [4, 5, 6],
  };
  int downloads = 0;
  var started = Completer<void>();
  Completer<void>? delay;

  final files = [
    for (final id in ['a', 'b'])
      DriveCloudImage(
        id: id,
        name: id == 'a' ? 'a:b.png' : 'a?b.png',
        folderPath: r'中文\2026',
        size: 3,
        sha256Checksum: sha256
            .convert(id == 'a' ? [1, 2, 3] : [4, 5, 6])
            .toString(),
        modifiedAt: DateTime.utc(2026),
      ),
  ];

  @override
  Future<({List<DriveCloudImage> images, GoogleDriveConfig updatedConfig})>
  listCloudImages({required GoogleDriveConfig config, int limit = -1}) async =>
      (images: files, updatedConfig: config);

  @override
  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadFileBytes({
    required GoogleDriveConfig config,
    required String fileId,
  }) async {
    downloads++;
    if (!started.isCompleted) started.complete();
    await delay?.future;
    return (bytes: Uint8List.fromList(data[fileId]!), updatedConfig: config);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Drive drive;
  late _Store store;
  late AppController app;
  AppController open() {
    final c = AppController(storage: store, driveService: drive)
      ..updateArchiveConfig(ArchiveConfig(saveRootDir: root.path))
      ..updateDriveConfig(_account);
    addTearDown(c.dispose);
    return c;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('drive_image_test_');
    addTearDown(() => root.delete(recursive: true));
    drive = _Drive();
    store = _Store(root.path);
    app = open();
  });

  test(
    'colliding names preserve both originals and resume without downloads',
    () async {
      expect(await app.syncCloudImagesToLocal(), 2);
      expect(app.galleryItems, hasLength(2));
      final first = await app.downloadCloudImageToLocal(drive.files.first);
      final last = await app.downloadCloudImageToLocal(drive.files.last);
      expect(first, p.join(root.path, 'Drive', '中文', '2026', 'a_b.png'));
      expect(last, isNot(first));
      expect(await File(first).readAsBytes(), drive.data['a']);
      expect(await File(last).readAsBytes(), drive.data['b']);
      final reopened = open();
      expect(await reopened.syncCloudImagesToLocal(), 0);
      expect(drive.downloads, 2);
      await File(first).delete();
      expect(await reopened.downloadCloudImageToLocal(drive.files.last), last);
      expect(drive.downloads, 2);
    },
  );

  test(
    'concurrent manual and batch saves never overwrite a partial local file',
    () async {
      final file = File(p.join(root.path, 'Drive', '中文', '2026', 'a_b.png'));
      await file.create(recursive: true);
      await file.writeAsBytes([42]);
      drive.delay = Completer<void>();
      final manual = app.downloadCloudImageToLocal(drive.files.first);
      await drive.started.future;
      final batch = app.syncCloudImagesToLocal();
      drive.delay!.complete();
      final path = await manual;
      await batch;
      expect(path, isNot(file.path));
      expect(await file.readAsBytes(), [42]);
      expect(await File(path).readAsBytes(), drive.data['a']);
      expect(drive.downloads, 2);
      expect(await app.syncCloudImagesToLocal(), 0);
      expect(root.listSync(recursive: true).whereType<File>(), hasLength(3));
    },
  );

  test('a failed size or checksum check never leaves a partial file', () async {
    for (final bytes in [
      <int>[],
      [1, 2],
      [3, 2, 1],
    ]) {
      drive.data['a'] = bytes;
      await expectLater(
        app.syncCloudImagesToLocal(),
        throwsA(isA<GoogleDriveException>()),
      );
      expect(root.listSync(), isEmpty);
    }
    drive.data['a'] = [1, 2, 3];
    expect(await app.syncCloudImagesToLocal(), 2);
  });

  for (final batch in [false, true]) {
    test(
      'changing accounts invalidates queued and cached downloads, batch=$batch',
      () async {
        await app.refreshCloudImages();
        await app.loadCloudImageBytes(drive.files.last);
        expect(app.cachedCloudImageBytes('b'), isNotNull);
        drive.started = Completer<void>();
        drive.delay = Completer<void>();
        final saving = batch
            ? app.syncCloudImagesToLocal()
            : app.downloadCloudImageToLocal(drive.files.first);
        await drive.started.future.timeout(const Duration(seconds: 3));
        app.updateDriveConfig(
          _account.copyWith(accountEmail: 'other@example.test'),
        );
        expect(app.cachedCloudImageBytes('b'), isNull);
        expect(app.cloudImages, isEmpty);
        drive.delay!.complete();
        await expectLater(saving, throwsA(isA<GoogleDriveException>()));
        expect(root.listSync(), isEmpty);
      },
    );
  }

  test(
    'full local scans include older favorites and explicit limits still work',
    () async {
      final old = File(p.join(root.path, 'old.png'));
      await old.writeAsBytes([1]);
      await old.setLastModified(DateTime.utc(2001));
      for (var i = 0; i < 600; i++) {
        File(p.join(root.path, '$i.png')).createSync();
      }
      app.toggleFavoriteImage(old.path);
      await app.refreshGallery();
      expect(app.galleryItems, hasLength(601));
      expect(app.galleryItems.last.isFavorite, isTrue);
      final first = await ImageArchiveService().scanGallery(
        rootDir: root.path,
        favoritePaths: {},
        limit: 1,
      );
      expect(first, hasLength(1));
    },
  );

  test('iOS favorites survive app-container moves without changing other platforms', () async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const old =
        '/private/var/mobile/Containers/Data/Application/OLD/Documents/NovelAI/Output/Drive/图.png';
    const current =
        '/private/var/mobile/Containers/Data/Application/NEW/Documents/NovelAI/Output/Drive/图.png';
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(ImageArchiveService.favoriteKey(old), old);
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    store.state = const AppPersistedState(
      favoriteImagePaths: {old, 'cloud:other'},
    );
    await app.initialize();
    expect(app.isFavoriteImage(current), true);
    expect(
      store.state.favoriteImagePaths,
      containsAll(['cloud:other', 'ios-output:Drive/图.png']),
    );
    app.setFavoriteImagesBatch([current], false);
    expect(app.isFavoriteImage(old), false);
    app.toggleFavoriteImage(current);
    expect(app.isFavoriteImage(old), true);
  });
}
