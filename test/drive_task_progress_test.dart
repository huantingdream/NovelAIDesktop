import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

import 'sync_dedup_gallery_unification_test.dart' show FakeSharedDriveService;

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);
const _config = GoogleDriveConfig(
  rootFolderId: 'shared',
  deviceId: 'one',
  accessToken: 'mock',
  autoSync: false,
  uploadImages: true,
  syncConfig: true,
  syncStats: true,
  conflictPolicy: DriveConflictPolicy.ask,
);

class _Storage extends StorageService {
  _Storage({required super.customFilePath});
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Images extends NovelAiImageService {
  @override
  Future<List<GeneratedImageResult>> generate({
    required String token,
    required GenerationConfig config,
    StudioImages images = const StudioImages(),
  }) async => [
    GeneratedImageResult(
      bytes: _png,
      seed: 1,
      createdAt: DateTime.utc(2026),
      modelId: 'test',
      width: 1,
      height: 1,
      prompt: 'test',
      negativePrompt: '',
    ),
  ];
}

class _Drive extends FakeSharedDriveService {
  final transfers = <String>[];
  final uploads = <Completer<String>>[];
  final downloading = Completer<void>();
  Completer<void>? holdRead, holdDownload;

  @override
  Future<
    ({
      List<String> remotePayloads,
      String? fileId,
      GoogleDriveConfig updatedConfig,
    })
  >
  readSyncSnapshots({required GoogleDriveConfig config}) async {
    await holdRead?.future;
    return super.readSyncSnapshots(config: config);
  }

  @override
  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadStoryAsset({
    required GoogleDriveConfig config,
    required String fileId,
  }) async {
    transfers.add(fileId);
    if (fileId == 'missing') throw const FormatException();
    return (bytes: _png, updatedConfig: config);
  }

  @override
  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadFileBytes({
    required GoogleDriveConfig config,
    required String fileId,
  }) async {
    if (!downloading.isCompleted) downloading.complete();
    await holdDownload?.future;
    return (bytes: _png, updatedConfig: config);
  }

