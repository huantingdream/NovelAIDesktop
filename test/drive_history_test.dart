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

  Future<File> onlyFile() =>
      root.list(recursive: true).where((f) => f is File).cast<File>().single;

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
      expect(await (await onlyFile()).readAsString(), raw);
      final data = jsonDecode(raw) as Map;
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

  test('pruning considers disk bytes as well as the count', () async {
    await history.record(_drive, _portable(1), beforeSync: true);
    final old = await onlyFile();
    final handle = await old.open(mode: FileMode.append);
    try {
      await handle.truncate(64 * 1024 * 1024);
    } finally {
      await handle.close();
    }
    await history.record(_drive, _portable(2), beforeSync: false);
    expect(await old.exists(), isFalse);
    expect(await history.list(_drive), hasLength(1));
  });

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
