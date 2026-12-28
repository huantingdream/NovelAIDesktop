import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_restore.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/snippet_dedup.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _drive = GoogleDriveConfig(syncConfig: true);
const _empty = AppPersistedState(drive: _drive);
const _ask = DriveConflictPolicy.ask;
const _merge = DriveConflictPolicy.merge;
const _id = 'retired';
const _category = SnippetCategory(name: _id, target: SnippetTarget.positive);
const _snippet = Snippet(
  id: _id,
  name: 'Word',
  category: _id,
  subgroup: 'Old subgroup',
  content: 'first version',
  target: SnippetTarget.positive,
  updatedAt: 10,
);
final _storage = StorageService();
final _save = _storage.buildPortableBackupJson;

AppPersistedState _live(int stamp) => AppPersistedState(
  drive: _drive,
  snippets: [_snippet.copyWith(updatedAt: stamp)],
  presets: [Preset(id: _id, name: 'Template', updatedAt: stamp)],
  categories: const [_category],
  categoryUpdatedAt: {_id: stamp},
  stories: [StoryDocument(id: _id, title: 'Story', updatedAtMs: stamp)],
  galleryCollections: [
    GalleryCollection(id: _id, name: 'Album', updatedAtMs: stamp),
  ],
);

AppPersistedState _deleted(Map<String, int> marks) => AppPersistedState(
  drive: _drive,
  deletedPresetIds: marks,
  deletedSnippetIds: marks,
  deletedCategoryTimestamps: marks,
  deletedStoryIds: marks,
  deletedGalleryCollectionIds: marks,
);

void _verifyDeletions(AppPersistedState state, Map<String, int> marks) {
  expect(state.presets, isEmpty);
  expect(state.snippets, isEmpty);
  expect(state.categories, isEmpty);
  // An empty bookshelf may have a starter document on a new installation.
  expect(state.stories.map((s) => s.id), isNot(contains(_id)));
  expect(state.galleryCollections, isEmpty);
  for (final map in [
    state.deletedPresetIds,
    state.deletedSnippetIds,
    state.deletedCategoryTimestamps,
    state.deletedStoryIds,
    state.deletedGalleryCollectionIds,
  ]) {
    expect(map.length, marks.length);
    expect(map[_id], marks[_id]);
  }
}

const _retained = StoryChapter(
  id: 'keep',
  title: 'Keep',
  text: 'Keep',
  updatedAtMs: 1,
);
const _chapter = StoryChapter(
  id: _id,
  title: 'Old',
  text: 'Removed',
  volumeId: _id,
  updatedAtMs: 10,
);
const _volume = StoryVolume(id: _id, title: 'First volume', updatedAtMs: 10);
const _art = StoryIllustration(
  id: _id,
  chapterId: _id,
  cloudFileId: 'image',
  updatedAtMs: 10,
);

AppPersistedState _book({
  int? live,
  Map<String, int> marks = const {},
  int? modified,
  StoryChapter first = _retained,
  int priorDeletionMs = 0,
}) => AppPersistedState(
  drive: _drive,
  stories: [
    StoryDocument(
      id: 'story',
      title: 'Title',
      updatedAtMs: modified ?? live ?? marks[_id]!,
      priorDeletionMs: priorDeletionMs,
      book: StoryBook(
        chapters: [
          first,
          if (live != null) _chapter.copyWith(updatedAtMs: live),
        ],
        volumes: [if (live != null) _volume.copyWith(updatedAtMs: live)],
        deletedChapters: marks,
        deletedVolumes: marks,
      ),
      illustrations: [if (live != null) _art.copyWith(updatedAtMs: live)],
      deletedIllustrations: marks,
      coverIllustrationId: live != null ? _id : '',
    ),
  ],
);

void _verifyBook(
  StoryDocument doc,
  Map<String, int> marks, {
  String text = 'Keep',
}) {
  expect(doc.content, text);
  expect(doc.book.volumes, isEmpty);
  expect(doc.illustrations, isEmpty);
  expect(doc.coverIllustrationId, isEmpty);
  for (final map in [
    doc.book.deletedChapters,
    doc.book.deletedVolumes,
    doc.deletedIllustrations,
  ]) {
    expect(map.length, marks.length);
    expect(map[_id], marks[_id]);
  }
}

