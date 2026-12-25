import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';

void main() {
  const owner = 'a5c683d562861aad0e2fbbfbdb8e0685';
  const previous = GoogleDriveConfig(
    accessToken: 'mock',
    tokenExpiresAtMs: 4000000000000,
    rootFolderId: 'old-root',
    deviceId: 'desktop',
  );
  test('Chrome account identity precedence and normalization', () {
    expect(
      NovelAiAuthService.driveOwner({
        'information': {'id': 'account-42', 'plainTextEmail': 'other'},
      }),
      owner,
    );
    expect(
      NovelAiAuthService.driveOwner({
        'plainTextEmail': ' Example@Example.com ',
      }),
      '61d76b7bbce5f5c3ff8504351cf0c9d5',
    );
    expect(
      NovelAiAuthService.driveOwner({'accountCreatedAt': 123456}),
      '100c95342d259f8915c73d52e713a2d6',
    );
    expect(NovelAiAuthService.driveOwner({}), isNull);
  });
  test('Legacy Drive grant resolves the existing Chrome account, never searches globally or reads sibling data', () async {
    expect(previous.isConnected, isFalse);
    final uploads = <String>[];
    final service = GoogleDriveService(
      client: MockClient((r) async {
        http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
        if (r.method == 'POST') {
          final body = jsonDecode(r.body);
          expect(body['parents'], ['account']);
          uploads.add(body['name']);
          return http.Response(
            '{}',
            200,
            headers: {'location': 'https://www.googleapis.com/upload/test'},
          );
        }
        if (r.method == 'PUT') {
          if (uploads.last.endsWith('.json')) {
            expect(jsonDecode(r.body)['owner'], owner);
          }
          return ok({'id': 'done'});
        }
        if (r.url.queryParameters['alt'] == 'media') {
          expect(r.url.path, isNot(endsWith('/self')));
          return ok({
            'schema': 1,
            'owner': r.url.path.endsWith('/peer') ? owner : 'other',
          });
        }
        final q = r.url.queryParameters['q']!;
        if (q.contains("'root' in parents")) {
          expect(q, contains("name = 'NovelAI'"));
          return ok({
            'files': [
              {'id': 'old-root'},
              {'id': 'right-root'},
            ],
          });
        }
        if (q.contains("name = 'a5c683d56286'")) {
          return ok({
            'files': [
              if (q.contains("'right-root' in parents")) {'id': 'account'},
            ],
          });
        }
        expect(q, contains("'account' in parents"));
        if (q.contains('nai-sync-v1-')) {
          return ok({
            'files': [
              {'id': 'peer', 'name': 'nai-sync-v1-chrome.json'},
              {'id': 'self', 'name': 'nai-desktop-sync-desktop.json'},
              {'id': 'wrong', 'name': 'nai-sync-v1-other.json'},
            ],
          });
        }
        return ok({'files': []});
      }),
    );
    final config = await service.bindAccountFolder(previous, owner);
    expect(config.folderPath, 'NovelAI/a5c683d56286');
    expect(config.folderWebUrl, endsWith('/account'));
    final batch = await service.readSyncSnapshots(config: config);
    expect(batch.remotePayloads.length, 1);
    expect(batch.fileId, 'self');
    await service.listCloudImages(config: config);
    await service.writeSyncSnapshot(
      config: config,
      fileId: null,
      localPayloadJson: '{}',
    );
    await service.uploadPng(
      config: config,
      relativePath: 'sample.png',
      bytes: Uint8List(2),
    );
    expect(uploads, ['nai-desktop-sync-desktop.json', 'sample.png']);
  });
}
