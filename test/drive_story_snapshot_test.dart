import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _config = GoogleDriveConfig(
  accessToken: 'mock',
  tokenExpiresAtMs: 4000000000000,
  rootFolderId: 'root',
  deviceId: 'desktop',
  syncConfig: true,
  syncStats: true,
);
const _main = 'nai-desktop-sync-desktop.json';
const _books = 'nai-desktop-sync-books-v1-desktop.json';
const _story = StoryDocument(
  id: 'book',
  title: '小说',
  content: '第一章正文',
  coverImagePath: '/private/cover.png',
  updatedAtMs: 10,
);
const _usage = StoryUsageEvent(
  id: 'run',
  timestampMs: 20,
  storyId: 'book',
  charsAdded: 7,
);
final _rejected = throwsA(isA<GoogleDriveException>());
String _digest(String raw) => sha256.convert(utf8.encode(raw)).toString();

class _Drive {
  late final service = GoogleDriveService(client: MockClient(_respond));
  final files = <String, String>{};
  final uploads = <String>[];
  final downloads = <String>[];
  void Function(String)? onUploaded;
  void Function(String)? onStart;
  String? fail;
  bool duplicate = false;

  Future<http.Response> _respond(http.Request request) async {
    http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
    final url = request.url;
    final names = files.keys.toList();
    if (request.method == 'GET' && url.path == '/drive/v3/files') {
      final query = url.queryParameters['q']!;
      expect(url.queryParameters['spaces'], 'appDataFolder');
      expect(query, contains("'appDataFolder' in parents"));
      return ok({
        'files': [
          for (final (index, name) in names.indexed)
            if (query.contains('name contains') ||
                query.contains("name = '$name'")) ...[
              {'id': 'id$index', 'name': name},
              if (duplicate && name == _books)
                {'id': 'duplicate', 'name': name},
            ],
        ],
      });
    }
    final last = url.pathSegments.last;
    String existing() => names[int.parse(last.substring(2))];
    if (request.method == 'GET') {
      expect(url.queryParameters['alt'], 'media');
      final idx = int.parse(last.substring(2));
      if (idx < 0 || idx >= names.length) {
        return http.Response('{"error":{"message":"not found"}}', 404);
      }
      final name = names[idx];
      if (!files.containsKey(name)) {
        return http.Response('{"error":{"message":"not found"}}', 404);
      }
      downloads.add(name);
      return http.Response.bytes(utf8.encode(files[name]!), 200);
    }
    if (request.method == 'PUT') {
      if (last == fail) return http.Response('', 503);
      files[last] = utf8.decode(request.bodyBytes);
      onUploaded?.call(last);
      return ok({'id': 'id${files.keys.toList().indexOf(last)}'});
    }
    final String name;
    if (request.method == 'PATCH') {
      name = existing();
    } else {
      expect(request.method, 'POST');
      final meta = jsonDecode(request.body);
      expect(meta['parents'], ['appDataFolder']);
      name = meta['name'];
      expect(files, isNot(contains(name)));
    }
    uploads.add('${request.method} $name');
    onStart?.call(name);
    return http.Response(
      '',
      200,
      headers: {'location': 'https://example.invalid/$name'},
    );
  }

