import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/cache_budget.dart';
import 'package:novel_ai_desktop/core/services/local_archive.dart';
import 'package:novel_ai_desktop/core/services/state_journal.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/storage_space.dart';
import 'package:novel_ai_desktop/core/services/store_codec.dart';
import 'package:path/path.dart' as p;

// Same story ID throughout. Restoring an earlier edit must reuse its objects.
AppPersistedState _revision(String edit) => AppPersistedState(
  stories: [
    StoryDocument(
      id: 'novel',
      title: '长篇',
      book: StoryBook(
        chapters: [StoryChapter(id: 'one', title: '序', text: edit)],
        deletedChapters: const {'chapter': 2},
        deletedVolumes: const {'volume': 3},
      ),
      deletedIllustrations: const {'picture': 4},
    ),
  ],
  storyEvents: [
    StoryUsageEvent(id: edit, timestampMs: 5, storyId: 'novel', charsAdded: 1),
  ],
  deletedStoryIds: const {'removed-story': 1},
  deletedGalleryCollectionIds: const {'album': 1},
  deletedSnippetIds: const {'snippet': 1},
  deletedCategoryNames: const {'legacy', 'shared'},
  deletedCategoryTimestamps: const {'shared': 1},
  deletedPresetIds: {for (var i = 0; i < 256; i++) 'removed-preset-$i': 1},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File config;
  late StorageService storage;
  late CacheBudget cache;
  late Set<String> a, b, c;

  StorageService reopen() => StorageService(customFilePath: config.path);
  File object(String name) => File(p.join(LocalArchive(config).dir.path, name));
  int bytes(Iterable<String> names) =>
      names.fold(0, (n, name) => n + object(name).lengthSync());
  Future<File> sample(String dir, String name, [String body = 'data']) async {
    final file = File(p.join(root.path, dir, name));
    await file.parent.create(recursive: true);
    return file.writeAsString(body);
  }

  Future<Set<String>> save(String edit) async {
    await storage.save(_revision(edit));
    final json = jsonDecode(await config.readAsString()) as JsonObject;
    final shelf = json[StoreCodec.shelf] as String;
    final index = StoreCodec.inflate(await object(shelf).readAsBytes());
    return {
      shelf,
      ...StoreCodec.bookNames(index),
      json[StoreCodec.usage] as String,
    };
  }

  Future<AppPersistedState> restorePrevious() async {
    final other = reopen();
    await config.writeAsString('{"truncated":');
    await expectLater(other.load(), throwsA(isA<StateReadFailure>()));
    await other.recover(previous: true);
    return other.load();
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nai-cleanup-');
    addTearDown(() => root.delete(recursive: true));
    config = File(p.join(root.path, 'state.json'));
    cache = CacheBudget(temporary: root, applicationCache: root);
    storage = reopen();
    a = await save('A');
    b = await save('B');
    c = await save('C');
  });

  test('Preview counts disjoint groups and cleanup preserves C, rollback B and all deletion records', () async {
    final draft = await storage.studioDraftFile();
    await draft.writeAsString('draft');
    final protected = [
      draft,
      await sample('StoryAssets', 'image.png'),
      await sample('Recovery', 'unreadable'),
      await sample('drive_history', 'previous.json'),
      await sample('Output', 'original.png'),
      await sample('novelai_drive_thumbs', 'cloud.thumb'),
      config,
      StateJournal.previous(config),
    ];
    final before = {
      for (final file in protected) file: await file.readAsBytes(),
    };
    final report = await storage.inspectStorage(cache);
    expect(report.failures, 0);
    expect(report.storyCount, 1);
    expect(
      report.storyBytes,
      bytes(c.where((name) => !name.startsWith('usage-'))),
    );
    expect(
      report.usageBytes,
      bytes(c.where((name) => name.startsWith('usage-'))),
    );
    expect(
      report.backupBytes,
      bytes(b) + await StateJournal.previous(config).length() + 8,
    );
    expect(report.draftBytes, 5);
    expect(report.assetBytes, 4);
    expect(report.cacheBytes, 4);
    expect(report.retiredBytes, bytes(a));
    expect(report.reclaimableBytes, bytes(a));
    expect(report.tombstoneCount, 264);
    expect(await config.readAsString(), contains('deletionArchive'));

    final after = await storage.cleanStorage(report, cache);
    expect(after.reclaimableBytes, 0);
    expect(after.retiredBytes, 0);
    expect(after.tombstoneCount, report.tombstoneCount);
    for (final name in a) {
      expect(await object(name).exists(), isFalse);
    }
    for (final entry in before.entries) {
      expect(await entry.key.readAsBytes(), entry.value);
    }
    final current = await reopen().load();
    expect(current.stories.single.content, 'C');
    expect(current.storyEvents.single.id, 'C');
    expect(current.deletedPresetIds, _revision('C').deletedPresetIds);
    expect(current.deletedStoryIds, _revision('C').deletedStoryIds);
    final previous = await restorePrevious();
    expect(previous.stories.single.content, 'B');
    expect(previous.storyEvents.single.id, 'B');
  });

  for (final rollback in [false, true]) {
    test(
      'A referenced again as ${rollback ? "rollback" : "current"} survives an older preview',
      () async {
        final report = await storage.inspectStorage(cache);
        expect(await save('A'), a);
        if (rollback) await save('D');
        final after = await storage.cleanStorage(report, cache);
        // B and possibly C were retired after the user reviewed the list.
        expect(after.reclaimableBytes, bytes(rollback ? {...b, ...c} : b));
        expect(bytes(a), greaterThan(0));
        final state = rollback
            ? await restorePrevious()
            : await reopen().load();
        expect(state.stories.single.content, 'A');
        expect(state.storyEvents.single.id, 'A');
      },
    );
  }

  test('Preview must be genuine, owned by the service and used once', () async {
    final thumb = await sample('novelai_drive_thumbs', 'cached.thumb');
    final report = await storage.inspectStorage(cache);
    final conflict = throwsA(isA<StateConflict>());
    await expectLater(
      reopen().cleanStorage(report, cache, clearCache: true),
      conflict,
    );
    await expectLater(
      storage.cleanStorage(
        const StorageSpace(cacheBytes: 4),
        cache,
        clearCache: true,
      ),
      conflict,
    );
    await storage.cleanStorage(report, cache);
    await expectLater(
      storage.cleanStorage(report, cache, clearCache: true),
      conflict,
    );
    expect(await thumb.readAsString(), 'data');
  });

  test(
    'An external commit invalidates cleanup before any files are removed',
    () async {
      final thumb = await sample('novelai_drive_thumbs', 'cached.thumb');
      final report = await storage.inspectStorage(cache);
      final other = reopen();
      await other.load();
      await other.save(_revision('D'));
      await expectLater(
        storage.cleanStorage(report, cache, clearCache: true),
        throwsA(isA<StateConflict>()),
      );
      expect(bytes({...a, ...b, ...c}), greaterThan(0));
      expect(await thumb.exists(), isTrue);
      expect((await reopen().load()).stories.single.content, 'D');
    },
  );

  test(
    'Cleanup skips unrelated files, newly created caches and replaced entries',
    () async {
      final foreign = gzip.encode(utf8.encode('{"title":"foreign"}'));
      final outside = object('book-${StoreCodec.digest(foreign)}.gz');
      await outside.writeAsBytes(foreign);
      final unchanged = await sample('novelai_drive_thumbs', 'old.thumb');
      final replaced = await sample('novelai_drive_thumbs', 'replaced.thumb');
      final vector = await sample('vibes-v1', '${'a' * 64}.bin');
      final original = await sample('vibes-v1', 'my-original.png');
      final nested = await sample(
        p.join('novelai_drive_thumbs', 'other'),
        'child.thumb',
      );
      final report = await storage.inspectStorage(cache);
      expect(report.cacheBytes, 12);
      expect(report.retiredBytes, bytes(a) + foreign.length);
      expect(report.reclaimableBytes, bytes(a));
      await replaced.writeAsString('kept');
      await replaced.setLastModified(DateTime.utc(2015));
      final recent = await sample('novelai_drive_thumbs', 'recent.thumb');
      final after = await storage.cleanStorage(report, cache, clearCache: true);
      expect(after.cacheBytes, 8);
      expect(after.reclaimableBytes, 0);
      expect(await outside.readAsBytes(), foreign);
      expect(await replaced.readAsString(), 'kept');
      for (final file in [original, nested, recent]) {
        expect(await file.readAsString(), 'data');
      }
      for (final file in [unchanged, vector]) {
        expect(await file.exists(), isFalse);
      }
    },
  );

  test(
    'Swapping a cache directory or retired object for a link never follows it',
    () async {
      final cached = await sample('vibes-v1', '${'b' * 64}.bin');
      final preview = await storage.inspectStorage(cache);
      final outside = await cached.parent.rename(p.join(root.path, 'external'));
      final cacheLink = Link(cached.parent.path);
      try {
        await cacheLink.create(outside.path);
      } on FileSystemException catch (e) {
        if (!Platform.isWindows || e.osError?.errorCode != 1314) rethrow;
        markTestSkipped(
          'Windows does not permit this account to create links.',
        );
        return;
      }
      final retired = object(a.first);
      final target = await retired.rename(p.join(outside.path, 'kept.gz'));
      final expected = await target.readAsBytes();
      final retiredLink = await Link(retired.path).create(target.path);
      final after = await storage.cleanStorage(
        preview,
        cache,
        clearCache: true,
      );
      expect(after.cacheBytes, 0);
      expect(await cacheLink.exists(), isTrue);
      expect(await retiredLink.exists(), isTrue);
      expect(await target.readAsBytes(), expected);
      expect(
        await File(p.join(outside.path, p.basename(cached.path)))
            .readAsString(),
        'data',
      );
    },
  );

  test(
    'Quarantined saves retain every possible dependency through later cleanup',
    () async {
      final originals = {
        for (final name in {...a, ...b, ...c})
          name: await object(name).readAsBytes(),
      };
      const damaged = '{"version":3,"bookshelfRef":';
      await config.writeAsString(damaged);
      await expectLater(storage.load(), throwsA(isA<StateReadFailure>()));
      await storage.recover(previous: true);
      final fresh = await save('D');
      await save('E');
      await save('F');
      final preview = await storage.inspectStorage(cache);
      expect(preview.reclaimableBytes, bytes(fresh));
      final after = await storage.cleanStorage(preview, cache);
      expect(after.reclaimableBytes, 0);
      final recovery = Directory(p.join(root.path, 'Recovery'));
      final quarantined = await recovery.list().single as File;
      expect(await quarantined.readAsString(), damaged);
      for (final entry in originals.entries) {
        expect(await object(entry.key).readAsBytes(), entry.value);
      }
      expect((await reopen().load()).stories.single.content, 'F');
    },
  );

  test(
    'A damaged rollback book blocks deletion of retired data and caches',
    () async {
      final thumb = await sample('novelai_drive_thumbs', 'file.thumb');
      final report = await storage.inspectStorage(cache);
      await object(b.firstWhere((name) => name.startsWith('book-')))
          .writeAsString('broken');
      await expectLater(
        storage.cleanStorage(report, cache, clearCache: true),
        throwsFormatException,
      );
      expect(bytes(a), greaterThan(0));
      expect(await thumb.exists(), isTrue);
      expect((await reopen().load()).stories.single.content, 'C');
    },
  );

  test(
    'damaged quarantined files stay protected without blocking later cleanup',
    () async {
      final damaged = object(c.firstWhere((name) => name.startsWith('book-')));
      await damaged.writeAsString('unreadable');
      await expectLater(storage.load(), throwsA(isA<StateReadFailure>()));
      await storage.recover(previous: true);
      final retired = await save('D');
      await save('E');
      await save('F');
      final before = await storage.inspectStorage(cache);
      expect(before.reclaimableBytes, bytes(retired));
      final after = await storage.cleanStorage(before, cache);
      expect(after.reclaimableBytes, 0);
      expect(await damaged.readAsString(), 'unreadable');
    },
  );

  test('Automatic retirement bounds old versions without deleting foreign files, drafts or rollback', () async {
    final other = object('book-${'f' * 64}.gz');
    await other.writeAsString('not owned');
    final draft = await storage.studioDraftFile();
    await draft.writeAsString('work in progress');
    for (var i = 0; i < 12; i++) {
      await storage.save(_revision('edit-$i'));
    }
    for (final name in a) {
      expect(await object(name).exists(), isFalse);
    }
    expect(await other.readAsString(), 'not owned');
    expect(await draft.readAsString(), 'work in progress');
    expect((await reopen().load()).stories.single.content, 'edit-11');
    expect((await restorePrevious()).stories.single.content, 'edit-10');
  });
}