void main() {
  final marks = {_id: 20, for (var i = 1; i <= 2010; i++) 'later-$i': i + 20};
  final old = _live(10);
  final deleted = _deleted(marks);
  final published = DriveSyncPlan(_storage, []).syncedRevisionDigests;

  test('opening the local archive again keeps every deletion marker', () async {
    final root = await Directory.systemTemp.createTemp('offline_delete_');
    addTearDown(() => root.delete(recursive: true));
    final path = p.join(root.path, 'state.json');
    await StorageService(customFilePath: path).save(deleted);
    final reopened = await StorageService(customFilePath: path).load();
    _verifyDeletions(reopened, marks);
    final replay = DriveSyncPlan(_storage, [
      _save(old),
    ]).resolve(reopened, _ask);
    _verifyDeletions(replay.state, marks);
  });

  test(
    'startup deduplication cannot select a retired ID over a live duplicate',
    () {
      final result = SyncDedupHelper.deduplicateSnippets(
        [_snippet.copyWith(id: 'starter-stale'), _snippet.copyWith(id: 'mine')],
        existingDeletedIds: {'starter-stale': 20},
      );
      expect(result.snippets.single.id, 'mine');
      expect(result.deletedIds, {'starter-stale': 20});
      final preset = SyncDedupHelper.deduplicatePresets(
        old.presets,
        existingDeletedIds: marks,
      );
      expect(preset.presets, isEmpty);
      expect(preset.deletedIds, marks);
      final album = SyncDedupHelper.deduplicateGalleryCollections(
        old.galleryCollections,
        existingDeletedIds: marks,
        imageCollections: {
          'art': [_id],
        },
      );
      expect(album.collections, isEmpty);
      expect(album.imageCollections['art'], isEmpty);
      expect(album.deletedIds, marks);
    },
  );

  test(
    'a local whole-book deletion separates old and recreated remote rows',
    () {
      const removed = AppPersistedState(
        drive: _drive,
        deletedStoryIds: {'story': 20},
      );
      final original = _save(_book(live: 10));
      final restored = _save(_book(modified: 30));
      for (final peers in [
        [original, restored],
        [restored, original],
      ]) {
        final result = DriveSyncPlan(_storage, peers).resolve(removed, _merge);
        _verifyBook(result.state.stories.single, {_id: 20});
        expect(result.state.deletedStoryIds, isEmpty);
        final replay = DriveSyncPlan(_storage, [
          original,
        ]).resolve(result.state, _merge);
        _verifyBook(replay.state.stories.single, {_id: 20});
      }
    },
  );

  test('a stale device first seen AFTER recreation cannot reintroduce unseen chapters', () async {
    const removed = AppPersistedState(
      drive: _drive,
      deletedStoryIds: {'story': 20},
    );
    final old = _book(live: 10);
    final fresh = _book(modified: 30);
    final dir = await Directory.systemTemp.createTemp('nai-recreated-');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'state.json');
    final restored = DriveSyncPlan(_storage, [
      _save(fresh),
    ]).resolve(removed, _merge).state;
    await StorageService(customFilePath: path).save(restored);
    final reopened = await StorageService(customFilePath: path).load();
    final remote = _save(reopened);
    for (final (local, peers) in [
      (reopened, [_save(old)]),
      (old, [remote]),
      (_empty, [remote, _save(old)]),
      (_empty, [_save(old), remote]),
      (reopened, [_save(old), _save(fresh)]),
    ]) {
      final merged = DriveSyncPlan(
        _storage,
        peers,
      ).resolve(local, _merge).state;
      _verifyBook(merged.stories.single, {_id: 20});
      final newer = DriveSyncPlan(_storage, [
        _save(_book(live: 40)),
      ]).resolve(merged, _merge).state;
      expect(newer.stories.single.content, 'KeepRemoved');
    }
  });

  test('restoring a history entry keeps the deletion boundary for unknown old peers', () {
    const removed = AppPersistedState(
      drive: _drive,
      deletedStoryIds: {'story': 20},
    );
    final restored = restoreDriveConfiguration(
      removed,
      _save(_book(modified: 5)),
      _storage,
    );
    expect(restored.stories.single.priorDeletionMs, 20);
    final result = DriveSyncPlan(_storage, [
      _save(_book(live: 10)),
    ]).resolve(restored, _merge);
    _verifyBook(result.state.stories.single, {_id: 20});
    expect(
      result.state.stories.single
          .copyWith(id: 'a-different-story')
          .priorDeletionMs,
      0,
    );
  });

  test('editing a different chapter while offline does not republish rows from before a restore', () {
    final previous = _book(live: 10);
    final restored = _book(modified: 30, priorDeletionMs: 20);
    final edited = _book(
      live: 10,
      modified: 40,
      first: _retained.copyWith(text: 'Edited', updatedAtMs: 40),
    );
    for (final (local, peers) in [
      (restored, [edited]),
      (edited, [restored]),
      (_empty, [edited, restored]),
      (_empty, [restored, edited]),
    ]) {
      final plan = DriveSyncPlan(
        _storage,
        peers.map(_save).toList(),
        baseline: published(previous),
      );
      final merged = plan.resolve(local, _ask);
      expect(merged.details, isEmpty);
      _verifyBook(merged.state.stories.single, {_id: 20}, text: 'Edited');
      expect(merged.state.stories.single.priorDeletionMs, 20);
      final replay = DriveSyncPlan(
        _storage,
        [_save(edited)],
        baseline: plan.syncedRevisionDigests(merged.state),
      ).resolve(merged.state, _ask);
      expect(replay.details, isEmpty);
      _verifyBook(replay.state.stories.single, {_id: 20}, text: 'Edited');
      final subsequent = DriveSyncPlan(_storage, [
        _save(
          _book(live: 50, first: edited.stories.single.book.chapters.first),
        ),
      ]).resolve(replay.state, _merge);
      expect(subsequent.state.stories.single.content, 'EditedRemoved');
      expect(subsequent.state.stories.single.illustrations.single.id, _id);
    }
  });

  test('a restored book keeps explicit restores, undated rows and newly edited rows', () {
    final restored = _book(modified: 30, priorDeletionMs: 20);
    for (final incoming in [
      _book(live: 10, modified: 40, priorDeletionMs: 20),
      _book(live: 0, modified: 40),
      _book(live: 40),
    ]) {
      for (final (local, remote) in [
        (restored, incoming),
        (incoming, restored),
      ]) {
        final merged = DriveSyncPlan(_storage, [
          _save(remote),
        ]).resolve(local, _merge);
        final story = merged.state.stories.single;
        expect(story.content, 'KeepRemoved');
        expect(story.book.volumes.single.id, _id);
        expect(story.illustrations.single.id, _id);
      }
    }
  });

  test('an explicit decision to keep a pre-restore row advances its clock', () {
    final restored = _book(modified: 30, priorDeletionMs: 20);
    final edited = _book(live: 10, modified: 40);
    for (final (local, peer, choice) in [
      (restored, edited, DriveConflictPolicy.remote),
      (edited, restored, DriveConflictPolicy.local),
    ]) {
      final result = DriveSyncPlan(_storage, [_save(peer)]).resolve(
        local,
        _merge,
        conflictsOnly: true,
        choices: {
          for (final kind in ['chapter', 'volume', 'illustration'])
            '$kind/story/$_id': choice,
        },
      );
      final story = result.state.stories.single;
      expect(story.book.chapters.last.updatedAtMs, greaterThan(20));
      expect(story.book.volumes.single.updatedAtMs, greaterThan(20));
      expect(story.illustrations.single.updatedAtMs, greaterThan(20));
      final replay = DriveSyncPlan(_storage, [
        _save(result.state),
      ]).resolve(restored, _merge);
      expect(replay.state.stories.single.content, 'KeepRemoved');
    }
  });

  test('a title change while aggregating three peers retains the whole-book deletion', () {
    final restored = _book(modified: 30, priorDeletionMs: 20);
    final renamed = AppPersistedState(
      drive: _drive,
      stories: [
        _book(modified: 40).stories.single
            .copyWith(title: 'Revised', updatedAtMs: 40),
      ],
    );
    final result = DriveSyncPlan(_storage, [
      _save(_book(live: 10, modified: 50)),
      _save(renamed),
      _save(restored),
    ]).resolve(_empty, _ask);
    final story = result.state.stories.single;
    expect(story.title, 'Revised');
    _verifyBook(story, {_id: 20});
  });

  test(
    'a newer legacy document has no chapter IDs to infer a removal from',
    () {
      final legacy = _book(
        live: 10,
        modified: 40,
      ).stories.single.toPortableJson()..remove('book');
      final payload = jsonEncode({
        'stories': [legacy],
      });
      final result = DriveSyncPlan(_storage, [
        payload,
      ]).resolve(_book(modified: 30, priorDeletionMs: 20), _merge);
      expect(result.state.stories.single.content, legacy['content']);
      expect(result.state.stories.single.illustrations.single.id, _id);
    },
  );

  test('a separately re-created book never inherits rows from before the whole-book deletion', () {
    final original = _book(live: 10);
    final removed = _save(
      const AppPersistedState(deletedStoryIds: {'story': 20}),
    );
    final restored = _save(_book(modified: 30));
    for (final peers in [
      [removed, restored],
      [restored, removed],
    ]) {
      final plan = DriveSyncPlan(
        _storage,
        peers,
        baseline: published(original),
      );
      final result = plan.resolve(original, _ask);
      expect(result.details, isEmpty);
      _verifyBook(result.state.stories.single, {_id: 20});
      expect(result.state.deletedStoryIds, isEmpty);
      final replay = DriveSyncPlan(_storage, [
        _save(original),
      ]).resolve(result.state, _merge);
      _verifyBook(replay.state.stories.single, {_id: 20});
    }
  });

  test(
    'strict sync rejects a broken peer instead of publishing a partial merge',
    () {
      final peers = [_save(old), '{"snippets":'];
      expect(
        () => DriveSyncPlan(_storage, peers, strict: true),
        throwsFormatException,
      );
      final legacy = DriveSyncPlan(_storage, peers).resolve(_empty, _merge);
      expect(legacy.state.presets.single.id, _id);
    },
  );

  test('more than 2,000 later deletions preserve the oldest marker through repeated and reordered syncs', () {
    final clean = SyncDedupHelper.pruneTombstones({
      ...marks,
      '': 1,
      ' ': 2,
      'zero': 0,
      'negative': -1,
    });
    expect(clean, marks);
    final archived = _save(deleted);
    final stale = _save(old);
    for (final (local, peers) in [
      (deleted, [stale]),
      (old, [archived]),
      (_empty, [archived, stale]),
      (_empty, [stale, archived]),
    ]) {
      final plan = DriveSyncPlan(_storage, peers);
      final merged = plan.resolve(local, _ask);
      expect(merged.conflicts, 0);
      _verifyDeletions(merged.state, marks);
      final replay = DriveSyncPlan(
        _storage,
        [_save(merged.state), stale],
        baseline: plan.syncedRevisionDigests(merged.state),
      ).resolve(_empty, _merge);
      _verifyDeletions(replay.state, marks);
    }
  });

  test('old Chrome rows cannot defeat a timestamped delete, a later re-creation can', () {
    final chrome = jsonEncode({
      'items': [
        {'id': _id, 'name': 'Template', 'updatedAt': 20},
        {'id': 'fresh', 'name': 'New template', 'updatedAt': 21},
      ],
      'snippets': [_snippet.toJson()],
      'settings': {
        'snippetCategories': [_category.toJson()],
      },
    });
    final result = DriveSyncPlan(_storage, [
      chrome,
    ]).resolve(_deleted({_id: 20, 'fresh': 20}), _merge).state;
    expect(result.presets.single.id, 'fresh');
    expect(result.deletedPresetIds, {_id: 20});
    expect(result.snippets, isEmpty);
    expect(result.categories, isEmpty);
  });

  test('a newer restore of unchanged content survives a pre-deletion baseline on either device', () {
    final newer = _live(30);
    final removed = _deleted({_id: 20});
    for (final (local, peer) in [(removed, newer), (newer, removed)]) {
      final result = DriveSyncPlan(_storage, [
        _save(peer),
      ], baseline: published(old)).resolve(local, _ask);
      expect(result.details, isEmpty);
      final state = result.state;
      expect(state.presets.single.updatedAt, 30);
      expect(state.snippets.single.updatedAt, 30);
      expect(state.stories.single.updatedAtMs, 30);
      expect(state.galleryCollections.single.updatedAtMs, 30);
      expect(state.categories.single.name, _id);
      expect(state.deletedPresetIds, isEmpty);
      expect(state.deletedSnippetIds, isEmpty);
      expect(state.deletedStoryIds, isEmpty);
      expect(state.deletedGalleryCollectionIds, isEmpty);
      expect(state.deletedCategoryTimestamps, isEmpty);
    }
  });

  test('a newer text edit keeps its text without bringing back an obsolete category', () {
    const retired = AppPersistedState(
      drive: _drive,
      deletedCategoryTimestamps: {_id: 20},
    );
    final edited = AppPersistedState(
      drive: _drive,
      snippets: [_snippet.copyWith(content: 'new text', updatedAt: 30)],
      categories: const [_category],
      categoryUpdatedAt: const {_id: 10},
    );
    for (final (local, peer) in [(retired, edited), (edited, retired)]) {
      final result = DriveSyncPlan(_storage, [
        _save(peer),
      ], baseline: published(old)).resolve(local, _merge);
      final item = result.state.snippets.single;
      expect(item.content, 'new text');
      expect(item.category, isEmpty);
      expect(item.subgroup, isNull);
      expect(item.updatedAt, greaterThan(30));
      expect(result.state.categories, isEmpty);
      expect(result.state.deletedCategoryTimestamps, {_id: 20});
    }
  });

  test('an intentional new assignment survives subsequent replay of the old category deletion', () {
    const removed = AppPersistedState(
      drive: _drive,
      deletedCategoryTimestamps: {_id: 20},
    );
    final base = AppPersistedState(
      drive: _drive,
      snippets: [_snippet.copyWith(category: 'Previous')],
      categories: const [_category],
    );
    final moved = AppPersistedState(
      drive: _drive,
      categories: const [_category],
      categoryUpdatedAt: const {_id: 10},
      snippets: [_snippet.copyWith(updatedAt: 30)],
    );
    final plan = DriveSyncPlan(_storage, [
      _save(moved),
    ], baseline: published(base));
    final result = plan.resolve(removed, _merge);
    expect(result.state.snippets.single.category, _id);
    expect(result.state.categoryUpdatedAt[_id], 30);
    final replay = DriveSyncPlan(_storage, [
      _save(result.state),
    ]).resolve(removed, _merge);
    expect(replay.state.snippets.single.category, _id);
    expect(replay.state.deletedCategoryTimestamps, isEmpty);
  });

  test('chapter, volume and illustration tombstones survive a stale book with a newer outer timestamp', () {
    final current = _book(marks: marks);
    final stale = _book(live: 10, modified: 5000);
    final mixed = _book(live: 20, marks: marks);
    for (final (local, peers) in [
      (current, [stale]),
      (stale, [current]),
      (_empty, [current, stale]),
      (_empty, [stale, current]),
      (_empty, [mixed]),
      (mixed, <AppPersistedState>[]),
    ]) {
      final plan = DriveSyncPlan(_storage, peers.map(_save).toList());
      final result = plan.resolve(local, _merge);
      _verifyBook(result.state.stories.single, marks);
    }
  });

  test('restoring book rows with the same content or explicitly selecting them wins and stays published', () {
    final removed = _book(marks: {_id: 20});
    final original = _book(live: 10);
    for (final explicit in [false, true]) {
      final incoming = explicit ? original : _book(live: 30);
      final plan = DriveSyncPlan(_storage, [
        _save(incoming),
      ], baseline: published(original));
      final result = plan.resolve(
        removed,
        _merge,
        conflictsOnly: explicit,
        choices: {
          if (explicit)
            for (final kind in ['chapter', 'volume', 'illustration'])
              '$kind/story/$_id': DriveConflictPolicy.remote,
        },
      );
      final doc = result.state.stories.single;
      expect(doc.book.chapters.last.updatedAtMs, greaterThan(20));
      expect(doc.book.volumes.single.updatedAtMs, greaterThan(20));
      expect(doc.illustrations.single.updatedAtMs, greaterThan(20));
      expect(doc.book.deletedChapters, isEmpty);
      expect(doc.book.deletedVolumes, isEmpty);
      expect(doc.deletedIllustrations, isEmpty);
      final offline = DriveSyncPlan(_storage, [
        _save(result.state),
      ]).resolve(removed, _merge);
      expect(offline.state.stories.single.illustrations.single.id, _id);
      expect(offline.state.stories.single.content, 'KeepRemoved');
    }
  });
}
