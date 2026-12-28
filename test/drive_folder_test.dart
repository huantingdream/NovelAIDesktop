import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';

void main() {
  const previous = GoogleDriveConfig(
    accessToken: 'mock',
    tokenExpiresAtMs: 4000000000000,
    rootFolderId: 'old-account-folder',
    rootFolderName: 'NovelAI/d7a3e7b502b7',
    owner: 'd7a3e7b502b78084c09e61e951ab3c92',
    deviceId: 'desktop',
  );

  test(
    'bindRootFolder binds directly to NovelAI/ and clears legacy owner',
    () async {
      final uploads = <String>[];
      final service = GoogleDriveService(
        client: MockClient((r) async {
          http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
          if (r.method == 'POST') {
            final body = jsonDecode(r.body);
            expect(body['parents'], ['root-populated']);
            uploads.add(body['name']);
            return http.Response(
              '{}',
              200,
              headers: {'location': 'https://www.googleapis.com/upload/test'},
            );
          }
          if (r.method == 'PUT') {
            return ok({'id': 'done'});
          }
          final q = r.url.queryParameters['q'] ?? '';
          if (q.contains("'root' in parents")) {
            expect(q, contains("name = 'NovelAI'"));
            return ok({
              'files': [
                {'id': 'root-empty'},
                {'id': 'root-populated'},
              ],
            });
          }
          if (q.contains("'root-empty' in parents")) {
            return ok({'files': []});
          }
          if (q.contains("'root-populated' in parents") &&
              !q.contains('name =')) {
            return ok({
              'files': [
                {'id': 'some-file'},
              ],
            });
          }
          return ok({'files': []});
        }),
      );

      final config = await service.bindRootFolder(previous);
      expect(config.isConnected, isTrue);
      expect(config.owner, isEmpty);
      expect(config.rootFolderName, 'NovelAI');
      expect(config.folderPath, 'NovelAI');
      expect(config.rootFolderId, 'root-populated');

      await service.writeSyncSnapshot(
        config: config,
        fileId: null,
        localPayloadJson: '{"presets":[]}',
      );
      await service.uploadPng(
        config: config,
        relativePath: 'sample.png',
        bytes: Uint8List(2),
      );
      expect(uploads, ['nai-desktop-sync-desktop.json', 'sample.png']);
    },
  );

  test('readSyncSnapshots reads unmigrated Chrome folders and refuses incomplete peer data', () async {
    var corrupt = false;
    final service = GoogleDriveService(
      client: MockClient((r) async {
        http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
        if (r.url.queryParameters['alt'] == 'media') {
          if (r.url.path.endsWith('/corrupt')) {
            return http.Response('{not valid json', 200);
          }
          return ok({'schema': 1, 'items': []});
        }
        final q = r.url.queryParameters['q'] ?? '';
        if (q.contains("mimeType = 'application/vnd.google-apps.folder'")) {
          return ok({
            'files': [
              {'id': 'legacy-1', 'name': 'd7a3e7b502b7'},
              {'id': 'date-1', 'name': '2026-12-25'},
            ],
          });
        }
        if (q.contains("'root-novelai' in parents")) {
          return ok({
            'files': [
              {'id': 'self', 'name': 'nai-desktop-sync-desktop.json'},
              if (corrupt) {'id': 'corrupt', 'name': 'nai-sync-v1-bad.json'},
            ],
          });
        }
        if (q.contains("'legacy-1' in parents")) {
          return ok({
            'files': [
              {'id': 'chrome', 'name': 'nai-sync-v1-chrome.json'},
            ],
          });
        }
        return ok({'files': []});
      }),
    );
    final cfg = previous.copyWith(
      owner: '',
      rootFolderName: 'NovelAI',
      rootFolderId: 'root-novelai',
    );
    final batch = await service.readSyncSnapshots(config: cfg);
    expect(batch.fileId, 'self');
    expect(jsonDecode(batch.remotePayloads.single), {'schema': 1, 'items': []});
    corrupt = true;
    await expectLater(
      service.readSyncSnapshots(config: cfg),
      throwsA(isA<GoogleDriveException>()),
    );
  });

  test('migrateLegacyFolders moves files & folders, merges colliding folders, renames colliding files and trashes empty sources', () async {
    // Simulated Drive tree:
    // root
    //  ├─ root-main ("NovelAI")
    //  │   ├─ f-date-main ("2026-12-25", folder)
    //  │   │   └─ img-existing ("a.png")
    //  │   ├─ snap-self-old ("nai-desktop-sync-desktop.json", 2026-01-01)
    //  │   └─ legacy-a ("d7a3e7b502b7", folder)
    //  │       ├─ f-date-legacy ("2026-12-25", folder)
    //  │       │   ├─ img-collide ("a.png")
    //  │       │   └─ img-unique ("b.png")
    //  │       ├─ f-new-date ("2026-12-26", folder)
    //  │       ├─ snap-chrome ("nai-sync-v1-chrome.json")
    //  │       └─ snap-self-new ("nai-desktop-sync-desktop.json", 2026-12-25)
    //  └─ root-dup ("NovelAI", duplicate root)
    //      └─ img-dup ("extra.png")
    final parents = <String, String>{
      'root-main': 'root',
      'root-dup': 'root',
      'f-date-main': 'root-main',
      'img-existing': 'f-date-main',
      'snap-self-old': 'root-main',
      'legacy-a': 'root-main',
      'f-date-legacy': 'legacy-a',
      'img-collide': 'f-date-legacy',
      'img-unique': 'f-date-legacy',
      'f-new-date': 'legacy-a',
      'snap-chrome': 'legacy-a',
      'snap-self-new': 'legacy-a',
      'img-dup': 'root-dup',
    };
    final names = <String, String>{
      'root-main': 'NovelAI',
      'root-dup': 'NovelAI',
      'f-date-main': '2026-12-25',
      'img-existing': 'a.png',
      'snap-self-old': 'nai-desktop-sync-desktop.json',
      'legacy-a': 'd7a3e7b502b7',
      'f-date-legacy': '2026-12-25',
      'img-collide': 'a.png',
      'img-unique': 'b.png',
      'f-new-date': '2026-12-26',
      'snap-chrome': 'nai-sync-v1-chrome.json',
      'snap-self-new': 'nai-desktop-sync-desktop.json',
      'img-dup': 'extra.png',
    };
    final isFolder = <String>{
      'root-main',
      'root-dup',
      'f-date-main',
      'legacy-a',
      'f-date-legacy',
      'f-new-date',
    };
    final modTime = <String, String>{
      'snap-self-old': '2026-01-01T00:00:00Z',
      'snap-self-new': '2026-12-25T00:00:00Z',
    };
    final trashed = <String>{};

    final service = GoogleDriveService(
      client: MockClient((r) async {
        http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
        if (r.method == 'PATCH') {
          final id = r.url.pathSegments.last;
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          if (body['trashed'] == true) {
            trashed.add(id);
            return ok({'id': id});
          }
          final newParent = r.url.queryParameters['addParents'];
          if (newParent != null) {
            parents[id] = newParent;
          }
          if (body['name'] is String) {
            names[id] = body['name'] as String;
          }
          return ok({
            'id': id,
            'parents': [parents[id]],
          });
        }
        final q = r.url.queryParameters['q'] ?? '';
        final parentMatch = RegExp(r"'([^']+)' in parents").firstMatch(q);
        final parentId = parentMatch?.group(1);
        final folderOnly = q.contains(
          "mimeType = 'application/vnd.google-apps.folder'",
        );
        final nameMatch = RegExp(r"name = '([^']+)'").firstMatch(q);
        final nameFilter = nameMatch?.group(1);

        final files = <Map<String, dynamic>>[];
        for (final entry in parents.entries) {
          final id = entry.key;
          if (trashed.contains(id)) continue;
          if (parentId != null && entry.value != parentId) continue;
          if (folderOnly && !isFolder.contains(id)) continue;
          if (nameFilter != null && names[id] != nameFilter) continue;
          files.add({
            'id': id,
            'name': names[id],
            'mimeType': isFolder.contains(id)
                ? 'application/vnd.google-apps.folder'
                : 'application/octet-stream',
            'modifiedTime': modTime[id] ?? '2026-06-01T00:00:00Z',
          });
        }
        return ok({'files': files});
      }),
    );

    final cfg = previous.copyWith(
      owner: '',
      rootFolderName: 'NovelAI',
      rootFolderId: 'root-main',
    );
    final scan = await service.scanLegacyFolders(config: cfg);
    expect(scan.folders.length, 2);
    expect(scan.folders.any((f) => f.id == 'legacy-a'), isTrue);
    expect(
      scan.folders.any((f) => f.id == 'root-dup' && f.isDuplicateRoot),
      isTrue,
    );

    final res = await service.migrateLegacyFolders(config: cfg);
    expect(res.migratedFolders, 2);
    expect(res.mergedFolders, 1);
    expect(res.movedFolders, 1);
    expect(res.movedFiles, 5);

    // Non-colliding folder moved directly under root-main
    expect(parents['f-new-date'], 'root-main');
    // Colliding 2026-12-25 merged into f-date-main; colliding a.png renamed
    expect(parents['img-unique'], 'f-date-main');
    expect(parents['img-collide'], 'f-date-main');
    expect(names['img-collide'], 'a_d7a3e7b502b7.png');
    // Newer self snapshot kept at root-main; older self snapshot trashed
    expect(parents['snap-self-new'], 'root-main');
    expect(trashed.contains('snap-self-old'), isTrue);
    // Chrome snapshot & duplicate-root file moved to root-main
    expect(parents['snap-chrome'], 'root-main');
    expect(parents['img-dup'], 'root-main');
    // Empty merged/legacy folders trashed
    expect(trashed.contains('f-date-legacy'), isTrue);
    expect(trashed.contains('legacy-a'), isTrue);
    expect(trashed.contains('root-dup'), isTrue);
  });

  test('fetchDriveOwner falls back across endpoints on network error and reports 401 clearly', () async {
    var calls = 0;
    final fallbackAuth = NovelAiAuthService(
      apiBaseUrl: 'https://broken.example',
      client: MockClient((r) async {
        calls++;
        if (r.url.host == 'broken.example') {
          throw Exception('proxy unreachable');
        }
        return http.Response(
          jsonEncode({
            'information': {'accountCreatedAt': 123456},
          }),
          200,
        );
      }),
    );
    final resolved = await fallbackAuth.fetchDriveOwner('  pst-demo  ');
    expect(resolved, '100c95342d259f8915c73d52e713a2d6');
    expect(calls, greaterThan(1));

    final expiredAuth = NovelAiAuthService(
      client: MockClient((r) async => http.Response('Unauthorized', 401)),
    );
    await expectLater(
      expiredAuth.fetchDriveOwner('pst-expired'),
      throwsA(
        isA<NovelAiAuthException>().having(
          (e) => e.statusCode,
          'statusCode',
          401,
        ),
      ),
    );
  });

  test('deleteFile supports both Drive Trash and permanent deletion', () async {
    final calls = <String>[];
    final service = GoogleDriveService(
      client: MockClient((r) async {
        calls.add('${r.method} ${r.url.path}');
        if (r.method == 'PATCH') {
          expect(jsonDecode(r.body)['trashed'], isTrue);
        }
        return http.Response('{}', 200);
      }),
    );
    final cfg = previous.copyWith(owner: '', rootFolderId: 'root-main');
    await service.deleteFile(config: cfg, fileId: 'img-1');
    await service.deleteFile(config: cfg, fileId: 'img-2', permanent: true);
    expect(calls, [
      'PATCH /drive/v3/files/img-1',
      'DELETE /drive/v3/files/img-2',
    ]);
  });
}
