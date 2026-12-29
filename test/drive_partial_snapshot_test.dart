import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

const _config = GoogleDriveConfig(
  accessToken: 'mock',
  tokenExpiresAtMs: 4000000000000,
  rootFolderId: 'main',
  deviceId: 'desktop',
  syncConfig: true,
  syncStats: true,
);

http.Response _ok(Object data) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), 200);

class _SnapshotDrive {
  _SnapshotDrive({this.existing});

  http.Response? existing;
  final calls = <String>[];
  Map<String, dynamic>? uploaded;

  Future<http.Response> _respond(http.Request request) async {
    final url = request.url;
    if (request.method == 'GET' && url.path == '/drive/v3/files') {
      expect(url.queryParameters['spaces'], 'appDataFolder');
      final q = url.queryParameters['q']!;
      return _ok({
        'files': [
          if (existing != null &&
              (q.contains('name contains') ||
                  q.contains("name = 'nai-desktop-sync-desktop.json'")))
            {'id': 'self', 'name': 'nai-desktop-sync-desktop.json'},
        ],
      });
    }
    calls.add(request.method);
    if (request.method == 'GET') {
      expect(url.path, '/drive/v3/files/self');
      expect(url.queryParameters['alt'], 'media');
      return existing!;
    }
    if (request.method == 'PUT') {
      uploaded =
          jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;
      return _ok({'id': 'self'});
    }
    if (request.method == 'PATCH') {
      expect(url.path, '/upload/drive/v3/files/self');
    } else {
      expect(request.method, 'POST');
      final meta = jsonDecode(request.body) as Map;
      expect(meta['parents'], ['appDataFolder']);
      expect(meta['name'], 'nai-desktop-sync-desktop.json');
    }
    return http.Response(
      '{}',
      200,
      headers: {'location': 'https://example.com/session'},
    );
  }

  Future<void> sync(GoogleDriveConfig config, {String? local}) async {
    final service = GoogleDriveService(client: MockClient(_respond));
    final batch = await service.readSyncSnapshots(config: config);
    expect(
      batch.remotePayloads,
      existing == null ? isEmpty : equals([utf8.decode(existing!.bodyBytes)]),
    );
    expect(batch.fileId, existing == null ? isNull : 'self');
    await service.writeSyncSnapshot(
      config: batch.updatedConfig,
      fileId: batch.fileId,
      localPayloadJson:
          local ??
          StorageService().buildPortableBackupJson(const AppPersistedState()),
    );
  }
}

