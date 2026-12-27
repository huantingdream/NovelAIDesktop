import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_restore.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

const _drive = GoogleDriveConfig(
  accessToken: 'mock',
  tokenExpiresAtMs: 4000000000000,
  rootFolderId: 'root-id',
  deviceId: 'A',
  syncConfig: true,
  autoSync: false,
);
const _ask = DriveConflictPolicy.ask;
const _path = r'C:\Books\cover.png';
const _foreign = '/Users/other/Private/scene.png';
const _cover = StoryIllustration(
  id: 'first',
  chapterId: 'c',
  offset: 2,
  caption: 'Dawn',
  assetHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  imagePath: _path,
  cloudFileId: 'first-id',
  createdAtMs: 10,
  updatedAtMs: 10,
);
const _next = StoryIllustration(
  id: 'second',
  chapterId: 'c',
  offset: 4,
  caption: 'Morning',
  assetHash: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  cloudFileId: 'second-id',
  createdAtMs: 20,
  updatedAtMs: 20,
);
const _book = StoryDocument(
  id: 'novel',
  title: 'Novel',
  updatedAtMs: 10,
  book: StoryBook(
    chapters: [
      StoryChapter(
        id: 'c',
        title: 'First',
        text: 'Story text.',
        updatedAtMs: 10,
      ),
    ],
    metadataUpdatedAtMs: 10,
    orderUpdatedAtMs: 10,
  ),
  coverIllustrationId: 'first',
  coverUpdatedAtMs: 10,
  coverImagePath: _path,
  illustrations: [_cover],
);
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);
String _hash(Uint8List bytes) => sha256.convert(bytes).toString();
http.Response _json(Object data) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
AppPersistedState _state(StoryDocument doc) =>
    AppPersistedState(drive: _drive, stories: [doc]);

class _OversizedBody extends http.BaseClient {
  _OversizedBody({this.declared = false});
  final bool declared;
  int sent = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    Stream<List<int>> chunks() async* {
      final chunk = Uint8List(1024 * 1024);
      for (var i = 0; i < 40; i++) {
        sent++;
        yield chunk;
      }
    }

    return http.StreamedResponse(
      chunks(),
      200,
      contentLength: declared ? 40 * 1024 * 1024 : null,
    );
  }
}

