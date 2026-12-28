import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/services/drive_history.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _drive = GoogleDriveConfig(
  accountEmail: 'Tester@example.invalid',
  rootFolderId: 'root-id',
);

String _portable(int revision, {int exportedAt = 100}) => jsonEncode({
  'kind': 'novelai-assistant',
  'source': 'novelai-desktop',
  'version': 1,
  'exportedAt': exportedAt,
  'snippets': [
    {'id': 's', 'name': '词块', 'content': 'version-$revision'},
    {'id': 's-old', 'deleted': true, 'updatedAt': 8},
  ],
  'presets': [
    {'id': 'p', 'name': 'Preset'},
    {'id': 'p-old', 'deleted': true, 'updatedAt': 9},
  ],
  'prefs': {
    'snippetCategories': [
      {
        'name': 'A',
        'subgroups': ['a', 'b'],
      },
      {'name': 'B'},
    ],
    'deletedSnippetCategories': {'Removed': 12},
    'galleryCollections': [
      {'name': 'Album', 'id': 'album'},
    ],
    'galleryImageCollections': {
      'path:a.png': ['album'],
    },
  },
  'stories': [
    {'id': 'story', 'title': '故事', 'content': 'text'},
    {'id': 'story-old', 'deleted': true, 'updatedAt': 11},
  ],
  'events': [
    {'id': 'usage-$exportedAt'},
  ],
  'usageEvents': [
    {'id': 'legacy-usage'},
  ],
  'storyEvents': [
    {'id': 'story-usage'},
  ],
});