void main() {
  test(
    'stats-only sync keeps previous configuration, aliases and tombstones',
    () async {
      final previous = {
        'items': [
          {'id': 'p1', 'name': '旧预设'},
        ],
        'snippets': [
          {'id': 's1', 'deleted': true, 'updatedAt': 123},
        ],
        'settings': {
          'archive': {'dir': 'old-directory', 'file': 'old-name'},
          'snippetCategories': [
            {
              'name': '画风',
              'subgroups': ['水彩'],
            },
          ],
          'deletedSnippetCategories': {'已删除': 123},
          'snippetCategoryUpdatedAt': {'画风': 124},
        },
        'stories': [
          {'id': 'story1', 'content': '原有正文'},
        ],
        'galleryCollections': [
          {'id': 'a1', 'name': '相册'},
        ],
        'galleryImageCollections': {
          'a.png': ['a1'],
        },
        'galleryImageCollectionsUpdatedAt': {'a.png': 125},
      };
      final drive = _SnapshotDrive(
        existing: _ok({
          ...previous,
          'usageEvents': [
            {'id': 'old'},
          ],
          'storyEvents': [
            {'id': 'old-story'},
          ],
          'drive': {'accessToken': 'mock'},
        }),
      );
      final stats = {
        'events': [
          {'id': 'current'},
        ],
        'storyEvents': [
          {'id': 'current-story'},
        ],
      };
      await drive.sync(
        _config.copyWith(syncConfig: false),
        local: jsonEncode({
          'version': 1,
          'presets': [],
          'prefs': {
            'archive': {'dir': 'private-local'},
          },
          ...stats,
        }),
      );
      expect(drive.calls, ['GET', 'GET', 'PATCH', 'PUT']);
      expect(drive.uploaded, {'version': 1, ...previous, ...stats});
    },
  );

  test(
    'config-only sync retains old usage including the Chrome alias',
    () async {
      final usage = {
        'usageEvents': [
          {'id': 'image'},
        ],
        'storyEvents': [
          {'id': 'story'},
        ],
      };
      final drive = _SnapshotDrive(
        existing: _ok({
          ...usage,
          'items': [
            {'id': 'obsolete'},
          ],
        }),
      );
      final current = {
        'presets': [
          {'id': 'latest'},
        ],
        'prefs': {
          'archive': {'dir': 'new', 'file': 'name'},
        },
      };
      await drive.sync(
        _config.copyWith(syncStats: false),
        local: jsonEncode({...current, 'events': [], 'storyEvents': []}),
      );
      expect(drive.calls, ['GET', 'GET', 'PATCH', 'PUT']);
      expect(drive.uploaded, {...current, ...usage});
    },
  );

  test(
    'new stats-only snapshot omits local archive templates and config',
    () async {
      final drive = _SnapshotDrive();
      await drive.sync(_config.copyWith(syncConfig: false));
      expect(drive.calls, ['POST', 'PUT']);
      expect(
        drive.uploaded!.keys,
        unorderedEquals([
          'kind',
          'source',
          'version',
          'exportedAt',
          'updatedAt',
          'events',
        ]),
      );
    },
  );

  test(
    'full sync verifies an unconfirmed device snapshot before writing',
    () async {
      final drive = _SnapshotDrive(existing: _ok({'presets': []}));
      await drive.sync(_config);
      expect(drive.calls, ['GET', 'GET', 'PATCH', 'PUT']);
      expect(drive.uploaded, contains('prefs'));
      expect(drive.uploaded, contains('events'));
    },
  );

  test(
    'unreadable existing snapshot stops a partial sync before writing',
    () async {
      for (final response in [
        http.Response('unavailable', 503),
        http.Response('{', 200),
        _ok([]),
        _ok({'unexpected': []}),
      ]) {
        final drive = _SnapshotDrive(existing: response);
        await expectLater(
          drive.sync(_config.copyWith(syncStats: false)),
          throwsA(isA<GoogleDriveException>()),
        );
        expect(drive.calls, ['GET']);
      }
    },
  );

  test('migration never trashes a folder on a failed or incomplete emptiness check', () async {
    for (final response in [
      http.Response('unavailable', 503),
      _ok({'files': [], 'incompleteSearch': true}),
      _ok({}),
      _ok({'files': [], 'nextPageToken': 'more'}),
    ]) {
      var checked = false;
      var checkedNext = false;
      final service = GoogleDriveService(
        client: MockClient((request) async {
          expect(request.method, 'GET');
          final query = request.url.queryParameters;
          if (query['pageSize'] == '1') {
            checked = true;
            if (query['pageToken'] == 'more') {
              checkedNext = true;
              return _ok({
                'files': [
                  {'id': 'concurrent-upload'},
                ],
              });
            }
            return response;
          }
          final q = query['q']!;
          return _ok({
            'files': [
              if (q.contains("'main' in parents"))
                {
                  'id': 'legacy',
                  'name': 'abcdef123456',
                  'parents': ['main'],
                },
            ],
          });
        }),
      );
      final migration = service.migrateLegacyFolders(config: _config);
      if (response.body.contains('nextPageToken')) {
        expect((await migration).trashedEmptyFolders, 0);
        expect(checkedNext, isTrue);
      } else {
        await expectLater(migration, throwsA(isA<GoogleDriveException>()));
      }
      expect(checked, isTrue);
    }
  });

  test('config-only sync tracks ownConfigDigest and revisits snapshot when stats sync turns back on', () async {
    String? storedMain;
    final client = MockClient((request) async {
      final url = request.url;
      if (request.method == 'GET' && url.path == '/drive/v3/files') {
        final q = url.queryParameters['q']!;
        final matchesMain =
            storedMain != null &&
            (q.contains('name contains') ||
                q.contains("name = 'nai-desktop-sync-desktop.json'"));
        return _ok({
          'files': [
            if (matchesMain)
              {'id': 'self', 'name': 'nai-desktop-sync-desktop.json'},
          ],
        });
      }
      if (request.method == 'GET' && url.path == '/drive/v3/files/self') {
        return http.Response.bytes(utf8.encode(storedMain!), 200);
      }
      if (request.method == 'POST' || request.method == 'PATCH') {
        return http.Response(
          '{}',
          200,
          headers: {'location': 'https://example.com/session'},
        );
      }
      if (request.method == 'PUT') {
        storedMain = utf8.decode(request.bodyBytes);
        return _ok({'id': 'self'});
      }
      throw StateError('Unexpected request: ${request.method} $url');
    });

    final service = GoogleDriveService(client: client);
    final configOnly = _config.copyWith(
      syncConfig: true,
      syncStats: false,
      conflictPolicy: DriveConflictPolicy.remote,
    );
    final firstPayload = StorageService().buildPortableBackupJson(
      const AppPersistedState(),
    );
    final firstRead = await service.readSyncSnapshots(config: configOnly);
    final saved1 = await service.writeSyncSnapshot(
      config: firstRead.updatedConfig,
      fileId: firstRead.fileId,
      localPayloadJson: firstPayload,
    );
    expect(saved1.ownConfigDigest, isNotEmpty);
    expect(saved1.ownConfigScope, 'config');

    // On the next config-only sync, our own snapshot MUST be skipped so
    // DriveConflictPolicy.remote cannot revert local edits or deletions.
    final secondRead = await service.readSyncSnapshots(config: saved1);
    expect(secondRead.remotePayloads, isEmpty);
    expect(secondRead.fileId, 'self');

    // When stats sync is turned back on, the scope no longer covers both
    // sections so the previous snapshot MUST be revisited once.
    final fullConfig = saved1.copyWith(syncStats: true);
    final fullRead = await service.readSyncSnapshots(config: fullConfig);
    expect(fullRead.remotePayloads, hasLength(1));
    final savedFull = await service.writeSyncSnapshot(
      config: fullRead.updatedConfig,
      fileId: fullRead.fileId,
      localPayloadJson: firstPayload,
    );
    expect(savedFull.ownConfigScope, isEmpty);
    expect(savedFull.ownConfigDigest, isNotEmpty);
  });
}
