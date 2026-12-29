import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

class _FakeAppDataDrive extends GoogleDriveService {
  _FakeAppDataDrive()
    : super(client: MockClient((_) => throw StateError('No network')));

  final Map<String, String> remoteFiles = {};
  final List<String> operations = [];
  Completer<void>? holdWrite;
  int readCalls = 0;
  int writeCalls = 0;
  int directWrites = 0;
  int maxConcurrentWrites = 0;
  int _activeWrites = 0;
  int _clock = 1000;

  @override
  Future<
    ({
      List<String> remotePayloads,
      String? fileId,
      GoogleDriveConfig updatedConfig,
    })
  >
  readSyncSnapshots({required GoogleDriveConfig config}) async {
    readCalls++;
    operations.add('READ');
    final myName = 'nai-desktop-sync-${config.deviceId}.json';
    final peers = <String>[];
    String? myId;
    for (final e in remoteFiles.entries) {
      if (e.key == myName) {
        myId = 'file-${e.key}';
      } else {
        peers.add(e.value);
      }
    }
    return (
      remotePayloads: peers,
      fileId: myId,
      updatedConfig: config.copyWith(configFileId: myId ?? ''),
    );
  }

  @override
  Future<GoogleDriveConfig> writeSyncSnapshot({
    required GoogleDriveConfig config,
    required String? fileId,
    required String localPayloadJson,
    bool verifyRemote = true,
  }) async {
    writeCalls++;
    if (!verifyRemote) directWrites++;
    _activeWrites++;
    if (_activeWrites > maxConcurrentWrites) {
      maxConcurrentWrites = _activeWrites;
    }
    operations.add(verifyRemote ? 'WRITE_FULL' : 'WRITE_DIRECT');
    try {
      await holdWrite?.future;
      final name = 'nai-desktop-sync-${config.deviceId}.json';
      final savedId = fileId ?? 'file-$name';
      remoteFiles[name] = localPayloadJson;
      _clock += 100;
      return config.copyWith(configFileId: savedId, lastSyncAtMs: _clock);
    } finally {
      _activeWrites--;
    }
  }

  @override
  Future<({List<DriveCloudImage> images, GoogleDriveConfig updatedConfig})>
  listCloudImages({required GoogleDriveConfig config, int limit = -1}) async =>
      (images: const <DriveCloudImage>[], updatedConfig: config);

  @override
  Future<({List<DriveLegacyFolder> folders, GoogleDriveConfig updatedConfig})>
  scanLegacyFolders({required GoogleDriveConfig config}) async =>
      (folders: const <DriveLegacyFolder>[], updatedConfig: config);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OAuth scopes', () {
    test('driveScope contains drive.file and drive.appdata', () {
      final scopes = GoogleDriveService.driveScope.split(' ').toSet();
      expect(scopes, contains('https://www.googleapis.com/auth/drive.file'));
      expect(scopes, contains('https://www.googleapis.com/auth/drive.appdata'));
      expect(scopes, isNot(contains('https://www.googleapis.com/auth/drive')));
    });

