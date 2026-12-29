import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_history.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _connected = GoogleDriveConfig(
  clientId: 'fixture',
  rootFolderId: 'root',
  accountEmail: 'one@example.invalid',
  accessToken: 'offline',
  deviceId: 'device',
  syncConfig: true,
  syncStats: true,
  autoSync: false,
);
const _preset = Preset(id: 'preset', name: 'morning', prompt: 'sea');
const _revision = DriveHistoryEntry(
  id: 'snapshot',
  timestampMs: 1,
  beforeSync: false,
  snippets: 0,
  presets: 0,
  categories: 0,
  stories: 0,
);

class _Memory extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _History extends DriveHistory {
  _History(super.storage)
    : revision = storage.buildPortableBackupJson(const AppPersistedState());

  final String revision;
  bool failBefore = false;
  bool failAfter = false;
  Future<void> Function()? onSaved;

  @override
  Future<String> read(GoogleDriveConfig drive, DriveHistoryEntry entry) async =>
      revision;

  @override
  Future<void> record(
    GoogleDriveConfig drive,
    String portableJson, {
    required bool beforeSync,
  }) async {
    if (!beforeSync) await onSaved?.call();
    if (beforeSync ? failBefore : failAfter) throw const FormatException();
  }
}

class _Drive extends GoogleDriveService {
  _Drive() : super(client: MockClient((_) => throw StateError('No network')));

  List<String> peers = [];
  Completer<void>? hold;
  void Function()? onWrite;
  bool fail = false;
  int writes = 0;

  @override
  Future<
    ({
      List<String> remotePayloads,
      String? fileId,
      GoogleDriveConfig updatedConfig,
    })
  >
  readSyncSnapshots({required GoogleDriveConfig config}) async {
    await hold?.future;
    if (fail) throw const GoogleDriveException('mock provider detail');
    return (
      remotePayloads: peers,
      fileId: null,
      updatedConfig: config.deviceId.isEmpty
          ? config.copyWith(deviceId: 'assigned')
          : config,
    );
  }

  @override
  Future<GoogleDriveConfig> writeSyncSnapshot({
    required GoogleDriveConfig config,
    required String? fileId,
    required String localPayloadJson,
    bool verifyRemote = true,
  }) async {
    writes++;
    onWrite?.call();
    return config.copyWith(lastSyncAtMs: writes);
  }

  @override
  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadStoryAsset({
    required GoogleDriveConfig config,
    required String fileId,
  }) => throw const FormatException('offline');

  @override
  Future<({List<DriveLegacyFolder> folders, GoogleDriveConfig updatedConfig})>
  scanLegacyFolders({required GoogleDriveConfig config}) async =>
      (folders: const <DriveLegacyFolder>[], updatedConfig: config);
}