void main() {
  test('A single resumable upload stores the original under StoryAssets and deduplicates copies', () async {
    var folders = 0, writes = 0;
    final digest = _hash(_png);
    final service = GoogleDriveService(
      client: MockClient((request) async {
        final uri = request.url;
        if (request.method == 'GET') {
          final q = uri.queryParameters['q']!;
          if (q.contains('google-apps.folder')) {
            expect(q, contains("'root-id' in parents"));
            expect(q, contains("name = 'StoryAssets'"));
            return _json({
              'files': [
                if (folders > 0) {'id': 'assets'},
              ],
            });
          }
          expect(q, contains("'assets' in parents"));
          expect(q, contains("name = '$digest.png'"));
          expect(q, contains("mimeType = 'image/png'"));
          return _json({
            'files': [
              {
                'id': 'wrong',
                'size': '${_png.length}',
                'sha256Checksum': 'wrong',
              },
              if (writes > 0)
                {
                  'id': 'stored',
                  'size': '${_png.length}',
                  'sha256Checksum': digest,
                },
            ],
          });
        }
        if (request.method == 'PUT') {
          expect(uri.path, '/session');
          expect(request.bodyBytes, _png);
          writes++;
          return _json({'id': 'stored'});
        }
        final metadata = jsonDecode(request.body);
        if (uri.path.startsWith('/upload/')) {
          expect(uri.queryParameters['uploadType'], 'resumable');
          expect(metadata['parents'], ['assets']);
          expect(metadata['name'], '$digest.png');
          expect(metadata['mimeType'], 'image/png');
          return http.Response(
            '',
            200,
            headers: {'location': 'https://www.googleapis.com/session'},
          );
        }
        expect(metadata['parents'], ['root-id']);
        expect(metadata['name'], 'StoryAssets');
        folders++;
        return _json({'id': 'assets'});
      }),
    );
    Future<String> upload() async => (await service.uploadStoryAsset(
      config: _drive,
      bytes: _png,
      sha256: digest.toUpperCase(),
      extension: '.PNG',
    )).fileId;
    expect(await Future.wait([upload(), upload()]), ['stored', 'stored']);
    expect(await upload(), 'stored');
    expect(folders, 1);
    expect(writes, 1);
  });

  test('Missing Drive checksum triggers a byte check and all four media types round-trip', () async {
    final samples = {
      'png': _png,
      '.jpeg': Uint8List.fromList([255, 216, 255, 224, 255, 217]),
      'gif': Uint8List.fromList('GIF89a'.codeUnits),
      '.webp': Uint8List.fromList('RIFF0000WEBP'.codeUnits),
    };
    for (final e in samples.entries) {
      var reads = 0;
      final service = GoogleDriveService(
        client: MockClient((r) async {
          expect(r.method, 'GET');
          if (r.url.path.endsWith('/file')) {
            expect(r.url.queryParameters['alt'], 'media');
            reads++;
            return http.Response.bytes(e.value, 200);
          }
          final folder = r.url.queryParameters['q']!.contains(
            'google-apps.folder',
          );
          return _json({
            'files': [
              {'id': folder ? 'assets' : 'file'},
            ],
          });
        }),
      );
      final uploaded = await service.uploadStoryAsset(
        config: _drive,
        sha256: _hash(e.value),
        bytes: e.value,
        extension: e.key,
      );
      expect(uploaded.fileId, 'file');
      expect(reads, 1);
      final result = await service.downloadStoryAsset(
        config: _drive,
        fileId: uploaded.fileId,
      );
      expect(result.bytes, e.value);
      expect(result.updatedConfig.rootFolderId, 'root-id');
    }
  });

  test('Rejects invalid names, hashes, formats and oversized media before sending credentials', () async {
    final service = GoogleDriveService(
      client: MockClient((_) async => fail('Unexpected request')),
    );
    final rejects = throwsA(isA<GoogleDriveException>());
    for (final name in [
      '../photo',
      'file?alt=media',
      'https://elsewhere.invalid/abc',
      '',
    ]) {
      await expectLater(
        service.downloadStoryAsset(config: _drive, fileId: name),
        rejects,
      );
    }
    for (final ext in ['.gif', '..png', '.exe']) {
      await expectLater(
        service.uploadStoryAsset(
          config: _drive,
          sha256: _hash(_png),
          bytes: _png,
          extension: ext,
        ),
        rejects,
      );
    }
    await expectLater(
      service.uploadStoryAsset(
        config: _drive,
        sha256: 'bad',
        bytes: _png,
        extension: '.png',
      ),
      rejects,
    );
    await expectLater(
      service.uploadStoryAsset(
        config: _drive,
        sha256: 'bad',
        bytes: Uint8List(GoogleDriveService.maxStoryAssetBytes + 1),
        extension: '.png',
      ),
      rejects,
    );
    final invalid = GoogleDriveService(
      client: MockClient((_) async => http.Response('<html>', 200)),
    );
    await expectLater(
      invalid.downloadStoryAsset(config: _drive, fileId: 'bad-image'),
      rejects,
    );
  });

  test('A download enforces 32 MiB before buffering and while streaming unknown lengths', () async {
    for (final declared in [true, false]) {
      final client = _OversizedBody(declared: declared);
      final service = GoogleDriveService(client: client);
      await expectLater(
        service.downloadStoryAsset(config: _drive, fileId: 'big'),
        throwsA(isA<GoogleDriveException>()),
      );
      // Cancelling a response subscription can start the generator before
      // the first chunk is delivered. No oversized body should be drained.
      expect(client.sent, declared ? lessThanOrEqualTo(1) : equals(33));
    }
  });

  test(
    'Gallery traversal and the incremental folder map exclude StoryAssets',
    () async {
      final service = GoogleDriveService(
        client: MockClient((r) async {
          if (r.url.path.endsWith('/startPageToken')) {
            return _json({'startPageToken': 'token'});
          }
          final q = r.url.queryParameters['q']!;
          expect(q, isNot(contains("'assets' in parents")));
          final folders = q.contains('google-apps.folder');
          if (q.contains("'root-id' in parents")) {
            return _json({
              'files': [
                if (folders) ...[
                  {'id': 'assets', 'name': 'StoryAssets'},
                  {'id': 'gallery', 'name': 'Artwork'},
                ],
              ],
            });
          }
          return _json({
            'files': [
              if (!folders)
                {
                  'id': 'drawing',
                  'name': 'drawing.png',
                  'parents': ['gallery'],
                },
            ],
          });
        }),
      );
      final result = await service.listCloudImages(config: _drive);
      expect(result.images.single.id, 'drawing');
      expect(service.lastFolderPathsById, {
        'root-id': '',
        'gallery': 'Artwork',
      });
    },
  );

  final disk = StorageService();
  final save = disk.buildPortableBackupJson;
  final local = _state(_book);
  final baseline = DriveSyncPlan(disk, const []).syncedRevisionDigests(local);
  DriveSyncPlan plan(
    List<StoryDocument> peers, {
    Map<String, String>? previous,
  }) => DriveSyncPlan(disk, [
    for (final doc in peers) save(_state(doc)),
  ], baseline: previous ?? baseline);
  String withForeignPaths(StoryDocument doc) {
    final data = jsonDecode(save(_state(doc)));
    final row = data['stories'].single;
    row['coverImagePath'] = _foreign;
    for (final image in row['illustrations']) {
      image['imagePath'] = _foreign;
    }
    return jsonEncode(data);
  }

  test('Device paths never enter portable snapshots, digests, conflict previews or incoming stories', () {
    final other = _book.copyWith(
      coverImagePath: _foreign,
      illustrations: [
        _cover.copyWith(imagePath: _foreign, cloudFileId: 'different-copy'),
      ],
    );
    expect(save(local), isNot(contains('imagePath')));
    expect(save(local), isNot(contains('coverImagePath')));
    expect(
      DriveSyncPlan(disk, const []).syncedRevisionDigests(_state(other)),
      baseline,
    );
    final raw = withForeignPaths(other);
    final sync = DriveSyncPlan(disk, [raw], baseline: baseline);
    final result = sync.resolve(local, _ask);
    expect(result.conflicts, 0);
    expect(result.state.stories.single.coverImagePath, _path);
    expect(result.state.stories.single.illustrations.single.imagePath, _path);
    final pulled = sync
        .resolve(const AppPersistedState(drive: _drive), _ask)
        .state
        .stories
        .single;
    expect(pulled.coverImagePath, isEmpty);
    expect(pulled.illustrations.single.imagePath, isEmpty);
    final gone = sync.resolve(
      const AppPersistedState(drive: _drive, deletedStoryIds: {'novel': 22}),
      _ask,
    );
    expect(gone.state.stories, isEmpty);
    expect(gone.conflicts, 0);
  });

  test('Different illustrations, removals, cover and prose merge across several snapshots', () {
    final last = _next.copyWith(
      id: 'third',
      caption: 'Night',
      createdAtMs: 28,
      updatedAtMs: 28,
    );
    final add = _book.copyWith(illustrations: [_next, _cover], updatedAtMs: 20);
    final remove = _book.copyWith(
      illustrations: [last],
      deletedIllustrations: {'first': 28},
      coverIllustrationId: 'third',
      coverImagePath: '',
      updatedAtMs: 28,
    );
    final prose = _book.copyWith(
      book: _book.book.editChapter('c', 'Changed text.', 35),
      updatedAtMs: 35,
    );
    for (final peers in [
      [add, remove],
      [remove, add],
    ]) {
      final result = plan(peers).resolve(_state(prose), _ask);
      final book = result.state.stories.single;
      expect(result.conflicts, 0);
      expect(book.content, 'Changed text.');
      expect(book.illustrations.map((e) => e.id), ['third', 'second']);
      expect(book.coverIllustrationId, 'third');
      expect(book.coverImagePath, isEmpty);
      expect(book.deletedIllustrations, {'first': 28});
      expect(book.illustrations.last.offset, 4);
    }
  });

  test(
    'A caption edit from an older device cannot erase a known shared original',
    () {
      final legacy = _book.copyWith(
        illustrations: [
          _cover.copyWith(
            cloudFileId: '',
            assetHash: '',
            caption: 'Legacy caption',
            updatedAtMs: 22,
          ),
        ],
        updatedAtMs: 22,
      );
      final raw = withForeignPaths(legacy);
      final result = DriveSyncPlan(disk, [
        raw,
      ], baseline: baseline).resolve(local, _ask);
      expect(result.conflicts, 0);
      final image = result.state.stories.single.illustrations.single;
      expect(image.caption, 'Legacy caption');
      expect(image.imagePath, _path);
      expect(image.cloudFileId, _cover.cloudFileId);
      expect(image.assetHash, _cover.assetHash);
      final restored = restoreDriveConfiguration(
        local,
        raw,
        disk,
      ).stories.single.illustrations.single;
      expect(restored.cloudFileId, _cover.cloudFileId);
      expect(restored.imagePath, _path);
    },
  );

  test('A caption edit keeps matching local bytes, a replacement invalidates the old path', () {
    final renamed = _book.copyWith(
      illustrations: [
        _cover.copyWith(
          caption: 'Revised',
          cloudFileId: 'different-id',
          updatedAtMs: 22,
        ),
      ],
      updatedAtMs: 22,
    );
    final edit = plan([renamed]).resolve(local, _ask);
    final changed = edit.state.stories.single;
    expect(edit.conflicts, 0);
    expect(changed.illustrations.single.caption, 'Revised');
    expect(changed.illustrations.single.imagePath, _path);
    expect(changed.coverImagePath, _path);
    final replaced = _book.copyWith(
      illustrations: [_next.copyWith(id: 'first')],
      updatedAtMs: 20,
    );
    final result = plan([replaced]).resolve(local, _ask);
    expect(result.conflicts, 0);
    expect(result.state.stories.single.illustrations.single.imagePath, isEmpty);
    expect(result.state.stories.single.coverImagePath, isEmpty);
  });

  test('An edit against deletion offers only the illustration and republishes the selected revision', () {
    final mine = _book.copyWith(
      illustrations: [_cover.copyWith(caption: 'Revised', updatedAtMs: 20)],
      updatedAtMs: 20,
    );
    final removed = _book.copyWith(
      illustrations: [],
      deletedIllustrations: {'first': 30},
      coverImagePath: '',
      coverIllustrationId: '',
      updatedAtMs: 30,
    );
    final sync = plan([removed]);
    final clash = sync.resolve(_state(mine), _ask).details.single;
    expect(clash.key, 'illustration/novel/first');
    expect(clash.name, 'Novel · Revised');
    expect(clash.remote, isNull);
    expect(clash.local!.containsKey('imagePath'), isFalse);
    final resolved = sync.resolve(
      _state(mine),
      DriveConflictPolicy.merge,
      conflictsOnly: true,
      choices: {clash.key: DriveConflictPolicy.local},
    );
    final kept = resolved.state.stories.single;
    expect(kept.illustrations.single.updatedAtMs, greaterThan(30));
    expect(kept.deletedIllustrations, isEmpty);
    expect(kept.coverImagePath, isEmpty);
    final again = plan(
      [removed],
      previous: sync.syncedRevisionDigests(resolved.state),
    ).resolve(resolved.state, _ask);
    expect(again.conflicts, 0);
    expect(again.state.stories.single.illustrations.single.caption, 'Revised');
  });

  test(
    'A cover conflict can be resolved independently from the illustrations',
    () {
      final mine = _book.copyWith(
        illustrations: [_next, _cover],
        coverIllustrationId: 'second',
        updatedAtMs: 20,
      );
      final third = _next.copyWith(
        id: 'third',
        caption: 'Evening',
        createdAtMs: 25,
        updatedAtMs: 25,
      );
      final other = _book.copyWith(
        illustrations: [third, _cover],
        coverIllustrationId: 'third',
        updatedAtMs: 25,
      );
      final sync = plan([other]);
      final clash = sync.resolve(_state(mine), _ask).details.single;
      expect(clash.key, 'cover/novel');
      expect(clash.local!['coverIllustrationId'], 'second');
      final merged = sync
          .resolve(
            _state(mine),
            DriveConflictPolicy.merge,
            conflictsOnly: true,
            choices: {clash.key: DriveConflictPolicy.local},
          )
          .state
          .stories
          .single;
      expect(merged.illustrations.map((i) => i.id), [
        'third',
        'second',
        'first',
      ]);
      expect(merged.coverIllustrationId, 'second');
      expect(merged.coverUpdatedAtMs, greaterThan(25));
    },
  );

  test('History restores caption and cover with local paths only, and stamps removed assets', () {
    final now = _book.copyWith(
      illustrations: [
        _next,
        _cover.copyWith(caption: 'New', updatedAtMs: 20),
      ],
      coverIllustrationId: 'second',
      coverImagePath: '',
      updatedAtMs: 20,
    );
    final raw = withForeignPaths(_book);
    final result = restoreDriveConfiguration(
      _state(now),
      raw,
      disk,
    ).stories.single;
    expect(result.illustrations.single.caption, 'Dawn');
    expect(result.illustrations.single.imagePath, _path);
    expect(result.illustrations.single.updatedAtMs, greaterThan(20));
    expect(result.coverImagePath, _path);
    expect(result.coverUpdatedAtMs, greaterThan(20));
    expect(result.deletedIllustrations['second'], greaterThan(20));
    final clean = restoreDriveConfiguration(
      const AppPersistedState(drive: _drive),
      raw,
      disk,
    ).stories.single;
    expect(clean.illustrations.single.imagePath, isEmpty);
    expect(clean.coverImagePath, isEmpty);
    final bad = jsonDecode(raw);
    bad['stories'].single['deletedIllustrations'] = {'first': 25};
    expect(
      () => restoreDriveConfiguration(local, jsonEncode(bad), disk),
      throwsFormatException,
    );
  });
}