  Future<GoogleDriveConfig> sync(
    String raw, {
    GoogleDriveConfig config = _config,
  }) async {
    final batch = await service.readSyncSnapshots(config: config);
    return service.writeSyncSnapshot(
      config: batch.updatedConfig,
      fileId: batch.fileId,
      localPayloadJson: raw,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = StorageService();
  final deletedAt = DateTime.now().millisecondsSinceEpoch;
  final backup = storage.buildPortableBackupJson(
    AppPersistedState(
      stories: const [_story],
      deletedStoryIds: {'removed': deletedAt},
      storyEvents: const [_usage],
    ),
  );

  test(
    'controller re-merges same-device deletion after a lost acknowledgement',
    () async {
      final folder = await Directory.systemTemp.createTemp('nai-sync-ack-');
      addTearDown(() => folder.delete(recursive: true));
      final path = p.join(folder.path, 'state.json');
      final disk = StorageService(customFilePath: path);
      final drive = _Drive();
      final app = AppController(storage: disk, driveService: drive.service);
      addTearDown(app.dispose);
      app.updateDriveConfig(
        _config.copyWith(
          autoSync: false,
          conflictPolicy: DriveConflictPolicy.merge,
        ),
      );
      app.importBackupJson(backup);
      final first = await app.syncGoogleDriveNow();
      expect(first.uploadedSnapshot, isTrue);
      final confirmed = (await StorageService(
        customFilePath: path,
      ).load()).drive;
      expect(confirmed.ownConfigDigest, _digest(drive.files[_main]!));
      expect(confirmed.ownBooksDigest, _digest(drive.files[_books]!));
      expect(app.exportBackupJson(), isNot(contains('ownBooksDigest')));
      final changed = jsonDecode(drive.files[_books]!) as Map;
      (changed['stories'] as List).removeWhere((row) => row['id'] == _story.id);
      (changed['stories'] as List).add({
        'id': _story.id,
        'deleted': true,
        'updatedAt': deletedAt,
      });
      drive.files[_books] = jsonEncode(changed);
      expect((await app.syncGoogleDriveNow()).uploadedSnapshot, isTrue);
      final restored = await StorageService(customFilePath: path).load();
      expect(restored.stories.map((s) => s.id), isNot(contains(_story.id)));
      expect(restored.deletedStoryIds[_story.id], deletedAt);
      expect(restored.drive.ownBooksDigest, _digest(drive.files[_books]!));
      expect(
        (await drive.service.readSyncSnapshots(config: restored.drive))
            .remotePayloads,
        isEmpty,
      );
    },
  );

  test('split snapshots preserve portable stories and deletions across old and new peers', () async {
    final drive = _Drive();
    final saved = await drive.sync(backup);
    expect(drive.uploads, ['POST $_books', 'POST $_main']);
    final local = jsonDecode(backup);
    final books = jsonDecode(drive.files[_books]!);
    expect(books, {
      for (final key in [
        'kind',
        'source',
        'version',
        'exportedAt',
        'updatedAt',
        'stories',
      ])
        key: local[key],
    });
    expect(drive.files[_books], isNot(contains(_story.coverImagePath)));
    expect(jsonDecode(drive.files[_main]!), local..remove('stories'));
    expect(drive.files[_main], isNot(contains(_story.content)));
    expect(
      storage.parseBackupJson(drive.files[_main]!).storyEvents.single.id,
      _usage.id,
    );
    expect(saved.ownConfigDigest, _digest(drive.files[_main]!));
    expect(saved.ownBooksDigest, _digest(drive.files[_books]!));
    final self = await drive.service.readSyncSnapshots(config: saved);
    expect(self.remotePayloads, isEmpty);
    expect(drive.downloads, unorderedEquals([_main, _books]));
    final legacy = await drive.service.readSyncSnapshots(config: _config);
    expect(legacy.remotePayloads, unorderedEquals(drive.files.values));

    drive.files['nai-desktop-sync-legacy.json'] = jsonEncode({
      'presets': [],
      'stories': [
        {'id': 'removed', 'updatedAtMs': 1, 'content': '已删除'},
        {'id': 'other', 'updatedAtMs': 9, 'content': '旧版作品'},
      ],
    });
    final other = _config.copyWith(deviceId: 'other');
    final peer = await drive.service.readSyncSnapshots(config: other);
    expect(peer.remotePayloads, hasLength(3));
    final merged = DriveSyncPlan(
      storage,
      peer.remotePayloads,
      strict: true,
    ).resolve(AppPersistedState(drive: other), DriveConflictPolicy.merge).state;
    expect(
      merged.stories.map((s) => s.content),
      unorderedEquals([_story.content, '旧版作品']),
    );
    expect(merged.deletedStoryIds['removed'], deletedAt);
    expect(merged.storyEvents.single.id, _usage.id);
  });

  test(
    'stats leave books unchanged and configuration keeps prior stats',
    () async {
      final drive = _Drive();
      await drive.sync(backup);
      final previous = drive.files[_books];
      drive.uploads.clear();
      final usage = _usage.toJson()..['id'] = 'updated';
      final statsOnly = await drive.sync(
        jsonEncode({
          'storyEvents': [usage],
          'stories': [],
        }),
        config: _config.copyWith(syncConfig: false),
      );
      expect(drive.files[_books], previous);
      expect(drive.downloads, unorderedEquals([_books, _main, _main]));
      expect(drive.uploads, ['PATCH $_main']);
      expect(jsonDecode(drive.files[_main]!), isNot(contains('stories')));
      final next = await drive.service.readSyncSnapshots(
        config: statsOnly.copyWith(syncConfig: true),
      );
      expect(next.remotePayloads, unorderedEquals(drive.files.values));
      drive.uploads.clear();
      final configOnly = await drive.sync(
        backup,
        config: _config.copyWith(syncStats: false),
      );
      expect(drive.uploads, ['PATCH $_books', 'PATCH $_main']);
      expect(jsonDecode(drive.files[_main]!)['storyEvents'], [usage]);
      final full = await drive.service.readSyncSnapshots(
        config: configOnly.copyWith(syncStats: true),
      );
      expect(full.remotePayloads, [drive.files[_main]]);

      await drive.sync(
        storage.buildPortableBackupJson(const AppPersistedState()),
      );
      expect(jsonDecode(drive.files[_books]!)['stories'], isEmpty);
    },
  );

  for (final failed in [_books, _main]) {
    test(
      'failed $failed write leaves combined snapshot intact and can retry',
      () async {
        final drive = _Drive()..fail = failed;
        drive.files[_main] = backup;
        await expectLater(drive.sync(backup), _rejected);
        expect(drive.files[_main], backup);
        expect(drive.uploads, [
          'POST $_books',
          if (failed == _main) 'PATCH $_main',
        ]);
        drive.fail = null;
        drive.uploads.clear();
        final retry = await drive.service.readSyncSnapshots(config: _config);
        expect(retry.remotePayloads, unorderedEquals(drive.files.values));
        await drive.sync(backup);
        expect(drive.uploads, [
          failed == _main ? 'PATCH $_books' : 'POST $_books',
          'PATCH $_main',
        ]);
        expect(drive.files[_main], isNot(contains(_story.content)));
        expect(drive.files[_books], contains(_story.content));
      },
    );
  }

  test('a restored device merges an unconfirmed book deletion even if the main upload failed', () async {
    final drive = _Drive();
    final saved = await drive.sync(backup);
    drive.fail = _main;
    final removed = storage.buildPortableBackupJson(
      AppPersistedState(deletedStoryIds: {'book': deletedAt}),
    );
    await expectLater(drive.sync(removed, config: saved), _rejected);
    final retry = await drive.service.readSyncSnapshots(config: saved);
    expect(retry.remotePayloads, [drive.files[_books]]);
    expect(retry.updatedConfig.ownBooksDigest, _digest(drive.files[_books]!));
    final result = DriveSyncPlan(storage, retry.remotePayloads, strict: true)
        .resolve(
          AppPersistedState(drive: saved, stories: const [_story]),
          DriveConflictPolicy.ask,
        );
    expect(
      result.state.stories.map((story) => story.id),
      isNot(contains('book')),
    );
    expect(result.state.deletedStoryIds['book'], deletedAt);
    drive.fail = null;
    final confirmed = await drive.service.writeSyncSnapshot(
      config: retry.updatedConfig,
      fileId: retry.fileId,
      localPayloadJson: storage.buildPortableBackupJson(result.state),
    );
    expect(drive.files[_books], isNot(contains(_story.content)));
    expect(
      (await drive.service.readSyncSnapshots(config: confirmed)).remotePayloads,
      isEmpty,
    );
  });

  test(
    'a changed main file is merged even if the book file is already confirmed',
    () async {
      final drive = _Drive();
      final saved = await drive.sync(backup);
      final changed = storage.buildPortableBackupJson(
        AppPersistedState(deletedSnippetIds: {'s': deletedAt}),
      );
      drive.files[_main] = changed;
      final batch = await drive.service.readSyncSnapshots(config: saved);
      expect(batch.remotePayloads, [changed]);
      expect(batch.updatedConfig.ownConfigDigest, _digest(changed));
      expect(batch.updatedConfig.ownBooksDigest, saved.ownBooksDigest);
      expect(
        storage
            .parseBackupJson(batch.remotePayloads.single)
            .deletedSnippetIds['s'],
        deletedAt,
      );
    },
  );

  for (final name in [_main, _books]) {
    test(
      'a concurrent edit, removal or creation of $name stops a stale write',
      () async {
        for (final action in ['edit', 'remove', 'create']) {
          final drive = _Drive();
          if (action != 'create') await drive.sync(backup);
          drive.uploads.clear();
          final batch = await drive.service.readSyncSnapshots(config: _config);
          if (action == 'remove') {
            drive.files.remove(name);
          } else {
            drive.files[name] = '{"stories":[]}';
          }
          final prior = Map.of(drive.files);
          await expectLater(
            drive.service.writeSyncSnapshot(
              config: batch.updatedConfig,
              fileId: batch.fileId,
              localPayloadJson: backup,
            ),
            _rejected,
          );
          expect(drive.uploads, isEmpty);
          expect(drive.files, prior);
        }
      },
    );

    test(
      'malformed $name halts even if it matches the stored digest',
      () async {
        final drive = _Drive();
        drive.files[name] = '{';
        final config = _config.copyWith(
          ownConfigDigest: _digest('{'),
          ownBooksDigest: _digest('{'),
        );
        await expectLater(drive.sync(backup, config: config), _rejected);
        expect(drive.uploads, isEmpty);
      },
    );
  }

  test('a main file changed while uploading books is left intact', () async {
    final drive = _Drive();
    final saved = await drive.sync(backup);
    drive.uploads.clear();
    drive.onUploaded = (name) {
      if (name == _books) drive.files[_main] = '{"presets":[]}';
    };
    await expectLater(drive.sync(backup, config: saved), _rejected);
    expect(drive.files[_main], '{"presets":[]}');
    expect(drive.uploads, ['PATCH $_books']);
  });

  test(
    'a competing creation during resumable setup is never overwritten',
    () async {
      final drive = _Drive();
      drive.onStart = (name) => drive.files[name] = '{"stories":[]}';
      await expectLater(drive.sync(backup), _rejected);
      expect(drive.files, {_books: '{"stories":[]}'});
    },
  );

  test(
    'two writers with the same device ID cannot create duplicate snapshots',
    () async {
      final drive = _Drive();
      final second = GoogleDriveService(client: MockClient(drive._respond));
      final first = drive.service.writeSyncSnapshot(
        config: _config,
        fileId: null,
        localPayloadJson: backup,
      );
      await expectLater(
        second.writeSyncSnapshot(
          config: _config,
          fileId: null,
          localPayloadJson: backup,
        ),
        _rejected,
      );
      await first;
      expect(drive.uploads, ['POST $_books', 'POST $_main']);
    },
  );

  test('binding a different root forgets the previous root digests', () async {
    final saved = _config.copyWith(
      ownConfigDigest: 'main',
      ownBooksDigest: 'book',
    );
    final service = GoogleDriveService(
      client: MockClient((request) async {
        expect(request.method, 'GET');
        return http.Response('{"files":[{"id":"next"}]}', 200);
      }),
    );
    final rebound = await service.bindRootFolder(saved);
    expect(rebound.ownConfigDigest, isEmpty);
    expect(rebound.ownBooksDigest, isEmpty);
    final same = await service.bindRootFolder(
      saved.copyWith(rootFolderId: 'next'),
    );
    expect(same.ownConfigDigest, saved.ownConfigDigest);
    expect(same.ownBooksDigest, saved.ownBooksDigest);
  });

  test(
    'malformed peers, duplicate self files and reserved IDs stop before upload',
    () async {
      final drive = _Drive();
      for (final invalid in [
        '[]',
        '{}',
        '{"stories":[null]}',
        '{"stories":[{"deleted":true}]}',
        '{"stories":[{"id":"book","deleted":"true"}]}',
        '{"stories":[],"storyEvents":[]}',
      ]) {
        drive.files['nai-desktop-sync-books-v1-peer.json'] = invalid;
        await expectLater(drive.sync(backup), _rejected);
      }
      drive.files.clear();
      for (final invalid in [
        '{"prefs":{"deletedSnippetCategories":{"category":"invalid"}}}',
        '{"settings":{"galleryCollections":[{"deleted":true}]}}',
        '{"categories":[{"deleted":true}]}',
      ]) {
        drive.files['nai-sync-v1-chrome.json'] = invalid;
        await expectLater(drive.sync(backup), _rejected);
      }
      drive.files.clear();
      drive.files[_books] = '{"stories":[]}';
      drive.duplicate = true;
      await expectLater(drive.sync(backup), _rejected);
      await expectLater(
        drive.service.writeSyncSnapshot(
          config: _config,
          fileId: null,
          localPayloadJson: backup,
        ),
        _rejected,
      );
      await expectLater(
        drive.sync(backup, config: _config.copyWith(deviceId: 'books-v1-peer')),
        _rejected,
      );
      expect(drive.uploads, isEmpty);
    },
  );
}