void main() {
  late AppController app;
  late _Drive drive;
  late _History history;
  late _Memory storage;

  setUp(() {
    drive = _Drive();
    storage = _Memory();
    history = _History(storage);
    app = AppController(
      storage: storage,
      driveService: drive,
      driveHistory: history,
    )..updateDriveConfig(_connected);
    addTearDown(app.dispose);
  });

  test(
    'a stale client must not upload before noticing a newer local save',
    () async {
      final folder = await Directory.systemTemp.createTemp('nai-stale-client-');
      addTearDown(() => folder.delete(recursive: true));
      final file = p.join(folder.path, 'state.json');
      final stale = StorageService(customFilePath: file);
      await stale.load();
      final instance = AppController(
        storage: stale,
        driveService: drive,
        driveHistory: history,
      );
      addTearDown(instance.dispose);
      instance.updateDriveConfig(_connected);
      expect(await instance.saveNow(), isTrue);
      final writer = StorageService(customFilePath: file);
      await writer.load();
      await writer.save(
        const AppPersistedState(deletedStoryIds: {'starter-story-tavern': 50}),
      );
      final result = await instance.syncGoogleDriveNow(silent: true);
      expect(result.uploadedSnapshot, isFalse);
      expect(drive.writes, 0);
      expect(instance.stateConflict, isTrue);
      expect((await writer.load()).deletedStoryIds, {
        'starter-story-tavern': 50,
      });
    },
  );

  void conflict() {
    app.upsertPreset(_preset);
    drive.peers = [
      storage.buildPortableBackupJson(
        AppPersistedState(presets: [_preset.copyWith(prompt: 'cloud')]),
      ),
    ];
  }

  test(
    'paused conflicts survive unrelated operations and clear after a real sync',
    () async {
      conflict();
      final paused = await app.syncGoogleDriveNow(silent: true);
      expect(paused.uploadedSnapshot, isFalse);
      expect(app.driveSyncIssue, DriveSyncIssue.conflict);
      expect(drive.writes, 0);
      final message = app.driveStatusMessage;
      await app.scanLegacyDriveFolders();
      expect(app.driveStatusMessage, isNot(message));
      expect(app.driveSyncIssue, DriveSyncIssue.conflict);
      app.updateDriveConfig(app.drive.copyWith(syncStats: false));
      expect(app.driveSyncIssue, DriveSyncIssue.conflict);
      await app.syncGoogleDriveNow(resolveDetails: (_) async => null);
      expect(app.driveSyncIssue, DriveSyncIssue.conflict);
      final done = await app.syncGoogleDriveNow(
        resolveConflicts: (_) async => DriveConflictPolicy.remote,
      );
      expect(done.uploadedSnapshot, isTrue);
      expect(app.driveSyncIssue, isNull);
      expect(app.presets.single.prompt, 'cloud');
    },
  );

  test('only disabling the relevant synchronization scope clears an unresolved conflict', () async {
    conflict();
    await app.syncGoogleDriveNow(silent: true);
    app.updateDriveConfig(app.drive.copyWith(syncConfig: false));
    expect(app.driveSyncIssue, isNull);
    String usage(int count) => jsonEncode({
      'events': [
        {'id': 'usage', 'time': 123, 'count': count},
      ],
    });
    app.updateDriveConfig(_connected);
    app.importBackupJson(usage(1));
    drive.peers = [usage(2)];
    await app.syncGoogleDriveNow(silent: true);
    expect(app.driveSyncIssue, DriveSyncIssue.conflict);
    app.updateDriveConfig(app.drive.copyWith(syncConfig: false));
    expect(app.driveSyncIssue, DriveSyncIssue.conflict);
    app.updateDriveConfig(app.drive.copyWith(syncStats: false));
    expect(app.driveSyncIssue, isNull);
  });

  test('remote changes during review and local changes during upload both need a retry', () async {
    conflict();
    final result = await app.syncGoogleDriveNow(
      resolveConflicts: (_) async {
        drive.peers = [];
        return DriveConflictPolicy.local;
      },
    );
    expect(result.uploadedSnapshot, isFalse);
    expect(app.driveSyncIssue, DriveSyncIssue.retry);
    expect(drive.writes, 0);
    await app.syncGoogleDriveNow();
    expect(app.driveSyncIssue, isNull);
    drive.onWrite = () => app.upsertPreset(_preset.copyWith(prompt: 'edited'));
    expect(
      (await app.syncGoogleDriveNow(silent: true)).uploadedSnapshot,
      isFalse,
    );
    expect(app.driveSyncIssue, DriveSyncIssue.retry);
    expect(app.presets.single.prompt, 'edited');
    drive.onWrite = null;
    await app.syncGoogleDriveNow(silent: true);
    expect(app.driveSyncIssue, isNull);
  });

  test('manual and background failures are transient and do not alter exception behavior', () async {
    app.updateDriveConfig(_connected.copyWith(syncConfig: false));
    drive.fail = true;
    await expectLater(
      app.syncGoogleDriveNow(),
      throwsA(isA<GoogleDriveException>()),
    );
    expect(app.driveSyncIssue, DriveSyncIssue.failed);
    app.updateDriveConfig(app.drive.copyWith(syncStats: false));
    expect(app.driveSyncIssue, isNull);
    app.updateDriveConfig(_connected);
    expect(
      (await app.syncGoogleDriveNow(silent: true)).uploadedSnapshot,
      isFalse,
    );
    expect(app.driveSyncIssue, DriveSyncIssue.failed);
    expect(app.drive.toJson(), isNot(contains('driveSyncIssue')));
    expect(app.exportBackupJson(), isNot(contains('mock provider detail')));
    app.updateDriveConfig(
      app.drive.copyWith(accessToken: 'refreshed', uploadImages: true),
    );
    expect(app.driveSyncIssue, DriveSyncIssue.failed);
    drive.fail = false;
    await app.syncGoogleDriveNow();
    expect(app.driveSyncIssue, isNull);
  });

  test('a failed pre-sync or post-sync history write warns without failing the upload', () async {
    app.updateDriveConfig(_connected.copyWith(deviceId: ''));
    drive.peers = [
      storage.buildPortableBackupJson(
        const AppPersistedState(presets: [_preset]),
      ),
    ];
    history.failBefore = true;
    final first = await app.syncGoogleDriveNow(silent: true);
    expect(first.uploadedSnapshot, isTrue);
    expect(app.drive.deviceId, 'assigned');
    expect(app.driveSyncIssue, DriveSyncIssue.history);
    history.failBefore = false;
    await app.syncGoogleDriveNow(silent: true);
    expect(app.driveSyncIssue, isNull);
    history.failAfter = true;
    expect((await app.syncGoogleDriveNow()).uploadedSnapshot, isTrue);
    expect(app.driveSyncIssue, DriveSyncIssue.history);
    app.updateDriveConfig(app.drive.copyWith(syncConfig: false));
    expect(app.driveSyncIssue, isNull);
  });

  void missingPicture() {
    app.updateActiveStory(
      const StoryDocument(
        id: 'book',
        title: 'book',
        content: 'Opening',
        illustrations: [StoryIllustration(id: 'cover', cloudFileId: 'missing')],
      ),
    );
  }

  test('missing pictures take priority over incomplete history and clear on success', () async {
    missingPicture();
    history.failAfter = true;
    expect((await app.syncGoogleDriveNow()).uploadedSnapshot, isTrue);
    expect(app.driveSyncIssue, DriveSyncIssue.missingImages);
    app.updateDriveConfig(app.drive.copyWith(syncStats: false));
    expect(app.driveSyncIssue, DriveSyncIssue.missingImages);
    history.failAfter = false;
    app.updateActiveStory(app.activeStory.copyWith(illustrations: const []));
    await app.syncGoogleDriveNow();
    expect(app.driveSyncIssue, isNull);
  });

  test('only a successful local restore clears a paused sync', () async {
    conflict();
    await app.syncGoogleDriveNow(silent: true);
    expect(app.driveSyncIssue, DriveSyncIssue.conflict);
    history.failBefore = true;
    await expectLater(
      app.restoreDriveHistory(_revision),
      throwsFormatException,
    );
    expect(app.driveSyncIssue, DriveSyncIssue.conflict);
    history.failBefore = false;
    await app.restoreDriveHistory(_revision);
    expect(app.driveSyncIssue, isNull);
    expect(drive.writes, 0);
  });

  test(
    'account, folder and anonymous grant changes discard old issues',
    () async {
      drive.fail = true;
      for (final next in [
        _connected.copyWith(accountEmail: 'two@example.invalid'),
        _connected.copyWith(rootFolderId: 'new-folder'),
        _connected.copyWith(clientId: 'another-client'),
      ]) {
        app.updateDriveConfig(_connected);
        await app.syncGoogleDriveNow(silent: true);
        expect(app.driveSyncIssue, DriveSyncIssue.failed);
        app.updateDriveConfig(next);
        expect(app.driveSyncIssue, isNull);
      }
      app.updateDriveConfig(_connected.copyWith(accountEmail: ''));
      await app.syncGoogleDriveNow(silent: true);
      expect(app.driveSyncIssue, DriveSyncIssue.failed);
      app.updateDriveConfig(app.drive.copyWith(accessToken: 'new-grant'));
      expect(app.driveSyncIssue, isNull);
      await app.syncGoogleDriveNow(silent: true);
      await app.disconnectGoogleDrive();
      expect(app.driveSyncIssue, isNull);
    },
  );

  test(
    'late failures are ignored even after reconnecting with the same IDs',
    () async {
      drive.hold = Completer<void>();
      final pending = app.syncGoogleDriveNow(silent: true);
      await app.disconnectGoogleDrive();
      app.updateDriveConfig(_connected);
      final status = app.driveStatusMessage;
      drive.hold!.completeError(const FormatException('stale'));
      expect((await pending).uploadedSnapshot, isFalse);
      expect(app.driveSyncIssue, isNull);
      expect(app.driveStatusMessage, status);
    },
  );

  test(
    'late history and missing image results stay with the original folder',
    () async {
      missingPicture();
      final saving = Completer<void>();
      final release = Completer<void>();
      history.onSaved = () {
        saving.complete();
        return release.future;
      };
      final pending = app.syncGoogleDriveNow();
      await saving.future;
      app.updateDriveConfig(app.drive.copyWith(rootFolderId: 'elsewhere'));
      final status = app.driveStatusMessage;
      release.completeError(const FormatException());
      await pending;
      expect(app.driveSyncIssue, isNull);
      expect(app.driveStatusMessage, status);
    },
  );
}
