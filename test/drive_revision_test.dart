import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

const _drive = GoogleDriveConfig(syncConfig: true);

AppPersistedState _state(String text, int time) => AppPersistedState(
  drive: _drive,
  presets: [Preset(id: 'p', name: text, updatedAt: time)],
  snippets: [
    Snippet(
      id: 's',
      name: 'snippet',
      target: SnippetTarget.positive,
      content: text,
      category: 'style',
      updatedAt: time,
    ),
  ],
  categories: [
    SnippetCategory(
      name: 'style',
      target: SnippetTarget.positive,
      subgroups: [text, 'other'],
    ),
  ],
  categoryUpdatedAt: {'style': time},
  stories: [StoryDocument(id: 't', title: text, updatedAtMs: time)],
  galleryCollections: [
    GalleryCollection(id: 'g', name: text, updatedAtMs: time),
  ],
);

void _expectContent(AppPersistedState state, String text) {
  expect(state.presets.single.name, text);
  expect(state.snippets.single.content, text);
  expect(state.categories.single.subgroups, unorderedEquals([text, 'other']));
  expect(state.stories.single.title, text);
  expect(state.galleryCollections.single.name, text);
}

void main() {
  final storage = StorageService();
  final initial = _state('original', 10);
  final edited = _state('edited', 20);
  final emptyPlan = DriveSyncPlan(storage, const []);
  final baseline = emptyPlan.syncedRevisionDigests(initial);

  DriveSyncPlan plan(AppPersistedState remote, Map<String, String> saved) =>
      DriveSyncPlan(storage, [
        storage.buildPortableBackupJson(remote),
      ], baseline: saved);

  test('Digests exclude content text, timestamps and subgroup order', () {
    expect(
      baseline.keys,
      containsAll([
        'preset/p',
        'snippet/s',
        'story/t',
        'galleryCollection/g',
        'category/style',
      ]),
    );
    expect(baseline.values, everyElement(matches(RegExp(r'^[a-f0-9]{64}$'))));
    expect(emptyPlan.syncedRevisionDigests(_state('original', 30)), baseline);
    const reordered = AppPersistedState(
      drive: _drive,
      categories: [
        SnippetCategory(
          name: 'style',
          target: SnippetTarget.positive,
          subgroups: ['other', 'original'],
        ),
      ],
    );
    final digests = emptyPlan.syncedRevisionDigests(reordered);
    expect(baseline['category/style'], digests['category/style']);
  });

  test('Ask accepts one-sided changes and keeps the first sync cautious', () {
    final first = plan(
      edited,
      const {},
    ).resolve(initial, DriveConflictPolicy.ask);
    expect(first.conflicts, 5);
    final incoming = plan(
      edited,
      baseline,
    ).resolve(initial, DriveConflictPolicy.ask);
    expect(incoming.conflicts, 0);
    _expectContent(incoming.state, 'edited');
    final outgoing = plan(
      initial,
      baseline,
    ).resolve(edited, DriveConflictPolicy.ask);
    expect(outgoing.conflicts, 0);
    _expectContent(outgoing.state, 'edited');
    final sameTime = plan(
      _state('edited', 10),
      baseline,
    ).resolve(initial, DriveConflictPolicy.ask);
    expect(sameTime.conflicts, 0);
    _expectContent(sameTime.state, 'edited');
  });

  test('Fixed preferences override automatic selection', () {
    final local = plan(
      edited,
      baseline,
    ).resolve(initial, DriveConflictPolicy.local);
    _expectContent(local.state, 'original');
    final remote = plan(
      initial,
      baseline,
    ).resolve(edited, DriveConflictPolicy.remote);
    _expectContent(remote.state, 'original');
  });

  test('Delayed peers do not undo edits or block subsequent publications', () {
    final lagging = plan(_state('stale', 5), baseline);
    final retained = lagging.resolve(initial, DriveConflictPolicy.ask);
    expect(retained.conflicts, 0);
    _expectContent(retained.state, 'original');
    final published = plan(initial, baseline);
    final saved = published.syncedRevisionDigests(edited);
    final next = _state('another edit', 30);
    final second = plan(initial, saved).resolve(next, DriveConflictPolicy.ask);
    expect(second.conflicts, 0);
    _expectContent(second.state, 'another edit');
    final reverted = plan(
      _state('original', 40),
      saved,
    ).resolve(edited, DriveConflictPolicy.ask);
    expect(reverted.conflicts, 0);
    _expectContent(reverted.state, 'original');
    final concurrent = plan(
      _state('original', 40),
      saved,
    ).resolve(next, DriveConflictPolicy.ask);
    expect(
      concurrent.details.map((d) => d.key),
      containsAll(['preset/p', 'snippet/s', 'story/t', 'galleryCollection/g']),
    );
  });

  test('Dialog decisions apply only to concurrent edits in a mixed batch', () {
    final remote = _state('theirs', 30);
    final mixed = AppPersistedState(
      drive: _drive,
      presets: remote.presets,
      snippets: initial.snippets,
      stories: remote.stories,
    );
    final mine = AppPersistedState(
      drive: _drive,
      presets: edited.presets,
      snippets: edited.snippets,
      stories: initial.stories,
    );
    final sync = plan(mixed, baseline);
    final preview = sync.resolve(mine, DriveConflictPolicy.ask);
    expect(preview.conflicts, 1);
    for (final choice in [
      DriveConflictPolicy.local,
      DriveConflictPolicy.remote,
      DriveConflictPolicy.merge,
    ]) {
      final result = sync.resolve(mine, choice, conflictsOnly: true);
      expect(result.conflicts, 1);
      expect(result.fingerprint, preview.fingerprint);
      expect(
        result.state.presets.single.name,
        choice == DriveConflictPolicy.local ? 'edited' : 'theirs',
      );
      expect(result.state.snippets.single.content, 'edited');
      expect(result.state.stories.single.title, 'theirs');
    }
    expect(mine.presets.single.updatedAt, 20);
    expect(mine.stories.single.title, 'original');
  });

  test('Decisions can select different sides for each conflict', () {
    final sync = plan(edited, const {});
    final preview = sync.resolve(initial, DriveConflictPolicy.ask);
    final snippet = preview.details.singleWhere((d) => d.key == 'snippet/s');
    expect(snippet.kind, 'snippet');
    expect(snippet.name, 'snippet');
    expect(snippet.local!['content'], 'original');
    expect(snippet.remote!['content'], 'edited');
    for (final item in preview.details) {
      for (final fields in [item.local!, item.remote!]) {
        expect(fields.keys, isNot(contains('updatedAt')));
        expect(fields.keys, isNot(contains('updatedAtMs')));
      }
    }
    final result = sync.resolve(
      initial,
      DriveConflictPolicy.merge,
      conflictsOnly: true,
      choices: const {
        'preset/p': DriveConflictPolicy.local,
        'snippet/s': DriveConflictPolicy.remote,
        'category/style': DriveConflictPolicy.local,
        'story/t': DriveConflictPolicy.remote,
        'galleryCollection/g': DriveConflictPolicy.local,
      },
    );
    expect(result.state.presets.single.name, 'original');
    expect(result.state.snippets.single.content, 'edited');
    expect(result.state.categories.single.subgroups, contains('original'));
    expect(result.state.stories.single.title, 'edited');
    expect(result.state.galleryCollections.single.name, 'original');
  });

  test('Unopposed deletions propagate silently, missing records do not', () {
    const local = AppPersistedState(
      drive: _drive,
      deletedPresetIds: {'p': 20},
      stories: [StoryDocument(id: 't', title: 'original', updatedAtMs: 10)],
      galleryCollections: [GalleryCollection(id: 'g', name: 'original')],
    );
    final peer = AppPersistedState(
      presets: initial.presets,
      deletedStoryIds: const {'t': 30},
    );
    final result = plan(peer, baseline).resolve(local, DriveConflictPolicy.ask);
    expect(result.details, isEmpty);
    expect(result.state.presets, isEmpty);
    expect(result.state.stories, isEmpty);
    expect(result.state.deletedPresetIds['p'], 20);
    expect(result.state.deletedStoryIds['t'], 30);
    expect(result.state.galleryCollections.single.id, 'g');
  });

  test(
    'Keeping edited records supersedes deletions and stale peers stay resolved',
    () {
      final mine = AppPersistedState(
        drive: _drive,
        presets: edited.presets,
        deletedStoryIds: const {'t': 50},
      );
      final theirs = AppPersistedState(
        deletedPresetIds: const {'p': 50},
        stories: edited.stories,
      );
      final sync = plan(theirs, baseline);
      final preview = sync.resolve(mine, DriveConflictPolicy.ask);
      expect(preview.conflicts, 2);
      final preset = preview.details.singleWhere((d) => d.key == 'preset/p');
      final story = preview.details.singleWhere((d) => d.key == 'story/t');
      expect(preset.remote, isNull);
      expect(preset.local!['name'], 'edited');
      expect(story.local, isNull);
      expect(story.remote!['title'], 'edited');
      expect(story.name, 'edited');
      final result = sync.resolve(
        mine,
        DriveConflictPolicy.merge,
        conflictsOnly: true,
        choices: const {
          'preset/p': DriveConflictPolicy.local,
          'story/t': DriveConflictPolicy.remote,
        },
      );
      final state = result.state;
      expect(state.presets.single.updatedAt, greaterThan(50));
      expect(state.stories.single.updatedAtMs, greaterThan(50));
      expect(state.deletedPresetIds, isEmpty);
      expect(state.deletedStoryIds, isEmpty);
      final next = AppPersistedState(
        drive: _drive,
        presets: [state.presets.single.copyWith(name: 'next')],
        stories: state.stories,
      );
      final repeated = plan(
        theirs,
        sync.syncedRevisionDigests(state),
      ).resolve(next, DriveConflictPolicy.ask);
      expect(repeated.conflicts, 0);
      expect(repeated.state.presets.single.name, 'next');
      expect(repeated.state.stories.single.title, 'edited');
      final legacy = plan(
        theirs,
        const {},
      ).resolve(mine, DriveConflictPolicy.ask);
      expect(legacy.conflicts, 0);
      expect(legacy.state.presets, isEmpty);
      expect(legacy.state.stories, isEmpty);
    },
  );

  test(
    'Choosing deletion against a newer edit publishes a newer tombstone',
    () {
      final mine = AppPersistedState(
        drive: _drive,
        presets: edited.presets,
        deletedStoryIds: const {'t': 15},
      );
      final theirs = AppPersistedState(
        deletedPresetIds: const {'p': 15},
        stories: edited.stories,
      );
      final sync = plan(theirs, baseline);
      final result = sync.resolve(
        mine,
        DriveConflictPolicy.merge,
        conflictsOnly: true,
        choices: const {
          'preset/p': DriveConflictPolicy.remote,
          'story/t': DriveConflictPolicy.local,
        },
      );
      expect(result.conflicts, 2);
      expect(result.state.presets, isEmpty);
      expect(result.state.stories, isEmpty);
      expect(result.state.deletedPresetIds['p'], greaterThan(20));
      expect(result.state.deletedStoryIds['t'], greaterThan(20));
      final peer = plan(
        result.state,
        const {},
      ).resolve(edited, DriveConflictPolicy.merge);
      expect(peer.state.presets, isEmpty);
      expect(peer.state.stories, isEmpty);
    },
  );

  test('Preset archive templates distinguish otherwise identical presets', () {
    const local = AppPersistedState(
      drive: _drive,
      presets: [
        Preset(id: 'a', name: 'same', customDirTemplate: 'folder-a'),
        Preset(id: 'b', name: 'same', customDirTemplate: 'folder-b'),
        Preset(id: 'c', name: 'same', customFileTemplate: 'file'),
      ],
    );
    final result = emptyPlan.resolve(local, DriveConflictPolicy.merge);
    expect(result.state.presets, hasLength(3));
    expect(result.state.deletedPresetIds, isEmpty);
  });

  test('ID-less presets retain distinct options across repeated imports', () {
    const variants = [
      Preset(id: '', name: 'same'),
      Preset(id: '', name: 'same', customDirTemplate: 'folder'),
      Preset(id: '', name: 'same', customFileTemplate: 'file'),
      Preset(id: '', name: 'same', qualityToggle: false),
      Preset(id: '', name: 'same', ucPreset: 0),
      Preset(id: '', name: 'same', useCoords: true),
      Preset(
        id: '',
        name: 'same',
        roles: [CharacterPrompt(prompt: 'one')],
      ),
      Preset(
        id: '',
        name: 'same',
        roles: [CharacterPrompt(prompt: 'two')],
      ),
    ];
    final sync = plan(const AppPersistedState(presets: variants), const {});
    final first = sync.resolve(
      const AppPersistedState(drive: _drive),
      DriveConflictPolicy.ask,
    );
    expect(first.state.presets, hasLength(variants.length));
    final repeated = sync.resolve(first.state, DriveConflictPolicy.ask);
    expect(repeated.conflicts, 0);
    expect(repeated.state.presets, hasLength(variants.length));
    expect(repeated.state.deletedPresetIds, isEmpty);
  });
}
