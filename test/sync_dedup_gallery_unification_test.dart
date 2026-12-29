import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';
import 'package:path/path.dart' as p;

/// Shared multi-device Google Drive backend simulator that stores one snapshot
/// per `deviceId` (`nai-desktop-sync-<deviceId>.json`) plus optional read-only
/// legacy/Chrome snapshots, closely mirroring real Google Drive behavior.
class FakeSharedDriveService extends GoogleDriveService {
  final Map<String, String> snapshotsByFileName = {};
  List<DriveCloudImage> cloudImages = [];
  Map<String, String> fakeFolderPathsById = {};
  String? fakeStartPageToken;
  List<DriveFileChange> pendingChanges = [];
  int listCloudImagesCalls = 0;
  int listDriveChangesCalls = 0;
  int fetchThumbnailCalls = 0;
  int _clock = 100000;

  @override
  Map<String, String> get lastFolderPathsById => fakeFolderPathsById;

  @override
  String? get lastChangesStartPageToken => fakeStartPageToken;

  @override
  Future<
    ({
      List<String> remotePayloads,
      String? fileId,
      GoogleDriveConfig updatedConfig,
    })
  >
  readSyncSnapshots({required GoogleDriveConfig config}) async {
    final myFile = 'nai-desktop-sync-${config.deviceId}.json';
    final peers = <String>[];
    String? myId;
    for (final entry in snapshotsByFileName.entries) {
      if (entry.key == myFile) {
        myId = entry.key;
      } else {
        peers.add(entry.value);
      }
    }
    return (remotePayloads: peers, fileId: myId, updatedConfig: config);
  }

  @override
  Future<GoogleDriveConfig> writeSyncSnapshot({
    required GoogleDriveConfig config,
    required String? fileId,
    required String localPayloadJson,
    bool verifyRemote = true,
  }) async {
    final key = fileId ?? 'nai-desktop-sync-${config.deviceId}.json';
    snapshotsByFileName[key] = localPayloadJson;
    _clock += 100;
    return config.copyWith(lastSyncAtMs: _clock);
  }

  @override
  Future<({List<DriveCloudImage> images, GoogleDriveConfig updatedConfig})>
  listCloudImages({required GoogleDriveConfig config, int limit = 240}) async {
    listCloudImagesCalls++;
    return (
      images: List<DriveCloudImage>.from(cloudImages),
      updatedConfig: config,
    );
  }

  @override
  Future<
    ({
      String newStartPageToken,
      List<DriveFileChange> changes,
      GoogleDriveConfig updatedConfig,
    })
  >
  listDriveChanges({
    required GoogleDriveConfig config,
    required String pageToken,
  }) async {
    listDriveChangesCalls++;
    final batch = List<DriveFileChange>.from(pendingChanges);
    pendingChanges.clear();
    final nextToken = 'tok-${listDriveChangesCalls + 1}';
    fakeStartPageToken = nextToken;
    return (
      newStartPageToken: nextToken,
      changes: batch,
      updatedConfig: config,
    );
  }

  @override
  Future<
    ({
      Uint8List? bytes,
      String? refreshedThumbnailLink,
      GoogleDriveConfig updatedConfig,
    })
  >
  fetchThumbnailBytes({
    required GoogleDriveConfig config,
    required String thumbnailLink,
    String? fileId,
  }) async {
    fetchThumbnailCalls++;
    return (
      bytes: Uint8List.fromList([137, 80, 78, 71, fetchThumbnailCalls]),
      refreshedThumbnailLink: null,
      updatedConfig: config,
    );
  }

  @override
  Future<({List<DriveLegacyFolder> folders, GoogleDriveConfig updatedConfig})>
  scanLegacyFolders({required GoogleDriveConfig config}) async {
    return (folders: const <DriveLegacyFolder>[], updatedConfig: config);
  }
}

GoogleDriveConfig _connectedDrive(String deviceId) => GoogleDriveConfig(
  rootFolderId: 'drive-root-1',
  rootFolderName: 'NovelAI',
  deviceId: deviceId,
  accessToken: 'mock-access-token',
  tokenExpiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
  grantedScope: GoogleDriveService.driveScope,
  accountName: 'Tester',
  accountEmail: 'tester@example.com',
  syncConfig: true,
  syncStats: true,
  autoSync: false,
  conflictPolicy: DriveConflictPolicy.ask,
);

Future<Directory> _tempDir() async {
  final dir = await Directory.systemTemp.createTemp('nai_sync_dedup_test_');
  addTearDown(() async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });
  return dir;
}

class _TestStorage extends StorageService {
  _TestStorage({required super.customFilePath}) {
    // Tear-down runs in reverse order: dispose the controller, wait for its
    // final queued save, then remove the temporary directory and state files.
    addTearDown(() => settled);
  }

  Future<void> settled = Future<void>.value();

