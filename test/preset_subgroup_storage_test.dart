import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_restore.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/snippet_dedup.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _preset = Preset(
  id: 'blue',
  name: '黎明',
  group: '风景/海岸',
  subgroup: '晨间/蓝调',
  prompt: 'ocean, sky',
  originalPrompt: 'sky,\nocean',
  model: 'nai-diffusion-5-full',
  v5Effort: V5Effort.high,
  v5Quality: V5Quality.light,
  qualityToggle: true,
  transparentBackground: false,
  useCoords: true,
  roles: [CharacterPrompt(name: 'A', prompt: 'sailor', x: 20)],
  createdAt: 10,
  updatedAt: 20,
);
const _drive = GoogleDriveConfig(syncConfig: true);
const _base = AppPersistedState(drive: _drive, presets: [_preset]);

class _Memory extends StorageService {
  late AppPersistedState state;

  @override
  Future<void> save(AppPersistedState state) async {
    this.state = state;
  }
}

void main() {
  final storage = StorageService();
  String snapshot(List<Preset> presets) =>
      storage.buildPortableBackupJson(AppPersistedState(presets: presets));

  test('copy, rename, move and clear respect subgroup ownership', () {
    expect(_preset.copyWith(pinned: true).subgroup, _preset.subgroup);
    expect(_preset.copyWith(group: ' 风景/海岸 ').subgroup, _preset.subgroup);
    expect(_preset.copyWith(group: '星空').subgroup, isNull);
    final moved = _preset.copyWith(group: ' 星空 ', subgroup: ' 晨间/蓝调 ');
    expect(moved.group, '星空');
    expect(moved.subgroup, _preset.subgroup);
    expect(moved.combinedPositive, _preset.originalPrompt);
    expect(moved.copyWith(subgroup: '夜色').subgroup, '夜色');
    final cleared = moved.copyWith(clearSubgroup: true);
    expect(cleared.group, '星空');
    expect(cleared.subgroup, isNull);
    expect(cleared.toJson(), isNot(contains('subgroup')));
    expect(moved.copyWith(subgroup: '  ').subgroup, isNull);
    for (final item in [
      moved.copyWith(clearGroup: true, subgroup: '夜色'),
      moved.copyWith(group: ' ', subgroup: '夜色'),
      const Preset(id: 'orphan', name: '孤立', subgroup: '夜色'),
      Preset.fromJson({'name': '孤立', 'group': '', 'subgroup': '夜色'}),
    ]) {
      expect(item.group, isNull);
      expect(item.subgroup, isNull);
      expect(item.toJson(), isNot(contains('group')));
      expect(item.toJson(), isNot(contains('subgroup')));
      expect(item.copyWith(group: '以后').subgroup, isNull);
    }
  });

  test('native JSON and portable backup keep group labels outside generation values', () async {
    final root = await Directory.systemTemp.createTemp('nai-preset-subgroup-');
    addTearDown(() => root.delete(recursive: true));
    final disk = StorageService(
      customFilePath: p.join(root.path, 'state.json'),
    );
    await disk.save(_base);
    final loaded = await disk.load();
    expect(loaded.presets.single.toJson(), _preset.toJson());
    final backup = disk.buildPortableBackupJson(loaded);
    final row = (jsonDecode(backup)['presets'] as List).single as Map;
    expect(row['group'], '风景/海岸');
    expect(row['subgroup'], '晨间/蓝调');
    expect(row['values'] as Map, isNot(contains('subgroup')));
    final parsed = storage.parseBackupJson(backup).presets.single;
    expect(parsed.toJson(), _preset.toJson());
    expect(parsed.combinedPositive, _preset.originalPrompt);
    expect(parsed.v5Effort, V5Effort.high);
    expect(parsed.v5Quality, V5Quality.light);
    expect(parsed.roles.single.x, 20);
    expect(parsed.updatedAt, 20);
  });

  test(
    'extension imports keep legacy slash names and stable IDs for missing ids',
    () {
      const flat = {'name': 'Dawn', 'group': 'Land/Sea', 'prompt': 'sky'};
      final raw = jsonEncode({
        'schema': 1,
        'items': [
          flat,
          {...flat, 'subgroup': ' Blue '},
          {
            'name': 'Dawn',
            'group': 'Land/Sea',
            'subgroup': 'Gold',
            'values': {'prompt': 'sky'},
          },
          {...flat, 'group': 'Land', 'subgroup': 'Sea'},
          {'id': 'removed', 'deleted': true, 'updatedAt': 80},
        ],
      });
      final imported = storage.parseBackupJson(raw);
      final rows = imported.presets;
      expect(rows.first.group, 'Land/Sea');
      expect(rows.first.subgroup, isNull);
      expect(rows.first.toJson(), isNot(contains('subgroup')));
      // Before subgroup support, this exact preset resolved to this ID.
      expect(rows.first.id, 'p-09844677663744fb');
      expect(rows.map((e) => e.subgroup), [null, 'Blue', 'Gold', 'Sea']);
      expect(rows.map((e) => e.id).toSet(), hasLength(4));
      expect(imported.deletedPresetIds, {'removed': 80});
      final repeated = storage.parseBackupJson(raw);
      expect(repeated.presets.map((p) => p.id), rows.map((p) => p.id));
      final merged = DriveSyncPlan(storage, [raw, snapshot(rows)]).resolve(
        const AppPersistedState(drive: _drive),
        DriveConflictPolicy.merge,
      );
      expect(merged.state.presets, hasLength(4));
      expect(merged.state.deletedPresetIds, {'removed': 80});
    },
  );

  test(
    'only true duplicates collapse, preserving pins and latest timestamps',
    () {
      final variants = [
        _preset,
        _preset.copyWith(id: 'other-sub', subgroup: '金色'),
        _preset.copyWith(
          id: 'other-group',
          group: '别处',
          subgroup: _preset.subgroup,
        ),
        _preset.copyWith(id: 'parent-only', clearSubgroup: true),
        _preset.copyWith(id: 'quality', v5Quality: V5Quality.standard),
        _preset.copyWith(id: 'effort', v5Effort: V5Effort.medium),
        Preset.fromJson({
          ..._preset.toJson(),
          'id': 'exact-text',
          'values': {
            ..._preset.toJson()['values'] as Map<String, dynamic>,
            'originalPrompt': 'ocean, sky',
          },
        }),
      ];
      expect(
        variants.map(SyncDedupHelper.stableFallbackPresetId).toSet(),
        hasLength(variants.length),
      );
      final duplicate = _preset.copyWith(
        id: 'duplicate',
        createdAt: 40,
        updatedAt: 90,
        pinned: true,
      );
      final result = SyncDedupHelper.deduplicatePresets([
        ...variants,
        duplicate,
      ], nowMs: 100);
      expect(result.removedCount, 1);
      expect(result.deletedIds, {'duplicate': 100});
      expect(result.presets.map((e) => e.id), variants.map((e) => e.id));
      final winner = result.presets.first;
      expect(winner.updatedAt, 90);
      expect(winner.pinned, isTrue);
      expect(winner.subgroup, _preset.subgroup);
      expect(winner.combinedPositive, _preset.originalPrompt);
    },
  );

  test(
    'Drive merges and clears a subgroup by revision with no stale revival',
    () {
      final sibling = _preset.copyWith(id: 'sibling', subgroup: '夜景');
      final changed = _preset.copyWith(subgroup: '日出', updatedAt: 30);
      final cleared = changed.copyWith(clearSubgroup: true, updatedAt: 40);
      final baseline = DriveSyncPlan(storage, []).syncedRevisionDigests(_base);
      final move = DriveSyncPlan(storage, [
        snapshot([changed, sibling]),
        snapshot([_preset]),
      ], baseline: baseline);
      final merged = move.resolve(_base, DriveConflictPolicy.ask);
      expect(merged.conflicts, 0);
      expect(
        merged.state.presets.map((p) => p.subgroup),
        unorderedEquals(['日出', '夜景']),
      );
      expect(merged.state.deletedPresetIds, isEmpty);
      final next = DriveSyncPlan(storage, [
        snapshot([cleared]),
        snapshot([changed, sibling]),
      ], baseline: move.syncedRevisionDigests(merged.state));
      final result = next.resolve(merged.state, DriveConflictPolicy.ask);
      expect(result.conflicts, 0);
      expect(result.state.presets, hasLength(2));
      expect(
        result.state.presets.singleWhere((p) => p.id == _preset.id).toJson(),
        cleared.toJson(),
      );
      expect(result.state.deletedPresetIds, isEmpty);
      final replay = DriveSyncPlan(storage, [
        snapshot([changed]),
      ], baseline: next.syncedRevisionDigests(result.state));
      final finalState = replay
          .resolve(result.state, DriveConflictPolicy.merge)
          .state;
      expect(
        finalState.presets.singleWhere((p) => p.id == _preset.id).subgroup,
        isNull,
      );
    },
  );

  test('manual restore survives a peer that still has the old deletion', () {
    final memory = _Memory();
    final c = AppController(storage: memory)..updateDriveConfig(_drive);
    addTearDown(c.dispose);
    // A different clock can put the old record ahead of the local device.
    final prior = _preset.copyWith(updatedAt: 4102444800000);
    final unrelated = _preset.copyWith(id: 'other', subgroup: '夜景');
    final fresh = _preset.copyWith(id: 'new', subgroup: '晴空');
    c.importBackupJson(snapshot([prior, unrelated]));
    c.deletePreset(prior.id);
    c.deletePreset(unrelated.id);
    final deleted = memory.state;
    final removedAt = deleted.deletedPresetIds[prior.id]!;
    final peer = memory.buildPortableBackupJson(deleted);
    final baseline = DriveSyncPlan(memory, [
      peer,
    ]).syncedRevisionDigests(deleted);

    final backup = snapshot([prior, fresh]);
    c.importBackupJson(backup);
    final restore = memory.state;
    final received = DriveSyncPlan(memory, [
      peer,
    ], baseline: baseline).resolve(restore, DriveConflictPolicy.merge).state;
    expect(received.presets.map((p) => p.id), unorderedEquals(['blue', 'new']));
    final restored = received.presets.singleWhere((p) => p.id == prior.id);
    expect(restored.updatedAt, greaterThan(removedAt));
    expect(
      restored.toJson(),
      prior.copyWith(updatedAt: restored.updatedAt).toJson(),
    );
    expect(
      received.presets.singleWhere((p) => p.id == fresh.id).toJson(),
      fresh.toJson(),
    );
    expect(restore.deletedPresetIds, {
      'other': deleted.deletedPresetIds['other'],
    });
    c.importBackupJson(backup);
    expect(
      memory.state.presets.singleWhere((p) => p.id == prior.id).updatedAt,
      restored.updatedAt,
    );
  });

  test(
    'manual restore revives only imported IDs and leaves live edits intact',
    () {
      final memory = _Memory();
      final c = AppController(storage: memory)..updateDriveConfig(_drive);
      addTearDown(c.dispose);
      const stamp = 4102444800000;
      const snippet = Snippet(
        id: 'restore',
        name: '雾',
        category: '海边',
        subgroup: '海雾',
        target: SnippetTarget.positive,
        content: 'mist',
        updatedAt: stamp,
      );
      const story = StoryDocument(
        id: 'restore',
        title: '灯塔',
        content: '夜里起了大雾。',
        updatedAtMs: stamp,
      );
      const album = GalleryCollection(
        id: 'restore',
        name: '海边',
        updatedAtMs: stamp,
      );
      final liveSnippet = snippet.copyWith(
        id: 'live',
        name: '船',
        content: 'sailboat',
      );
      final liveStory = story.copyWith(
        id: 'live',
        title: '港湾',
        content: '天亮了。',
      );
      final liveAlbum = album.copyWith(id: 'live', name: '港湾');
      c.importBackupJson(
        memory.buildPortableBackupJson(
          AppPersistedState(
            presets: [_preset],
            snippets: [
              snippet,
              liveSnippet,
              snippet.copyWith(id: 'other', name: '沙滩', content: 'sand'),
            ],
            stories: [
              story,
              liveStory,
              story.copyWith(id: 'other', title: '沙滩'),
            ],
            galleryCollections: [
              album,
              liveAlbum,
              album.copyWith(id: 'other', name: '沙滩'),
            ],
          ),
        ),
      );
      for (final id in ['restore', 'other']) {
        c.deleteSnippet(id);
        c.deleteStory(id);
        c.deleteGalleryCollection(id);
      }
      final deleted = memory.state;
      final peer = memory.buildPortableBackupJson(deleted);
      final baseline = DriveSyncPlan(memory, [
        peer,
      ]).syncedRevisionDigests(deleted);

      c.importBackupJson(
        memory.buildPortableBackupJson(
          AppPersistedState(
            presets: [_preset.copyWith(subgroup: '过期分类')],
            snippets: [
              snippet,
              liveSnippet.copyWith(content: 'outdated'),
            ],
            stories: [
              story,
              liveStory.copyWith(content: '过期正文。'),
            ],
            galleryCollections: [
              album,
              liveAlbum.copyWith(name: '过期相册'),
            ],
          ),
        ),
      );
      final restored = memory.state;
      final synced = DriveSyncPlan(memory, [
        peer,
      ], baseline: baseline).resolve(restored, DriveConflictPolicy.merge).state;
      for (final state in [restored, synced]) {
        expect(state.presets.single.subgroup, _preset.subgroup);
        expect(
          state.snippets.singleWhere((e) => e.id == 'live').content,
          liveSnippet.content,
        );
        expect(
          state.stories.singleWhere((e) => e.id == 'live').content,
          liveStory.content,
        );
        expect(
          state.galleryCollections.singleWhere((e) => e.id == 'live').name,
          liveAlbum.name,
        );
        final word = state.snippets.singleWhere((e) => e.id == 'restore');
        final book = state.stories.singleWhere((e) => e.id == 'restore');
        final folder = state.galleryCollections.singleWhere(
          (e) => e.id == 'restore',
        );
        expect(word.subgroup, snippet.subgroup);
        expect(
          word.updatedAt,
          greaterThan(deleted.deletedSnippetIds['restore']!),
        );
        expect(book.content, story.content);
        expect(
          book.updatedAtMs,
          greaterThan(deleted.deletedStoryIds['restore']!),
        );
        expect(folder.name, album.name);
        expect(
          folder.updatedAtMs,
          greaterThan(deleted.deletedGalleryCollectionIds['restore']!),
        );
        for (final map in [
          state.deletedSnippetIds,
          state.deletedStoryIds,
          state.deletedGalleryCollectionIds,
        ]) {
          expect(map.keys, ['other']);
        }
      }
    },
  );

  test('Drive conflicts expose both subgroups and restore applies a fresh revision', () {
    final local = _preset.copyWith(subgroup: '青色', updatedAt: 30);
    final peer = _preset.copyWith(subgroup: '金色', updatedAt: 40);
    final changed = AppPersistedState(drive: _drive, presets: [local]);
    final plan = DriveSyncPlan(storage, [
      snapshot([peer]),
    ], baseline: DriveSyncPlan(storage, []).syncedRevisionDigests(_base));
    final ask = plan.resolve(changed, DriveConflictPolicy.ask);
    expect(ask.conflicts, 1);
    expect(ask.details.single.local!['subgroup'], '青色');
    expect(ask.details.single.remote!['subgroup'], '金色');
    final kept = plan.resolve(changed, DriveConflictPolicy.local).state;
    expect(kept.presets.single.subgroup, '青色');
    expect(kept.presets.single.updatedAt, greaterThan(40));
    final restored = restoreDriveConfiguration(
      kept,
      snapshot([_preset]),
      storage,
    );
    expect(restored.presets.single.subgroup, _preset.subgroup);
    expect(
      restored.presets.single.updatedAt,
      greaterThan(kept.presets.single.updatedAt!),
    );
    expect(restored.presets.single.combinedPositive, _preset.originalPrompt);
    expect(restored.presets.single.v5Quality, _preset.v5Quality);
  });
}
