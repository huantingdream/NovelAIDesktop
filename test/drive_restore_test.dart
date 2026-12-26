import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_restore.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

const _future = 5000000000000;
const _drive = GoogleDriveConfig(syncConfig: true, deviceId: 'local');
const _snippet = Snippet(
  id: 's',
  category: 'style',
  name: 'name',
  target: SnippetTarget.positive,
  content: 'before',
  subgroup: 'ink',
  updatedAt: 25,
);
const _style = SnippetCategory(
  name: 'style',
  target: SnippetTarget.positive,
  subgroups: ['ink'],
);

void main() {
  final storage = StorageService();
  String save(AppPersistedState state) =>
      storage.buildPortableBackupJson(state);

  test(
    'Revert re-stamps edits, revivals, removals and image unassignments',
    () {
      const history = AppPersistedState(
        presets: [
          Preset(id: 'old', name: 'restore', updatedAt: 10),
          Preset(id: 'same', name: 'unchanged', updatedAt: 10),
        ],
        deletedPresetIds: {'gone': 10, 'prior': 15},
        snippets: [_snippet],
        categories: [
          _style,
          SnippetCategory(name: 'empty', target: SnippetTarget.negative),
        ],
        categoryUpdatedAt: {'style': _future},
        stories: [StoryDocument(id: 't', title: 'before', updatedAtMs: 10)],
        galleryCollections: [GalleryCollection(id: 'g', name: 'old album')],
        galleryImageCollections: {
          'path:pic.png': ['g'],
          'path:same.png': ['g'],
        },
        galleryImageCollectionsUpdatedAt: {
          'path:pic.png': 40,
          'path:same.png': 30,
        },
        usageEvents: [UsageEvent(id: 'past', timestampMs: 1, count: 3)],
      );
      final current = AppPersistedState(
        drive: _drive,
        archive: const ArchiveConfig(fileTemplate: 'current'),
        usageEvents: const [UsageEvent(id: 'now', timestampMs: 10, count: 2)],
        storyEvents: const [
          StoryUsageEvent(
            id: 'pass',
            timestampMs: 20,
            storyId: 't',
            charsAdded: 2,
          ),
        ],
        presets: const [
          Preset(id: 'same', name: 'unchanged', updatedAt: 20),
          Preset(id: 'gone', name: 'new', updatedAt: _future),
        ],
        deletedPresetIds: const {'old': _future, 'prior': 30},
        snippets: [
          _snippet.copyWith(content: 'after', subgroup: 'paint', updatedAt: 34),
          _snippet.copyWith(id: 'extra', category: 'new', updatedAt: 90),
        ],
        categories: [
          _style.copyWith(subgroups: ['paint']),
        ],
        categoryUpdatedAt: const {'style': 34, 'new': 90},
        deletedCategoryNames: const {'empty', 'hidden'},
        deletedCategoryTimestamps: const {'empty': _future},
        stories: const [StoryDocument(id: 'new', title: 'new')],
        deletedStoryIds: const {'t': 35},
        galleryCollections: const [
          GalleryCollection(id: 'g', name: 'new album', updatedAtMs: _future),
          GalleryCollection(id: 'new', name: 'extra'),
        ],
        galleryImageCollections: const {
          'path:pic.png': ['new'],
          'path:added.png': ['g'],
          'local:Drive/same.png': ['g'],
        },
        galleryImageCollectionsUpdatedAt: const {
          'path:pic.png': 60,
          'path:added.png': _future,
          'local:Drive/same.png': 50,
        },
      );
      final result = restoreDriveConfiguration(current, save(history), storage);
      expect(result.drive, same(current.drive));
      expect(result.archive, same(current.archive));
      expect(result.usageEvents, same(current.usageEvents));
      expect(result.storyEvents, same(current.storyEvents));
      expect(result.presets.first.updatedAt, greaterThan(_future));
      expect(result.presets.last.updatedAt, 20);
      expect(result.deletedPresetIds['gone'], greaterThan(_future));
      expect(result.deletedPresetIds['prior'], 30);
      expect(result.deletedPresetIds.containsKey('old'), isFalse);
      expect(result.snippets.single.content, 'before');
      expect(result.snippets.single.subgroup, 'ink');
      expect(result.snippets.single.updatedAt, greaterThan(_future));
      expect(result.deletedSnippetIds['extra'], greaterThan(90));
      expect(result.categories.first.subgroups, ['ink']);
      expect(result.categoryUpdatedAt['style'], greaterThan(_future));
      expect(result.categoryUpdatedAt['empty'], greaterThan(_future));
      expect(result.deletedCategoryNames, {'hidden', 'new'});
      expect(result.deletedCategoryTimestamps['new'], greaterThan(90));
      expect(result.deletedCategoryTimestamps.containsKey('empty'), isFalse);
      expect(result.stories.single.title, 'before');
      expect(result.stories.single.updatedAtMs, greaterThan(35));
      expect(result.deletedStoryIds['new'], isPositive);
      expect(result.deletedStoryIds.containsKey('t'), isFalse);
      expect(result.galleryCollections.single.name, 'old album');
      expect(
        result.galleryCollections.single.updatedAtMs,
        greaterThan(_future),
      );
      expect(result.deletedGalleryCollectionIds['new'], isPositive);
      expect(result.galleryImageCollections['path:added.png'], isEmpty);
      expect(
        result.galleryImageCollectionsUpdatedAt['path:added.png'],
        greaterThan(_future),
      );
      expect(result.galleryImageCollections['path:pic.png'], ['g']);
      expect(
        result.galleryImageCollectionsUpdatedAt['path:pic.png'],
        greaterThan(60),
      );
      expect(result.galleryImageCollectionsUpdatedAt['path:same.png'], 50);
      expect(current.snippets.first.content, 'after');
      expect(current.galleryImageCollections['path:added.png'], ['g']);

      final again = restoreDriveConfiguration(result, save(history), storage);
      expect(again.deletedSnippetIds, result.deletedSnippetIds);
      expect(again.snippets.single.updatedAt, result.snippets.single.updatedAt);
      expect(again.categoryUpdatedAt, result.categoryUpdatedAt);
      expect(
        again.galleryImageCollectionsUpdatedAt,
        result.galleryImageCollectionsUpdatedAt,
      );

      final peer = DriveSyncPlan(storage, [
        save(result),
      ]).resolve(current, DriveConflictPolicy.merge).state;
      expect(peer.snippets.single.content, 'before');
      expect(peer.deletedCategoryTimestamps, contains('new'));
      expect(peer.galleryImageCollections['path:added.png'], isEmpty);
      expect(peer.galleryImageCollections['path:pic.png'], ['g']);
    },
  );

  test('A history revision without usage can restore an empty library', () {
    final raw =
        jsonDecode(save(const AppPersistedState())) as Map<String, dynamic>
          ..remove('events')
          ..remove('storyEvents');
    const current = AppPersistedState(
      drive: _drive,
      snippets: [_snippet],
      usageEvents: [UsageEvent(id: 'local', timestampMs: 3, count: 2)],
    );
    final restored = restoreDriveConfiguration(
      current,
      jsonEncode(raw),
      storage,
    );
    expect(restored.snippets, isEmpty);
    expect(restored.deletedSnippetIds['s'], greaterThan(25));
    expect(restored.deletedCategoryTimestamps['style'], greaterThan(25));
    expect(restored.usageEvents.single.count, 2);
  });

  test('Rejects malformed, partial and ambiguous history before replacing anything', () {
    const current = AppPersistedState(drive: _drive, snippets: [_snippet]);
    final raw = jsonDecode(save(current)) as Map<String, dynamic>;
    for (final text in [
      '{broken',
      '{}',
      jsonEncode({...raw, 'source': 'other'}),
      jsonEncode({...raw, 'prefs': {}}),
      jsonEncode({...raw, 'snippets': null}),
      jsonEncode({
        ...raw,
        'presets': [{}],
      }),
      jsonEncode({
        ...raw,
        'snippets': [_snippet.toJson(), _snippet.toJson()],
      }),
      jsonEncode({
        ...raw,
        'snippets': [
          {..._snippet.toJson(), 'updatedAt': 'bad'},
        ],
      }),
      jsonEncode({
        ...raw,
        'prefs': {...raw['prefs'] as Map, 'galleryImageCollections': []},
      }),
    ]) {
      expect(
        () => restoreDriveConfiguration(current, text, storage),
        throwsFormatException,
      );
    }
    expect(current.snippets.single.content, 'before');
  });
}