  @override
  Future<void> save(AppPersistedState state) => settled = super.save(state);
}

void main() {
  test('Two fresh installs (PC & Phone) syncing 5 rounds stay strictly constant with 0 duplicates and 0 conflicts', () async {
    final dir = await _tempDir();
    final drive = FakeSharedDriveService();

    final pcStorage = _TestStorage(
      customFilePath: p.join(dir.path, 'pc_state.json'),
    );
    final phoneStorage = _TestStorage(
      customFilePath: p.join(dir.path, 'phone_state.json'),
    );

    final pc = AppController(storage: pcStorage, driveService: drive);
    final phone = AppController(storage: phoneStorage, driveService: drive);
    addTearDown(pc.dispose);
    addTearDown(phone.dispose);

    await pc.initialize();
    await phone.initialize();
    pc.updateDriveConfig(_connectedDrive('device-pc'));
    phone.updateDriveConfig(_connectedDrive('device-phone'));

    final initialSnippetCount = pc.snippets.length;
    final initialPresetCount = pc.presets.length;
    expect(initialSnippetCount, 6);
    expect(initialPresetCount, 1);

    for (var round = 0; round < 5; round++) {
      final r1 = await pc.syncGoogleDriveNow(silent: true);
      final r2 = await phone.syncGoogleDriveNow(silent: true);
      expect(r1.uploadedSnapshot, isTrue);
      expect(r2.uploadedSnapshot, isTrue);
      expect(pc.snippets.length, initialSnippetCount);
      expect(phone.snippets.length, initialSnippetCount);
      expect(pc.presets.length, initialPresetCount);
      expect(phone.presets.length, initialPresetCount);
    }
  });

  test('Legacy random-UUID duplicate starters, master+branch trees, and abandoned old snapshot converge cleanly to 1 copy', () async {
    final dir = await _tempDir();
    final drive = FakeSharedDriveService();

    List<Snippet> makeSet(String prefix, int ts) => [
      Snippet(
        id: '$prefix-style',
        name: '清透二次元画风',
        category: '画风',
        target: SnippetTarget.positive,
        content:
            'anime style, vibrant colors, crisp linework, luminous lighting',
        pinned: true,
        createdAt: ts,
        updatedAt: ts,
      ),
      Snippet(
        id: '$prefix-char',
        name: '示例角色·银发少女',
        category: '角色词',
        target: SnippetTarget.character,
        content: '1girl, long silver hair, clear blue eyes, gentle smile',
        pinned: true,
        branchModes: const {'服装': BranchMode.single},
        createdAt: ts,
        updatedAt: ts,
      ),
      Snippet(
        id: '$prefix-uniform',
        name: '学院风制服',
        category: '角色词',
        target: SnippetTarget.character,
        content: 'navy blazer, white shirt, red ribbon, pleated skirt',
        parentId: '$prefix-char',
        branchGroup: '服装',
        branchDefault: true,
        createdAt: ts,
        updatedAt: ts,
      ),
      Snippet(
        id: '$prefix-dress',
        name: '星空礼服',
        category: '角色词',
        target: SnippetTarget.character,
        content: 'midnight blue evening dress, starry lace, satin gloves',
        parentId: '$prefix-char',
        branchGroup: '服装',
        createdAt: ts,
        updatedAt: ts,
      ),
    ];

    // Simulate an abandoned old reinstall snapshot sitting untouched in Drive.
    drive.snapshotsByFileName['nai-desktop-sync-abandoned-old.json'] =
        StorageService().buildPortableBackupJson(
          AppPersistedState(snippets: makeSet('old', 900)),
        );

    final pcStorage = _TestStorage(customFilePath: p.join(dir.path, 'pc.json'));
    await pcStorage.save(
      AppPersistedState(
        drive: _connectedDrive('pc'),
        snippets: makeSet('pc', 1000),
      ),
    );
    final phoneStorage = _TestStorage(
      customFilePath: p.join(dir.path, 'phone.json'),
    );
    await phoneStorage.save(
      AppPersistedState(
        drive: _connectedDrive('phone'),
        snippets: makeSet('phone', 1500),
      ),
    );

    final pc = AppController(storage: pcStorage, driveService: drive);
    final phone = AppController(storage: phoneStorage, driveService: drive);
    addTearDown(pc.dispose);
    addTearDown(phone.dispose);
    await pc.initialize();
    await phone.initialize();

    // Run 4 full ping-pong sync rounds across both devices.
    for (var i = 0; i < 4; i++) {
      final r1 = await pc.syncGoogleDriveNow(silent: true);
      final r2 = await phone.syncGoogleDriveNow(silent: true);
      expect(r1.uploadedSnapshot, isTrue);
      expect(r2.uploadedSnapshot, isTrue);
    }

    expect(pc.snippets.length, 4);
    expect(phone.snippets.length, 4);

    // Canonical master & all branches share identical IDs on both devices.
    final pcIds = pc.snippets.map((s) => s.id).toSet();
    final phoneIds = phone.snippets.map((s) => s.id).toSet();
    expect(pcIds, equals(phoneIds));

    final master = pc.snippets.singleWhere((s) => s.name == '示例角色·银发少女');
    final branches = pc.snippets.where((s) => s.parentId != null).toList();
    expect(branches.length, 2);
    for (final b in branches) {
      expect(b.parentId, master.id);
    }
  });

  test('Remote backup items with empty/missing IDs never multiply across repeated syncs', () async {
    final dir = await _tempDir();
    final drive = FakeSharedDriveService();
    drive.snapshotsByFileName['nai-sync-v1-chrome.json'] = jsonEncode({
      'kind': 'novelai-assistant',
      'version': 1,
      'snippets': [
        {
          'id': '',
          'name': '无ID词块',
          'category': '画风',
          'target': 'positive',
          'content': 'painterly, impasto, soft light',
        },
      ],
      'presets': [
        {
          'id': '',
          'name': '无ID预设',
          'prompt': '1girl, starry sky',
          'model': 'nai-diffusion-4-5-full',
        },
      ],
    });

    final pcStorage = _TestStorage(customFilePath: p.join(dir.path, 'pc.json'));
    await pcStorage.save(AppPersistedState(drive: _connectedDrive('pc')));
    final pc = AppController(storage: pcStorage, driveService: drive);
    addTearDown(pc.dispose);
    await pc.initialize();

    for (var i = 0; i < 5; i++) {
      final r = await pc.syncGoogleDriveNow(silent: true);
      expect(r.uploadedSnapshot, isTrue);
    }

    expect(pc.snippets.where((s) => s.name == '无ID词块').length, 1);
    expect(pc.presets.where((p) => p.name == '无ID预设').length, 1);
  });

  test('Deleting snippets/presets/albums propagates via tombstones without zombie resurrection, and newer edits beat older tombstones', () async {
    final dir = await _tempDir();
    final drive = FakeSharedDriveService();

    final pcStorage = _TestStorage(customFilePath: p.join(dir.path, 'pc.json'));
    final phoneStorage = _TestStorage(
      customFilePath: p.join(dir.path, 'phone.json'),
    );
    await pcStorage.save(AppPersistedState(drive: _connectedDrive('pc')));
    await phoneStorage.save(AppPersistedState(drive: _connectedDrive('phone')));

    final pc = AppController(storage: pcStorage, driveService: drive);
    final phone = AppController(storage: phoneStorage, driveService: drive);
    addTearDown(pc.dispose);
    addTearDown(phone.dispose);
    await pc.initialize();
    await phone.initialize();

    // Create custom items on PC and sync to Phone.
    pc.upsertSnippet(
      const Snippet(
        id: 'custom-sn-1',
        name: '待删词块',
        category: '画风',
        target: SnippetTarget.positive,
        content: 'watercolor, pastel colors',
      ),
    );
    pc.upsertPreset(
      const Preset(id: 'custom-pr-1', name: '待删预设', prompt: 'sunset'),
    );
    final col = pc.upsertGalleryCollection(
      const GalleryCollection(id: 'custom-col-1', name: '待删相册'),
    );

    await pc.syncGoogleDriveNow(silent: true);
    await phone.syncGoogleDriveNow(silent: true);
    expect(phone.snippets.any((s) => s.id == 'custom-sn-1'), isTrue);
    expect(phone.presets.any((p) => p.id == 'custom-pr-1'), isTrue);
    expect(phone.galleryCollections.any((g) => g.id == col.id), isTrue);

    // Delete all three on PC, then sync PC -> Phone -> PC -> Phone.
    pc.deleteSnippet('custom-sn-1');
    pc.deletePreset('custom-pr-1');
    pc.deleteGalleryCollection(col.id);

    await pc.syncGoogleDriveNow(silent: true);
    await phone.syncGoogleDriveNow(silent: true);
    await pc.syncGoogleDriveNow(silent: true);
    await phone.syncGoogleDriveNow(silent: true);

    expect(pc.snippets.any((s) => s.id == 'custom-sn-1'), isFalse);
    expect(phone.snippets.any((s) => s.id == 'custom-sn-1'), isFalse);
    expect(pc.presets.any((p) => p.id == 'custom-pr-1'), isFalse);
    expect(phone.presets.any((p) => p.id == 'custom-pr-1'), isFalse);
    expect(pc.galleryCollections.any((g) => g.id == col.id), isFalse);
    expect(phone.galleryCollections.any((g) => g.id == col.id), isFalse);

    // Verify DriveSyncPlan honors Chrome inline tombstones while allowing
    // strictly newer live edits to survive.
    final chromePayload = jsonEncode({
      'kind': 'novelai-assistant',
      'snippets': [
        {'id': 'older-local', 'deleted': true, 'updatedAt': 5000},
        {'id': 'newer-local', 'deleted': true, 'updatedAt': 5000},
      ],
    });
    final plan = DriveSyncPlan(StorageService(), [chromePayload]);
    final resolved = plan.resolve(
      AppPersistedState(
        drive: _connectedDrive('pc'),
        snippets: const [
          Snippet(
            id: 'older-local',
            name: 'Old',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'old',
            updatedAt: 2000,
          ),
          Snippet(
            id: 'newer-local',
            name: 'Newer',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'edited after deletion',
            updatedAt: 9000,
          ),
        ],
      ),
      DriveConflictPolicy.ask,
    );
    expect(resolved.conflicts, 0);
    expect(resolved.state.snippets.map((s) => s.id), ['newer-local']);
  });

  test('Startup auto-deduplication cleans pre-existing duplicate snippets and duplicate same-name albums', () async {
    final dir = await _tempDir();
    final storage = _TestStorage(
      customFilePath: p.join(dir.path, 'dirty_state.json'),
    );
    await storage.save(
      const AppPersistedState(
        snippets: [
          Snippet(
            id: 'dup-1',
            name: '赛博霓虹',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'cyberpunk, neon lights, rain',
            createdAt: 100,
            updatedAt: 100,
          ),
          Snippet(
            id: 'dup-2',
            name: '赛博霓虹',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'cyberpunk,  neon lights, rain ',
            createdAt: 200,
            updatedAt: 200,
          ),
          Snippet(
            id: 'dup-3',
            name: '赛博霓虹',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'cyberpunk, neon lights, rain',
            createdAt: 300,
            updatedAt: 300,
          ),
        ],
        galleryCollections: [
          GalleryCollection(
            id: 'col-old',
            name: '精选角色',
            createdAtMs: 100,
            updatedAtMs: 100,
          ),
          GalleryCollection(
            id: 'col-dup',
            name: '精选角色',
            createdAtMs: 200,
            updatedAtMs: 200,
          ),
        ],
        galleryImageCollections: {
          'local:2026-12-26/默认/a.png': ['col-old'],
          'local:Drive/2026-12-26/默认/b.png': ['col-dup'],
        },
      ),
    );

    final c = AppController(storage: storage);
    addTearDown(c.dispose);
    await c.initialize();

    expect(c.snippets.length, 1);
    expect(c.snippets.single.id, 'dup-1');
    expect(c.galleryCollections.length, 1);
    expect(c.galleryCollections.single.id, 'col-old');
    // Both images keep their album assignment under the canonical album ID
    // and unified `path:` keys!
    expect(c.collectionIdsForImageKey('path:2026-12-26/默认/a.png'), ['col-old']);
    expect(c.collectionIdsForImageKey('path:2026-12-26/默认/b.png'), ['col-old']);
  });

  test('Local and Google Drive gallery classifications stay 100% unified across same-path, Drive/ download, legacy 12-hex folder, cross-folder match, legacy key migration, removal sync, and local deletion', () async {
    final dir = await _tempDir();
    final saveRoot = Directory(p.join(dir.path, 'Output'));

    Future<File> writeDummyPng(String relPath, int byteLen) async {
      final f = File(p.join(saveRoot.path, relPath));
      await f.parent.create(recursive: true);
      await f.writeAsBytes(List<int>.filled(byteLen, 42));
      return f;
    }

    final f1 = await writeDummyPng('2026-12-26/默认/091234_seed123_01.png', 101);
    final f2 = await writeDummyPng(
      'Drive/2026-12-26/默认/091234_seed456_02.png',
      202,
    );
    final f3 = await writeDummyPng('2026-12-26/默认/091234_seed789_03.png', 303);
    final f4 = await writeDummyPng('2026-12-26/默认/091234_seed999_04.png', 404);
    final fLegacy = await writeDummyPng(
      '2026-12-26/默认/091234_legacy_05.png',
      505,
    );

    final cloud1 = DriveCloudImage(
      id: 'drv-1',
      name: '091234_seed123_01.png',
      folderPath: '2026-12-26/默认',
      size: 101,
      modifiedAt: DateTime(2026, 12, 26, 9, 12, 34),
    );
    final cloud2 = DriveCloudImage(
      id: 'drv-2',
      name: '091234_seed456_02.png',
      folderPath: '2026-12-26/默认',
      size: 202,
      modifiedAt: DateTime(2026, 12, 26, 9, 12, 35),
    );
    // Different subfolder on Drive (e.g. uploaded earlier by Chrome), matched by (fileName, fileSize).
    final cloud3 = DriveCloudImage(
      id: 'drv-3',
      name: '091234_seed789_03.png',
      folderPath: '2026-12-26',
      size: 303,
      modifiedAt: DateTime(2026, 12, 26, 9, 12, 36),
    );
    // Legacy unmigrated 12-hex account folder on Drive.
    final cloud4 = DriveCloudImage(
      id: 'drv-4',
      name: '091234_seed999_04.png',
      folderPath: 'a1b2c3d4e5f6/2026-12-26/默认',
      size: 404,
      modifiedAt: DateTime(2026, 12, 26, 9, 12, 37),
    );
    final cloudLegacy = DriveCloudImage(
      id: 'drv-legacy-5',
      name: '091234_legacy_05.png',
      folderPath: '2026-12-26/默认',
      size: 505,
      modifiedAt: DateTime(2026, 12, 26, 9, 12, 38),
    );

    final drive = FakeSharedDriveService()
      ..cloudImages = [cloud1, cloud2, cloud3, cloud4, cloudLegacy];

    final pcStorage = _TestStorage(customFilePath: p.join(dir.path, 'pc.json'));
    // Seed a legacy `cloud:drv-legacy-5` entry from before our unification.
    await pcStorage.save(
      AppPersistedState(
        drive: _connectedDrive('pc'),
        archive: ArchiveConfig(saveRootDir: saveRoot.path),
        galleryCollections: const [
          GalleryCollection(
            id: 'col-char',
            name: '精选角色',
            createdAtMs: 100,
            updatedAtMs: 100,
          ),
          GalleryCollection(
            id: 'col-wall',
            name: '壁纸',
            createdAtMs: 101,
            updatedAtMs: 101,
          ),
        ],
        galleryImageCollections: const {
          'cloud:drv-legacy-5': ['col-char'],
        },
      ),
    );

    final phoneStorage = _TestStorage(
      customFilePath: p.join(dir.path, 'phone.json'),
    );
    await phoneStorage.save(AppPersistedState(drive: _connectedDrive('phone')));

    final pc = AppController(storage: pcStorage, driveService: drive);
    final phone = AppController(storage: phoneStorage, driveService: drive);
    addTearDown(pc.dispose);
    addTearDown(phone.dispose);

    await pc.initialize();
    await pc.refreshGallery();
    await pc.refreshCloudImages(silent: true);

    await phone.initialize();
    await phone.refreshCloudImages(silent: true);

    // 1. Legacy `cloud:drv-legacy-5` migrated automatically and matches local file!
    expect(
      pc.collectionIdsForImageKey(pc.galleryKeyForLocalPath(fLegacy.path)),
      ['col-char'],
    );
    expect(
      pc.collectionIdsForImageKey(pc.galleryKeyForCloudImage(cloudLegacy)),
      ['col-char'],
    );

    // 2. Categorize local auto-saved image -> Drive image immediately matches!
    pc.toggleImageCollection(pc.galleryKeyForLocalPath(f1.path), 'col-char');
    expect(pc.collectionIdsForImageKey(pc.galleryKeyForCloudImage(cloud1)), [
      'col-char',
    ]);

    // 3. Categorize Drive image -> local `Drive/` downloaded copy immediately matches!
    pc.toggleImageCollection(pc.galleryKeyForCloudImage(cloud2), 'col-wall');
    expect(pc.collectionIdsForImageKey(pc.galleryKeyForLocalPath(f2.path)), [
      'col-wall',
    ]);

    // 4. Cross-folder (fileName, fileSize) pair stays unified bidirectionally!
    pc.toggleImageCollection(pc.galleryKeyForLocalPath(f3.path), 'col-char');
    expect(pc.collectionIdsForImageKey(pc.galleryKeyForCloudImage(cloud3)), [
      'col-char',
    ]);

    // 5. Legacy 12-hex Drive folder path unifies directly with clean local path!
    pc.toggleImageCollection(pc.galleryKeyForLocalPath(f4.path), 'col-wall');
    expect(pc.collectionIdsForImageKey(pc.galleryKeyForCloudImage(cloud4)), [
      'col-wall',
    ]);

    // 6. Sync PC -> Phone: ALL 5 cloud images show the exact same albums on Phone!
    await pc.syncGoogleDriveNow(silent: true);
    await phone.syncGoogleDriveNow(silent: true);

    expect(
      phone.collectionIdsForImageKey(phone.galleryKeyForCloudImage(cloud1)),
      ['col-char'],
    );
    expect(
      phone.collectionIdsForImageKey(phone.galleryKeyForCloudImage(cloud2)),
      ['col-wall'],
    );
    expect(
      phone.collectionIdsForImageKey(phone.galleryKeyForCloudImage(cloud3)),
      ['col-char'],
    );
    expect(
      phone.collectionIdsForImageKey(phone.galleryKeyForCloudImage(cloud4)),
      ['col-wall'],
    );
    expect(
      phone.collectionIdsForImageKey(
        phone.galleryKeyForCloudImage(cloudLegacy),
      ),
      ['col-char'],
    );

    // 7. Removing an image from an album on Phone propagates cleanly back to PC
    //    (both PC's Drive view AND PC's Local view, including cross-folder f3!).
    await Future<void>.delayed(const Duration(milliseconds: 5));
    phone.toggleImageCollection(
      phone.galleryKeyForCloudImage(cloud1),
      'col-char',
    );
    phone.toggleImageCollection(
      phone.galleryKeyForCloudImage(cloud3),
      'col-char',
    );

    await phone.syncGoogleDriveNow(silent: true);
    await pc.syncGoogleDriveNow(silent: true);

    expect(
      pc.collectionIdsForImageKey(pc.galleryKeyForLocalPath(f1.path)),
      isEmpty,
    );
    expect(
      pc.collectionIdsForImageKey(pc.galleryKeyForCloudImage(cloud1)),
      isEmpty,
    );
    expect(
      pc.collectionIdsForImageKey(pc.galleryKeyForLocalPath(f3.path)),
      isEmpty,
    );
    expect(
      pc.collectionIdsForImageKey(pc.galleryKeyForCloudImage(cloud3)),
      isEmpty,
    );

    // 8. Deleting local cached file f2 on PC must NOT wipe cloud2's album!
    await pc.deleteGalleryImage(f2.path);
    expect(pc.collectionIdsForImageKey(pc.galleryKeyForCloudImage(cloud2)), [
      'col-wall',
    ]);
    await pcStorage.settled;
    expect(await f2.exists(), isFalse);
    final saved = await pcStorage.load();
    expect(saved.galleryImageCollections[pc.galleryKeyForCloudImage(cloud2)], [
      'col-wall',
    ]);
  });

  test('Deleting, renaming, and removing subgroups from snippet categories sync cleanly across PC & Phone without ever resurrecting', () async {
    // Missing `category` in JSON must NOT silently force `'画风'`.
    expect(
      Snippet.fromJson({'id': 'x', 'name': 'n', 'content': 'c'}).category,
      isEmpty,
    );

    final dir = await _tempDir();
    final drive = FakeSharedDriveService();
    final pcStorage = _TestStorage(
      customFilePath: p.join(dir.path, 'pc_cat.json'),
    );
    final phoneStorage = _TestStorage(
      customFilePath: p.join(dir.path, 'phone_cat.json'),
    );

    const seedCats = [
      SnippetCategory(
        name: '画风',
        target: SnippetTarget.positive,
        subgroups: ['日系', '水彩'],
      ),
      SnippetCategory(name: '负面词', target: SnippetTarget.negative),
      SnippetCategory(name: '旧分类', target: SnippetTarget.positive),
    ];
    const seedSnippets = [
      Snippet(
        id: 'sn-old-cat',
        name: '归属旧分类',
        category: '旧分类',
        target: SnippetTarget.positive,
        content: 'test tag',
        updatedAt: 1000,
      ),
      Snippet(
        id: 'sn-sub',
        name: '水彩词块',
        category: '画风',
        subgroup: '水彩',
        target: SnippetTarget.positive,
        content: 'watercolor',
        updatedAt: 1000,
      ),
    ];

    await pcStorage.save(
      AppPersistedState(
        drive: _connectedDrive('pc')
            .copyWith(conflictPolicy: DriveConflictPolicy.merge),
        categories: seedCats,
        snippets: seedSnippets,
      ),
    );
    await phoneStorage.save(
      AppPersistedState(
        drive: _connectedDrive('phone')
            .copyWith(conflictPolicy: DriveConflictPolicy.merge),
        categories: seedCats,
        snippets: seedSnippets,
      ),
    );

    final pc = AppController(storage: pcStorage, driveService: drive);
    final phone = AppController(storage: phoneStorage, driveService: drive);
    addTearDown(pc.dispose);
    addTearDown(phone.dispose);
    await pc.initialize();
    await phone.initialize();

    // PC deletes '旧分类', renames '负面词' -> '反向词', and deletes subgroup '水彩'.
    pc.deleteCategory('旧分类');
    pc.renameCategory('负面词', '反向词');
    pc.removeSubgroupFromCategory('画风', '水彩');

    // Sync back and forth 4 times across PC & Phone!
    for (var i = 0; i < 4; i++) {
      await pc.syncGoogleDriveNow(silent: true);
      await phone.syncGoogleDriveNow(silent: true);
    }

    for (final device in [pc, phone]) {
      final names = device.categories.map((c) => c.name).toList();
      expect(names, isNot(contains('旧分类')));
      expect(names, isNot(contains('负面词')));
      expect(names, contains('反向词'));
      final styleCat = device.categories.singleWhere((c) => c.name == '画风');
      expect(styleCat.subgroups, isNot(contains('水彩')));
      expect(styleCat.subgroups, contains('日系'));
      // Snippets remain preserved cleanly without resurrecting the deleted category.
      final sOld = device.snippets.singleWhere((s) => s.id == 'sn-old-cat');
      expect(sOld.category, isEmpty);
    }

    // Explicitly re-adding '旧分类' later revives it cleanly on both devices.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    pc.addCategory(
      const SnippetCategory(name: '旧分类', target: SnippetTarget.positive),
    );
    await pc.syncGoogleDriveNow(silent: true);
    await phone.syncGoogleDriveNow(silent: true);
    expect(phone.categories.map((c) => c.name), contains('旧分类'));
  });

  testWidgets(
    'Deleting the first and all categories inside Studio Category Manager dialog never crashes DropdownButtonFormField',
    (tester) async {
      tester.view.physicalSize = const Size(900, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final c = AppController();
      addTearDown(c.dispose);
      // Add a snippet in the first category ('画风') to verify confirmation dialog flow too.
      c.upsertSnippet(
        const Snippet(
          id: 's-1',
          name: '画风词',
          category: '画风',
          target: SnippetTarget.positive,
          content: 'anime style',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(c.themePreset),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => StudioLibraryPanel(controller: c),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open 「管理词块分类与子分组」 dialog.
      await tester.tap(find.byTooltip('管理分类与子分组'));
      await tester.pumpAndSettle();
      expect(find.text('管理词块分类与子分组'), findsOneWidget);

      final initialCount = c.categories.length;
      expect(initialCount, greaterThanOrEqualTo(2));

      // Delete the FIRST category (currently selected as `subParent` in DropdownButtonFormField!).
      final deleteBtns = find.byTooltip('删除分类');
      expect(deleteBtns, findsWidgets);
      await tester.tap(deleteBtns.first);
      await tester.pumpAndSettle();
      // Confirm deletion dialog for '画风' (has 1 snippet).
      await tester.tap(find.text('删除分类').last);
      await tester.pumpAndSettle();

      expect(c.categories.length, initialCount - 1);
      expect(c.categories.any((cat) => cat.name == '画风'), isFalse);
      expect(tester.takeException(), isNull);

      // Delete the next first category too (0 snippets -> deletes immediately without error).
      await tester.tap(find.byTooltip('删除分类').first);
      await tester.pumpAndSettle();
      expect(c.categories.length, initialCount - 2);
      expect(tester.takeException(), isNull);
    },
  );

  test('Cloud Gallery auto-detects Drive changes incrementally and never reloads unchanged thumbnails when thumbnailLink rotates', () async {
    final dir = await _tempDir();
    final drive = FakeSharedDriveService()
      ..fakeFolderPathsById = {
        'drive-root-1': '',
        'folder-day': '2026-12-26/默认',
      }
      ..fakeStartPageToken = 'tok-1'
      ..cloudImages = [
        DriveCloudImage(
          id: 'img-1',
          name: '01.png',
          folderPath: '2026-12-26/默认',
          size: 100,
          modifiedAt: DateTime(2026, 12, 26, 10, 0, 1),
          thumbnailLink: 'https://lh3.googleusercontent.com/t1?tok=v1=s220',
        ),
        DriveCloudImage(
          id: 'img-2',
          name: '02.png',
          folderPath: '2026-12-26/默认',
          size: 200,
          modifiedAt: DateTime(2026, 12, 26, 10, 0, 2),
          thumbnailLink: 'https://lh3.googleusercontent.com/t2?tok=v1=s220',
        ),
        DriveCloudImage(
          id: 'img-3',
          name: '03.png',
          folderPath: '2026-12-26/默认',
          size: 300,
          modifiedAt: DateTime(2026, 12, 26, 10, 0, 3),
          thumbnailLink: 'https://lh3.googleusercontent.com/t3?tok=v1=s220',
        ),
      ];

    final storage = _TestStorage(
      customFilePath: p.join(dir.path, 'cloud_inc.json'),
    );
    await storage.save(AppPersistedState(drive: _connectedDrive('pc')));
    final c = AppController(storage: storage, driveService: drive);
    addTearDown(c.dispose);
    await c.initialize();

    // Initial load: 3 images listed and 3 thumbnails fetched.
    await c.refreshCloudImages(silent: true);
    expect(c.cloudImages.length, 3);
    final initialListCalls = drive.listCloudImagesCalls;
    for (final img in c.cloudImages) {
      await c.ensureCloudThumbnailLoaded(img);
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(drive.fetchThumbnailCalls, 3);

    // Simulate Drive returning rotated thumbnailLink URLs for unchanged files!
    drive.cloudImages = [
      for (final img in drive.cloudImages)
        img.copyWith(thumbnailLink: '${img.thumbnailLink}_rotated'),
    ];
    final fullDiff = await c.refreshCloudImages(silent: true);
    expect(fullDiff.hasChanges, isFalse);
    // Unchanged images keep cached thumbnails -> 0 extra thumbnail downloads!
    for (final img in c.cloudImages) {
      expect(c.cachedCloudThumbnailBytes(img), isNotNull);
      await c.ensureCloudThumbnailLoaded(img);
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(drive.fetchThumbnailCalls, 3);

    // Simulate Drive Changes API reporting 1 new image (img-4) & 1 trashed image (img-2).
    final listCallsBeforeDelta = drive.listCloudImagesCalls;
    drive.pendingChanges = [
      const DriveFileChange(fileId: 'img-2', removed: false, trashed: true),
      DriveFileChange(
        fileId: 'img-4',
        removed: false,
        mimeType: 'image/png',
        name: '04.png',
        size: 400,
        modifiedAt: DateTime(2026, 12, 26, 10, 5, 0),
        parents: const ['folder-day'],
        thumbnailLink: 'https://lh3.googleusercontent.com/t4?tok=v1=s220',
      ),
    ];

    final delta = await c.checkCloudImagesForUpdates(silent: true, force: true);
    expect(delta.usedIncremental, isTrue);
    expect(delta.added, 1);
    expect(delta.removed, 1);
    // Zero full listCloudImages rescan needed!
    expect(drive.listCloudImagesCalls, listCallsBeforeDelta);
    expect(drive.listDriveChangesCalls, 1);
    expect(c.cloudImages.map((e) => e.id).toList(), [
      'img-4',
      'img-3',
      'img-1',
    ]);

    // Existing img-1 & img-3 stay cached; ONLY new img-4 triggers 1 thumbnail fetch!
    // Also verify thumbnail loading NEVER fires global AppController.notifyListeners()!
    var globalNotifyCount = 0;
    void onGlobalNotify() => globalNotifyCount++;
    c.addListener(onGlobalNotify);
    addTearDown(() => c.removeListener(onGlobalNotify));

    final img4 = c.cloudImages.firstWhere((e) => e.id == 'img-4');
    final thumbListenable = c.cloudThumbListenable(img4);
    var tileNotifyCount = 0;
    thumbListenable.addListener(() => tileNotifyCount++);

    for (final img in c.cloudImages) {
      await c.ensureCloudThumbnailLoaded(img);
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(drive.fetchThumbnailCalls, 4);
    expect(thumbListenable.value.bytes, isNotNull);
    expect(tileNotifyCount, greaterThanOrEqualTo(1));
    expect(globalNotifyCount, 0);
    expect(initialListCalls, greaterThanOrEqualTo(1));
  });

  test('O(1) gallery index handles 240 cloud images + 8 albums in a few milliseconds without O(N^2) slowdown', () async {
    final dir = await _tempDir();
    final drive = FakeSharedDriveService()
      ..cloudImages = [
        for (var i = 0; i < 240; i++)
          DriveCloudImage(
            id: 'c-$i',
            name: 'img_$i.png',
            folderPath: '2026-12-26/默认',
            size: 1000 + i,
            modifiedAt: DateTime(
              2026,
              12,
              26,
              10,
              0,
              0,
            ).add(Duration(seconds: i)),
            thumbnailLink: 'https://lh3.googleusercontent.com/c$i=s220',
          ),
      ];
    final cols = [
      for (var j = 0; j < 8; j++)
        GalleryCollection(
          id: 'col-$j',
          name: '相册 $j',
          createdAtMs: 100 + j,
          updatedAtMs: 100 + j,
        ),
    ];
    final assignments = <String, List<String>>{
      for (var i = 0; i < 240; i++)
        'path:2026-12-26/默认/img_$i.png': ['col-${i % 8}'],
    };
    final storage = _TestStorage(customFilePath: p.join(dir.path, 'perf.json'));
    await storage.save(
      AppPersistedState(
        drive: _connectedDrive('pc'),
        galleryCollections: cols,
        galleryImageCollections: assignments,
      ),
    );
    final c = AppController(storage: storage, driveService: drive);
    addTearDown(c.dispose);
    await c.initialize();
    await c.refreshCloudImages(silent: true);

    final sw = Stopwatch()..start();
    // Simulate 10 full gallery frames checking every image across all 8 albums.
    for (var frame = 0; frame < 10; frame++) {
      var totalHits = 0;
      for (final img in c.cloudImages) {
        final key = c.galleryKeyForCloudImage(img);
        totalHits += c.collectionIdsForImageKey(key).length;
      }
      expect(totalHits, 240);
    }
    sw.stop();
    // O(1) indexed lookups across 2,400 queries must complete far under 150ms.
    expect(sw.elapsedMilliseconds, lessThan(150));
  });
}