void main() {
  late Directory root;
  late StorageService storage;
  late DriveHistory history;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nai_history_');
    storage = StorageService(
      customFilePath: p.join(root.path, '本机 state.json'),
    );
    history = DriveHistory(storage);
  });
  tearDown(() async => root.delete(recursive: true));

  Future<File> onlyFile([String suffix = '.json']) => root
      .list(recursive: true)
      .where((f) => f is File && f.path.endsWith(suffix))
      .cast<File>()
      .single;

  test(
    'history keeps only portable configuration, with deletion markers',
    () async {
      await history.record(_drive, _portable(1), beforeSync: false);
      await history.record(
        _drive,
        _portable(1, exportedAt: 200),
        beforeSync: true,
      );
      final entry = (await DriveHistory(storage).list(_drive)).single;
      expect(entry.beforeSync, isFalse);
      expect(entry.timestampMs, greaterThan(0));
      expect(entry.snippets, 1);
      expect(entry.presets, 1);
      expect(entry.categories, 2);
      expect(entry.stories, 1);

      final raw = await history.read(_drive, entry);
      final main = jsonDecode(await (await onlyFile()).readAsString()) as Map;
      expect(main, isNot(contains('stories')));
      expect(jsonEncode(main), isNot(contains('story-old')));
      final compressed = await (await onlyFile('.gz')).readAsBytes();
      final stories = jsonDecode(utf8.decode(gzip.decode(compressed)));
      final data = jsonDecode(raw) as Map;
      expect(stories, data['stories']);
      expect(main..remove('historyBooks'), Map.of(data)..remove('stories'));
      expect(
        raw,
        StorageService.buildPartialDriveSnapshot(
          localPayloadJson: _portable(1),
          previousPayloadJson: null,
          syncConfig: true,
        ),
      );
      for (final key in ['events', 'storyEvents', 'usageEvents']) {
        expect(data.containsKey(key), isFalse);
      }
      final restored = storage.parseBackupJson(raw);
      expect(restored.deletedSnippetIds['s-old'], 8);
      expect(restored.deletedPresetIds['p-old'], 9);
      expect(restored.deletedStoryIds['story-old'], 11);
      expect(restored.deletedCategoryTimestamps['Removed'], 12);
      expect(restored.categories.first.subgroups, ['a', 'b']);
      expect(restored.galleryImageCollections['path:a.png'], ['album']);
      expect(restored.snippets.single.content, 'version-1');
    },
  );

  test(
    'legacy merged revisions restore and deduplicate without migration',
    () async {
      await history.record(_drive, _portable(1), beforeSync: false);
      final first = (await history.list(_drive)).single;
      final raw = await history.read(_drive, first);
      final split = (await onlyFile()).parent;
      final legacy = File(p.join(split.parent.path, '${first.id}.json'));
      await legacy.writeAsString(raw);
      await split.delete(recursive: true);

      final reopened = DriveHistory(storage);
      await reopened.record(
        _drive,
        _portable(1, exportedAt: 300),
        beforeSync: true,
      );
      expect((await reopened.list(_drive)).single.id, first.id);
      expect(await reopened.read(_drive, first), raw);
      expect(await legacy.readAsString(), raw);
      expect(await split.exists(), isFalse);
      await reopened.record(_drive, _portable(2), beforeSync: false);
      expect(await reopened.list(_drive), hasLength(2));
      expect(await reopened.read(_drive, first), raw);
      expect(await legacy.readAsString(), raw);
    },
  );

  test(
    'no stories keep one JSON file and tombstones alone still round-trip',
    () async {
      final data = jsonDecode(_portable(1)) as Map;
      data.remove('stories');
      await history.record(_drive, jsonEncode(data), beforeSync: false);
      final plain = await onlyFile();
      expect(
        jsonDecode(await plain.readAsString()),
        isNot(contains('historyBooks')),
      );
      final marker = {'id': 'removed', 'deleted': true, 'updatedAt': 19};
      data['stories'] = [marker];
      await history.record(_drive, jsonEncode(data), beforeSync: true);
      final latest = (await history.list(_drive)).first;
      expect(latest.stories, 0);
      expect(jsonDecode(await history.read(_drive, latest))['stories'], [
        marker,
      ]);
      expect(await (await onlyFile('.gz')).exists(), isTrue);
    },
  );

  test(
    'large stories survive restart and unfinished directories stay invisible',
    () async {
      final content = '中英双语。正文一段\nChapter 1\n' * 8192;
      final portable = _portable(1).replaceFirst('"text"', jsonEncode(content));
      await history.record(_drive, portable, beforeSync: true);
      final complete = (await history.list(_drive)).single;
      final config = await onlyFile();
      final books = await onlyFile('.gz');
      expect(await books.length(), lessThan(utf8.encode(content).length ~/ 2));
      final interrupted = await config.parent.parent.createTemp('writing-');
      await config.copy(p.join(interrupted.path, 'config.json'));
      final reopened = DriveHistory(storage);
      expect((await reopened.list(_drive)).single.id, complete.id);
      final restored = storage.parseBackupJson(
        await reopened.read(_drive, complete),
      );
      expect(restored.stories.single.content, content);
    },
  );

  test('missing or damaged book data cannot become an empty restore', () async {
    await history.record(_drive, _portable(1), beforeSync: false);
    final first = (await history.list(_drive)).single;
    final file = await onlyFile('.gz');
    final config = await onlyFile();
    final original = await config.readAsString();
    final metadata = jsonDecode(original);
    metadata['historyBooks']['bytes'] -= 1;
    await config.writeAsString(jsonEncode(metadata));
    await expectLater(history.read(_drive, first), throwsFormatException);
    metadata['historyBooks']['bytes'] = 64 * 1024 * 1024 + 1;
    await config.writeAsString(jsonEncode(metadata));
    await expectLater(history.read(_drive, first), throwsFormatException);
    await config.writeAsString(original);
    await file.writeAsBytes(gzip.encode(utf8.encode('[]')));
    await expectLater(history.read(_drive, first), throwsFormatException);
    await file.delete();
    await expectLater(history.read(_drive, first), throwsFormatException);
    await history.record(_drive, _portable(1), beforeSync: true);
    final fresh = (await history.list(_drive)).first;
    expect(fresh.id, isNot(first.id));
    expect(await history.read(_drive, fresh), contains('story-old'));
  });

  test('safe local paths isolate accounts, roots and local profiles', () async {
    final drive = _drive.copyWith(rootFolderId: r'../../CON\*?<>|');
    await history.record(drive, _portable(1), beforeSync: true);
    final entry = (await history.list(drive)).single;
    final file = await onlyFile();
    expect(p.isWithin(root.path, file.path), isTrue);
    expect(file.path, isNot(contains(_drive.accountEmail)));
    expect(p.basename(file.path), matches(RegExp(r'^[a-z0-9-]+\.json$')));
    expect(
      await history.list(
        drive.copyWith(accountEmail: 'tester@example.invalid'),
      ),
      hasLength(1),
    );
    for (final other in [
      _drive,
      drive.copyWith(accountEmail: 'other@example.invalid'),
    ]) {
      expect(await history.list(other), isEmpty);
      await expectLater(history.read(other, entry), throwsFormatException);
    }
    final profile = DriveHistory(
      StorageService(customFilePath: p.join(root.path, 'other.json')),
    );
    expect(await profile.list(drive), isEmpty);
    const forged = DriveHistoryEntry(
      id: '../../not-a-history-file',
      timestampMs: 0,
      beforeSync: false,
      snippets: 0,
      presets: 0,
      categories: 0,
      stories: 0,
    );
    await expectLater(history.read(drive, forged), throwsFormatException);
  });

  test('serial writes retain the newest 12 configurations in order', () async {
    await Future.wait([
      for (var i = 0; i < 15; i++)
        history.record(_drive, _portable(i), beforeSync: i.isEven),
    ]);
    final entries = await history.list(_drive);
    expect(entries, hasLength(12));
    final files = await root
        .list(recursive: true)
        .where((f) => f is File)
        .toList();
    expect(files, hasLength(24));
    expect(entries.first.beforeSync, isTrue);
    expect(entries.last.beforeSync, isFalse);
    for (var i = 0; i < entries.length; i++) {
      final raw = await history.read(_drive, entries[i]);
      expect(jsonDecode(raw)['snippets'][0]['content'], 'version-${14 - i}');
      if (i > 0) {
        expect(entries[i].timestampMs, lessThan(entries[i - 1].timestampMs));
      }
    }
  });

  for (final suffix in ['.json', '.gz']) {
    test('pruning counts $suffix disk bytes and removes both parts', () async {
      await history.record(_drive, _portable(1), beforeSync: true);
      final old = await onlyFile(suffix);
      final handle = await old.open(mode: FileMode.append);
      try {
        await handle.truncate(64 * 1024 * 1024);
      } finally {
        await handle.close();
      }
      await history.record(_drive, _portable(2), beforeSync: false);
      expect(await old.exists(), isFalse);
      expect(await old.parent.exists(), isFalse);
      expect(await history.list(_drive), hasLength(1));
    });
  }

  test(
    'invalid writes leave history intact and changed files fail verification',
    () async {
      await history.record(_drive, _portable(1), beforeSync: false);
      final first = (await history.list(_drive)).single;
      final file = await onlyFile();
      final invalid = _portable(2).replaceFirst('"version":1', '"version":2');
      await expectLater(
        history.record(_drive, invalid, beforeSync: true),
        throwsFormatException,
      );
      expect(await history.read(_drive, first), contains('version-1'));
      await file.writeAsString(_portable(3));
      await expectLater(history.read(_drive, first), throwsFormatException);
      await history.record(_drive, _portable(1), beforeSync: true);
      final latest = (await history.list(_drive)).first;
      expect(latest.id, isNot(first.id));
      expect(await history.read(_drive, latest), contains('version-1'));
    },
  );
}