    test('GoogleDriveConfig scope helpers distinguish capabilities', () {
      const both = GoogleDriveConfig(
        grantedScope:
            'https://www.googleapis.com/auth/drive.file '
            'https://www.googleapis.com/auth/drive.appdata',
      );
      expect(both.hasDriveFileScope, isTrue);
      expect(both.hasAppDataScope, isTrue);
      expect(both.hasRequiredScopes, isTrue);
      expect(both.hasFullDriveScope, isFalse);

      const legacyFull = GoogleDriveConfig(
        grantedScope: 'https://www.googleapis.com/auth/drive',
      );
      expect(legacyFull.hasDriveFileScope, isTrue);
      expect(legacyFull.hasAppDataScope, isFalse);
      expect(legacyFull.hasRequiredScopes, isFalse);
      expect(legacyFull.hasFullDriveScope, isTrue);

      const empty = GoogleDriveConfig(grantedScope: '');
      expect(empty.hasDriveFileScope, isFalse);
      expect(empty.hasAppDataScope, isFalse);
      expect(empty.hasRequiredScopes, isFalse);
    });
  });

  group('Storage split & fileId reuse', () {
    const baseConfig = GoogleDriveConfig(
      accessToken: 'tok',
      tokenExpiresAtMs: 4000000000000,
      rootFolderId: 'images-root',
      rootFolderName: 'NovelAI',
      deviceId: 'dev1',
      grantedScope: GoogleDriveService.driveScope,
      syncConfig: true,
      syncStats: true,
      autoSync: true,
    );

    test('uploadPng writes to visible root while config writes to appDataFolder and reuses fileId without listing', () async {
      final requests = <String>[];
      final createdParents = <String, List<dynamic>>{};
      final files = <String, String>{};
      final service = GoogleDriveService(
        client: MockClient((req) async {
          requests.add('${req.method} ${req.url.path}');
          if (req.method == 'GET' && req.url.path == '/drive/v3/files') {
            final spaces = req.url.queryParameters['spaces'];
            final q = req.url.queryParameters['q'] ?? '';
            if (spaces == 'appDataFolder') {
              expect(q, contains("'appDataFolder' in parents"));
              return http.Response(
                jsonEncode({
                  'files': [
                    for (final e in files.entries)
                      if (q.contains("name = '${e.key}'"))
                        {'id': 'app-id-${e.key}', 'name': e.key},
                  ],
                }),
                200,
              );
            }
            expect(spaces, 'drive');
            return http.Response('{"files":[]}', 200);
          }
          if (req.method == 'POST' &&
              req.url.path == '/upload/drive/v3/files') {
            final meta = jsonDecode(req.body) as Map<String, dynamic>;
            final name = meta['name'] as String;
            createdParents[name] = meta['parents'] as List<dynamic>;
            return http.Response(
              '{}',
              200,
              headers: {'location': 'https://example.invalid/upload/$name'},
            );
          }
          if (req.method == 'PATCH' &&
              req.url.path.startsWith('/upload/drive/v3/files/')) {
            final id = req.url.pathSegments.last;
            return http.Response(
              '{}',
              200,
              headers: {'location': 'https://example.invalid/update/$id'},
            );
          }
          if (req.method == 'PUT') {
            final seg = req.url.pathSegments.last;
            if (req.url.path.startsWith('/upload/')) {
              files[seg] = utf8.decode(req.bodyBytes);
              return http.Response(jsonEncode({'id': 'app-id-$seg'}), 200);
            }
            return http.Response(jsonEncode({'id': seg}), 200);
          }
          return http.Response('unexpected ${req.method} ${req.url}', 500);
        }),
      );

      // 1. Upload PNG goes to visible `images-root`.
      await service.uploadPng(
        config: baseConfig,
        relativePath: 'gen.png',
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(createdParents['gen.png'], ['images-root']);

      // 2. First config snapshot creates inside `appDataFolder`.
      final first = await service.writeSyncSnapshot(
        config: baseConfig,
        fileId: null,
        localPayloadJson: '{"presets":[]}',
      );
      expect(createdParents['nai-desktop-sync-dev1.json'], ['appDataFolder']);
      expect(first.configFileId, 'app-id-nai-desktop-sync-dev1.json');

      // 3. Direct incremental update reuses `configFileId` with ZERO list calls.
      requests.clear();
      await service.writeSyncSnapshot(
        config: first,
        fileId: first.configFileId,
        localPayloadJson: '{"presets":[{"id":"p1","name":"Updated"}]}',
        verifyRemote: false,
      );
      expect(
        requests.where((r) => r.startsWith('GET /drive/v3/files')),
        isEmpty,
      );
      expect(
        requests,
        contains('PATCH /upload/drive/v3/files/${first.configFileId}'),
      );
    });

    test(
      'direct update recovers from 404 by recreating file in appDataFolder',
      () async {
        final createdParents = <List<dynamic>>[];
        var patchReturned404 = false;
        final service = GoogleDriveService(
          client: MockClient((req) async {
            if (req.method == 'PATCH' &&
                req.url.path == '/upload/drive/v3/files/stale-id') {
              patchReturned404 = true;
              return http.Response(
                '{"error":{"message":"File not found"}}',
                404,
              );
            }
            if (req.method == 'GET' && req.url.path == '/drive/v3/files') {
              expect(req.url.queryParameters['spaces'], 'appDataFolder');
              return http.Response('{"files":[]}', 200);
            }
            if (req.method == 'POST' &&
                req.url.path == '/upload/drive/v3/files') {
              final meta = jsonDecode(req.body) as Map<String, dynamic>;
              createdParents.add(meta['parents'] as List<dynamic>);
              return http.Response(
                '{}',
                200,
                headers: {
                  'location': 'https://example.invalid/create/${meta['name']}',
                },
              );
            }
            if (req.method == 'PUT') {
              return http.Response('{"id":"new-file-id"}', 200);
            }
            return http.Response('unexpected', 500);
          }),
        );

        final updated = await service.writeSyncSnapshot(
          config: baseConfig.copyWith(configFileId: 'stale-id'),
          fileId: 'stale-id',
          localPayloadJson: '{"presets":[]}',
          verifyRemote: false,
        );
        expect(patchReturned404, isTrue);
        expect(createdParents, [
          ['appDataFolder'],
        ]);
        expect(updated.configFileId, 'new-file-id');
      },
    );
  });

  group('Rate limit exponential backoff', () {
    test('retries 429 and rate-limit 403 with increasing delays and honors Retry-After', () async {
      final delays = <Duration>[];
      var calls = 0;
      final service = GoogleDriveService(
        random: Random(0),
        sleep: (d) async => delays.add(d),
        client: MockClient((req) async {
          calls++;
          if (calls == 1) {
            return http.Response(
              '{"error":{"message":"Too many requests"}}',
              429,
              headers: {'retry-after': '1'},
            );
          }
          if (calls == 2) {
            return http.Response(
              '{"error":{"errors":[{"reason":"userRateLimitExceeded"}]}}',
              403,
            );
          }
          return http.Response('{"files":[]}', 200);
        }),
      );

      final batch = await service.readSyncSnapshots(
        config: const GoogleDriveConfig(
          accessToken: 'tok',
          tokenExpiresAtMs: 4000000000000,
          rootFolderId: 'root',
          deviceId: 'dev1',
        ),
      );
      expect(batch.remotePayloads, isEmpty);
      expect(calls, 3);
      expect(delays, hasLength(2));
      expect(delays[0].inMilliseconds, greaterThanOrEqualTo(1000));
      expect(delays[1].inMilliseconds, greaterThanOrEqualTo(1000));
    });

    test('does not retry non-rate-limit 403 insufficientPermissions', () async {
      final delays = <Duration>[];
      var calls = 0;
      final service = GoogleDriveService(
        sleep: (d) async => delays.add(d),
        client: MockClient((req) async {
          calls++;
          return http.Response(
            '{"error":{"errors":[{"reason":"insufficientPermissions"}]}}',
            403,
          );
        }),
      );

      await expectLater(
        service.readSyncSnapshots(
          config: const GoogleDriveConfig(
            accessToken: 'tok',
            tokenExpiresAtMs: 4000000000000,
            rootFolderId: 'root',
            deviceId: 'dev1',
          ),
        ),
        throwsA(
          isA<GoogleDriveException>().having(
            (e) => e.statusCode,
            'statusCode',
            403,
          ),
        ),
      );
      expect(calls, 1);
      expect(delays, isEmpty);
    });
  });

  group('Event-driven debounced sync in AppController', () {
    late Directory temp;
    late _FakeAppDataDrive drive;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('drive_appdata_sync_');
      drive = _FakeAppDataDrive();
    });

    tearDown(() async {
      await temp.delete(recursive: true);
    });

    Future<AppController> openController({
      GoogleDriveConfig? initialDrive,
      Duration debounce = const Duration(milliseconds: 60),
    }) async {
      final storage = StorageService(
        customFilePath: p.join(temp.path, 'state.json'),
      );
      if (initialDrive != null) {
        await storage.save(AppPersistedState(drive: initialDrive));
      }
      final app = AppController(
        storage: storage,
        driveService: drive,
        driveUploadDebounce: debounce,
      );
      await app.initialize();
      return app;
    }

    test('pulls once on startup and skips re-upload when unchanged', () async {
      final initial = const GoogleDriveConfig(
        accessToken: 'tok',
        tokenExpiresAtMs: 4000000000000,
        rootFolderId: 'root',
        accountEmail: 'user@example.com',
        deviceId: 'devA',
        grantedScope: GoogleDriveService.driveScope,
        syncConfig: true,
        autoSync: true,
        conflictPolicy: DriveConflictPolicy.merge,
      );
      final app = await openController(initialDrive: initial);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(drive.readCalls, 1);
      expect(drive.writeCalls, 1);
      expect(app.drive.configFileId, 'file-nai-desktop-sync-devA.json');
      await app.saveNow();
      app.dispose();

      // Restart with same unchanged local state -> pulls once, skips upload.
      final storage = StorageService(
        customFilePath: p.join(temp.path, 'state.json'),
      );
      final reopened = AppController(
        storage: storage,
        driveService: drive,
        driveUploadDebounce: const Duration(milliseconds: 60),
      );
      drive.readCalls = 0;
      drive.writeCalls = 0;
      await reopened.initialize();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(drive.readCalls, 1);
      expect(drive.writeCalls, 0);
      await reopened.saveNow();
      reopened.dispose();
    });

    test(
      'coalesces rapid edits into one debounced direct upload and skips revert',
      () async {
        final initial = const GoogleDriveConfig(
          accessToken: 'tok',
          tokenExpiresAtMs: 4000000000000,
          rootFolderId: 'root',
          accountEmail: 'user@example.com',
          deviceId: 'devB',
          grantedScope: GoogleDriveService.driveScope,
          syncConfig: true,
          autoSync: true,
          conflictPolicy: DriveConflictPolicy.merge,
        );
        final app = await openController(
          initialDrive: initial,
          debounce: const Duration(milliseconds: 80),
        );
        try {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          drive.readCalls = 0;
          drive.writeCalls = 0;
          drive.directWrites = 0;

          // Rapid multiple edits -> debounced into a single direct upload.
          app.upsertPreset(const Preset(id: 'p1', name: 'One', prompt: 'sky'));
          app.upsertPreset(const Preset(id: 'p1', name: 'Two', prompt: 'sea'));
          app.upsertPreset(
            const Preset(id: 'p1', name: 'Three', prompt: 'stars'),
          );
          await app.saveNow();
          expect(app.isDriveConfigDirty, isTrue);
          await Future<void>.delayed(const Duration(milliseconds: 220));
          expect(drive.readCalls, 0);
          expect(drive.writeCalls, 1);
          expect(drive.directWrites, 1);
          expect(app.isDriveConfigDirty, isFalse);

          // Edit and revert back to exact synced content before debounce fires -> skipped.
          drive.writeCalls = 0;
          app.upsertPreset(
            const Preset(id: 'p1', name: 'Temp', prompt: 'temp'),
          );
          app.upsertPreset(
            const Preset(id: 'p1', name: 'Three', prompt: 'stars'),
          );
          await app.saveNow();
          await Future<void>.delayed(const Duration(milliseconds: 220));
          expect(drive.writeCalls, 0);
          expect(app.isDriveConfigDirty, isFalse);
        } finally {
          await app.saveNow();
          app.dispose();
        }
      },
    );

    test(
      'in-flight lock prevents concurrent uploads and schedules follow-up',
      () async {
        final initial = const GoogleDriveConfig(
          accessToken: 'tok',
          tokenExpiresAtMs: 4000000000000,
          rootFolderId: 'root',
          accountEmail: 'user@example.com',
          deviceId: 'devC',
          grantedScope: GoogleDriveService.driveScope,
          syncConfig: true,
          autoSync: true,
          conflictPolicy: DriveConflictPolicy.merge,
        );
        final app = await openController(
          initialDrive: initial,
          debounce: const Duration(milliseconds: 40),
        );
        try {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          drive.writeCalls = 0;
          drive.maxConcurrentWrites = 0;

          final gate = Completer<void>();
          drive.holdWrite = gate;

          app.upsertPreset(const Preset(id: 'p1', name: 'First', prompt: 'a'));
          await app.saveNow();
          await Future<void>.delayed(const Duration(milliseconds: 120));
          expect(drive.writeCalls, 1);

          // Edit again while the first upload is still in flight.
          app.upsertPreset(const Preset(id: 'p1', name: 'Second', prompt: 'b'));
          await app.saveNow();
          await Future<void>.delayed(const Duration(milliseconds: 120));
          expect(drive.writeCalls, 1);
          expect(drive.maxConcurrentWrites, 1);

          // Release first upload -> follow-up debounced upload runs automatically.
          drive.holdWrite = null;
          gate.complete();
          await Future<void>.delayed(const Duration(milliseconds: 180));
          expect(drive.writeCalls, 2);
          expect(drive.maxConcurrentWrites, 1);
          expect(app.isDriveConfigDirty, isFalse);
        } finally {
          await app.saveNow();
          app.dispose();
        }
      },
    );
  });
}