  @override
  Future<({String fileId, String fileName, GoogleDriveConfig updatedConfig})>
  uploadPng({
    required GoogleDriveConfig config,
    required String relativePath,
    required Uint8List bytes,
  }) async {
    final pending = Completer<String>();
    uploads.add(pending);
    return (
      fileId: await pending.future,
      fileName: relativePath,
      updatedConfig: config,
    );
  }
}

List<DriveTaskProgress> _track(AppController app) {
  final snapshots = <DriveTaskProgress>[];
  final progress = app.driveTaskProgress;
  progress.addListener(() => snapshots.add(progress.value));
  return snapshots;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Drive drive;
  final controllers = <AppController>[];
  setUp(() async {
    root = await Directory.systemTemp.createTemp('drive_progress_');
    drive = _Drive();
  });
  tearDown(() async {
    for (final app in controllers) {
      app.dispose();
    }
    controllers.clear();
    await root.delete(recursive: true);
  });

  AppController device([String id = 'one']) {
    final app = AppController(
      storage: _Storage(customFilePath: p.join(root.path, id, 'state.json')),
      driveService: drive,
      imageService: _Images(),
    );
    controllers.add(app);
    app.updateDriveConfig(_config.copyWith(deviceId: id));
    app.updateActiveStory(
      const StoryDocument(id: 'book', title: 'Book', content: 'Opening'),
    );
    return app;
  }

  Future<void> gallery(AppController app) async {
    app.updateArchiveConfig(
      ArchiveConfig(autoSave: false, saveRootDir: root.path),
    );
    drive.cloudImages = [
      for (final id in ['a', 'b', 'c'])
        DriveCloudImage(
          id: id,
          name: '$id.png',
          folderPath: '',
          size: _png.length,
          sha256Checksum: sha256.convert(_png).toString(),
          modifiedAt: DateTime.utc(2026),
        ),
    ];
    await app.refreshCloudImages();
    final existing = File(
      p.join(root.path, 'Drive', app.cloudImages.first.name),
    );
    await existing.create(recursive: true);
    await existing.writeAsBytes(_png);
  }

  test('Picture references report progress even when reused or unavailable, then clear on write and restore', () async {
    final app = device();
    app.updateActiveStory(
      app.activeStory.copyWith(
        illustrations: const [
          StoryIllustration(id: 'first', cloudFileId: 'art'),
          StoryIllustration(id: 'again', cloudFileId: 'art'),
          StoryIllustration(id: 'err', cloudFileId: 'missing'),
        ],
      ),
    );
    final events = _track(app);
    var appChanges = 0;
    app.addListener(() => appChanges++);
    final result = await app.syncGoogleDriveNow();
    expect(result.uploadedSnapshot, isTrue);
    expect(drive.transfers, ['art', 'missing']);
    expect(events.map((e) => e.syncPhase), [
      DriveSyncPhase.reading,
      DriveSyncPhase.merging,
      ...List.filled(4, DriveSyncPhase.pictures),
      DriveSyncPhase.writing,
      DriveSyncPhase.saving,
      DriveSyncPhase.idle,
    ]);
    final pictures = events.where(
      (e) => e.syncPhase == DriveSyncPhase.pictures,
    );
    expect(pictures.map((e) => e.storyProcessed), [0, 1, 2, 3]);
    expect(pictures.every((e) => e.storyTotal == 3), isTrue);
    expect(
      events
          .singleWhere((e) => e.syncPhase == DriveSyncPhase.writing)
          .storyTotal,
      0,
    );
    expect(appChanges, 2);
    expect(app.driveTaskProgress.value, const DriveTaskProgress());
    final revision = (await app.listDriveHistory()).first;
    events.clear();
    await app.restoreDriveHistory(revision);
    expect(events.map((e) => e.syncPhase), [
      DriveSyncPhase.restoring,
      DriveSyncPhase.backingUp,
      DriveSyncPhase.saving,
      DriveSyncPhase.idle,
    ]);
  });

  test('Conflict review reports cancellation and rechecks the peer snapshot before writing', () async {
    const item = Snippet(
      id: 'seed',
      name: 'Name',
      category: 'test',
      target: SnippetTarget.positive,
      content: 'base',
      updatedAt: 1,
    );
    final a = device(), b = device('two');
    a.upsertSnippet(item);
    b.upsertSnippet(item);
    await a.syncGoogleDriveNow();
    await b.syncGoogleDriveNow();
    a.upsertSnippet(item.copyWith(content: 'local'));
    b.upsertSnippet(item.copyWith(content: 'remote'));
    await b.syncGoogleDriveNow();
    final events = _track(a);
    final cancelled = await a.syncGoogleDriveNow(
      resolveDetails: (_) async {
        expect(a.driveTaskProgress.value.syncPhase, DriveSyncPhase.reviewing);
        return null;
      },
    );
    expect(cancelled.uploadedSnapshot, isFalse);
    expect(events.last, const DriveTaskProgress());
    events.clear();
    final done = await a.syncGoogleDriveNow(
      resolveConflicts: (_) async => DriveConflictPolicy.remote,
    );
    expect(done.uploadedSnapshot, isTrue);
    expect(events.map((e) => e.syncPhase), [
      DriveSyncPhase.reading,
      DriveSyncPhase.merging,
      DriveSyncPhase.reviewing,
      DriveSyncPhase.merging,
      DriveSyncPhase.rechecking,
      DriveSyncPhase.backingUp,
      DriveSyncPhase.writing,
      DriveSyncPhase.saving,
      DriveSyncPhase.idle,
    ]);
  });

  test('Gallery checks, queued PNGs and a snapshot progress independently, including early limits', () async {
    final app = device();
    await gallery(app);
    final events = _track(app);
    DriveTaskProgress state() => app.driveTaskProgress.value;
    drive.holdDownload = Completer<void>();
    drive.holdRead = Completer<void>();
    final sync = app.syncGoogleDriveNow();
    final files = app.syncCloudImagesToLocal(limit: 1);
    await drive.downloading.future;
    expect(state().syncPhase, DriveSyncPhase.reading);
    expect(state().galleryTotal, 3);
    expect(state().galleryChecked, 2);
    expect(state().galleryDownloaded, 0);
    await app.generateImages();
    await app.generateImages();
    expect((state().uploadTotal, state().uploadPending), (2, 2));
    drive.uploads[1].completeError(const FormatException());
    await Future<void>.delayed(Duration.zero);
    expect((state().uploadTotal, state().uploadPending), (2, 1));
    await app.generateImages();
    expect((state().uploadTotal, state().uploadPending), (3, 2));
    expect(state().galleryChecked, 2);
    drive.holdDownload!.complete();
    expect(await files, 1);
    final end = events.lastWhere((e) => e.galleryDownloaded == 1);
    expect((end.galleryChecked, end.galleryTotal), (2, 3));
    expect(
      (state().galleryChecked, state().galleryTotal, state().galleryDownloaded),
      (0, 0, 0),
    );
    expect(state().syncPhase, DriveSyncPhase.reading);
    drive.holdRead!.complete();
    expect((await sync).uploadedSnapshot, isTrue);
    expect(state().syncPhase, DriveSyncPhase.idle);
    expect((state().uploadTotal, state().uploadPending), (3, 2));
    drive.uploads[0].complete('ok-a');
    drive.uploads[2].complete('ok-b');
    await Future<void>.delayed(Duration.zero);
    expect(state(), const DriveTaskProgress());
    await app.generateImages();
    expect((state().uploadTotal, state().uploadPending), (1, 1));
    drive.uploads.last.complete('ok-c');
    await Future<void>.delayed(Duration.zero);
    expect(state(), const DriveTaskProgress());
  });

  test('Transfer errors clear only the failed operation and late replies cannot update a disposed notifier', () async {
    final app = device();
    await gallery(app);
    final events = _track(app);
    drive.holdRead = Completer<void>();
    drive.holdDownload = Completer<void>();
    final sync = app.syncGoogleDriveNow(silent: true);
    final files = app.syncCloudImagesToLocal();
    await drive.downloading.future;
    drive.holdDownload!.completeError(const FormatException());
    await expectLater(files, throwsFormatException);
    expect(app.isSyncingCloudImages, isFalse);
    expect(events.last.galleryTotal, 0);
    expect(events.last.syncPhase, DriveSyncPhase.reading);
    drive.holdRead!.completeError(const FormatException());
    expect((await sync).uploadedSnapshot, isFalse);
    expect(events.last, const DriveTaskProgress());
    drive.holdRead = Completer<void>();
    final pending = app.syncGoogleDriveNow();
    final before = app.driveTaskProgress.value;
    controllers.remove(app);
    app.dispose();
    drive.holdRead!.complete();
    expect((await pending).uploadedSnapshot, isFalse);
    expect(app.driveTaskProgress.value, same(before));
  });
}
