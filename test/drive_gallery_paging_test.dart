import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _config = GoogleDriveConfig(
  rootFolderId: 'root-id',
  deviceId: 'test-device',
  accessToken: 'mock',
  tokenExpiresAtMs: 4000000000000,
  autoSync: false,
);

class _MemoryStorage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

http.Response _ok(Object value) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), 200);

Map<String, dynamic> _image(int index, {String parent = 'root-id'}) => {
  'id': 'image-$index',
  'name': 'sample-$index.png',
  'parents': [parent],
  'modifiedTime': DateTime.utc(2026, 1, 1, 0, index).toIso8601String(),
};

void main() {
  test(
    'full scan follows all folder and image pages before limiting',
    () async {
      var tokenAvailable = true;
      final service = GoogleDriveService(
        client: MockClient((r) async {
          if (r.url.path.endsWith('/startPageToken')) {
            return tokenAvailable
                ? _ok({'startPageToken': 'first'})
                : http.Response('', 503);
          }
          final params = r.url.queryParameters;
          final q = params['q']!;
          expect(params['fields'], contains('nextPageToken'));
          final cursor = params['pageToken'];
          if (q.contains('google-apps.folder')) {
            if (q.contains("'root-id' in parents")) {
              if (cursor == null) {
                return _ok({
                  'nextPageToken': 'more-folders',
                  'files': [
                    for (var i = 1; i <= 15; i++)
                      {'id': 'child-$i', 'name': 'folder-$i'},
                  ],
                });
              }
              expect(cursor, 'more-folders');
              return _ok({
                'files': [
                  {'id': 'child-16', 'name': '最新'},
                ],
              });
            }
            return _ok({'files': []});
          }
          if (q.contains("'root-id' in parents")) {
            final page = int.parse(cursor ?? '0');
            return _ok({
              if (page < 4) 'nextPageToken': '${page + 1}',
              'files': [for (var i = 0; i < 70; i++) _image(page * 70 + i)],
            });
          }
          if (q.contains("'child-16' in parents")) {
            return _ok({
              'files': [_image(350, parent: 'child-16'), _image(0)],
            });
          }
          return _ok({'files': []});
        }),
      );

      final all = await service.listCloudImages(config: _config);
      expect(all.images, hasLength(351));
      expect(all.images.first.folderPath, '最新');
      expect(service.lastChangesStartPageToken, 'first');
      tokenAvailable = false;
      final top = await service.listCloudImages(config: _config, limit: 2);
      expect(top.images.map((i) => i.id), ['image-350', 'image-349']);
      expect(service.lastChangesStartPageToken, isNull);
    },
  );

  test(
    'an inaccessible appDataFolder page aborts snapshot discovery',
    () async {
      final service = GoogleDriveService(
        client: MockClient((r) async {
          final params = r.url.queryParameters;
          expect(params['spaces'], 'appDataFolder');
          expect(params['q'], contains("'appDataFolder' in parents"));
          if (params['pageToken'] == 'more') return http.Response('', 503);
          return _ok({'files': [], 'nextPageToken': 'more'});
        }),
      );
      await expectLater(
        service.readSyncSnapshots(config: _config),
        throwsA(
          isA<GoogleDriveException>().having((e) => e.statusCode, 'HTTP', 503),
        ),
      );
    },
  );

  test(
    'incremental scan consumes page nine and returns its checkpoint',
    () async {
      final service = GoogleDriveService(
        client: MockClient((r) async {
          final page = int.parse(r.url.queryParameters['pageToken']!);
          return _ok({
            if (page < 9)
              'nextPageToken': '${page + 1}'
            else
              'newStartPageToken': 'done',
            'changes': [
              {'fileId': 'removed-$page', 'removed': true},
            ],
          });
        }),
      );
      final result = await service.listDriveChanges(
        config: _config,
        pageToken: '1',
      );
      expect(result.changes, hasLength(9));
      expect(result.changes.last.fileId, 'removed-9');
      expect(result.newStartPageToken, 'done');
    },
  );

  test('repeating tokens do not loop or publish partial results', () async {
    final service = GoogleDriveService(
      client: MockClient((r) async {
        return _ok({'nextPageToken': 'cycle', 'changes': [], 'files': []});
      }),
    );
    await expectLater(
      service.listDriveChanges(config: _config, pageToken: 'cycle'),
      throwsA(isA<GoogleDriveException>()),
    );
    await expectLater(
      service.listCloudImages(config: _config),
      throwsA(isA<GoogleDriveException>()),
    );
  });

  test(
    'overlapping refreshes join one scan, including after disposal',
    () async {
      final gate = Completer<void>();
      var scans = 0;
      final service = GoogleDriveService(
        client: MockClient((r) async {
          if (r.url.path.endsWith('/startPageToken')) {
            scans++;
            await gate.future;
            return _ok({'startPageToken': 'start'});
          }
          final folders = r.url.queryParameters['q']!.contains(
            'google-apps.folder',
          );
          return _ok({
            'files': [if (!folders) _image(1)],
          });
        }),
      );
      final controller = AppController(
        storage: _MemoryStorage(),
        driveService: service,
      )..updateDriveConfig(_config);
      final startup = controller.refreshCloudImages(silent: true);
      final manual = controller.refreshCloudImages();
      gate.complete();
      expect((await manual).added, 1);
      expect((await startup).added, 1);
      expect(scans, 1);
      expect(controller.isLoadingCloudImages, isFalse);

      final pending = controller.refreshCloudImages();
      controller.dispose();
      await pending;
    },
  );

  test(
    'batch download skips existing files and resumes after image 40',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'drive_gallery_batch_',
      );
      addTearDown(() => root.delete(recursive: true));
      final downloaded = <String>[];
      final service = GoogleDriveService(
        client: MockClient((r) async {
          if (r.url.path.endsWith('/startPageToken')) {
            return _ok({'startPageToken': 'first'});
          }
          if (r.url.queryParameters['alt'] == 'media') {
            downloaded.add(r.url.pathSegments.last);
            return http.Response.bytes([1, 2, 3], 200);
          }
          final folders = r.url.queryParameters['q']!.contains(
            'google-apps.folder',
          );
          if (!folders) {
            expect(r.url.queryParameters['fields'], contains('sha256Checksum'));
          }
          return _ok({
            'files': [
              if (!folders)
                for (var i = 1; i <= 43; i++)
                  {
                    ..._image(i),
                    if (i == 43)
                      'sha256Checksum': sha256.convert([42]).toString(),
                  },
            ],
          });
        }),
      );
      final controller =
          AppController(storage: _MemoryStorage(), driveService: service)
            ..updateArchiveConfig(ArchiveConfig(saveRootDir: root.path))
            ..updateDriveConfig(_config);
      addTearDown(controller.dispose);
      final existing = File(p.join(root.path, 'Drive', 'sample-43.png'));
      await existing.create(recursive: true);
      await existing.writeAsBytes([42]);

      expect(await controller.syncCloudImagesToLocal(), 40);
      expect(await controller.syncCloudImagesToLocal(), 2);
      expect(await controller.syncCloudImagesToLocal(), 0);
      expect(await existing.readAsBytes(), [42]);
      expect(downloaded, [for (var i = 42; i > 0; i--) 'image-$i']);
      expect(
        await File(p.join(root.path, 'Drive', 'sample-1.png')).readAsBytes(),
        [1, 2, 3],
      );
    },
  );
}
