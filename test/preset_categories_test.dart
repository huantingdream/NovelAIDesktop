import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

class _Storage extends StorageService {
  final writes = <AppPersistedState>[];

  @override
  Future<void> save(AppPersistedState state) async => writes.add(state);
}

const _full = Preset(
  id: 'full',
  name: 'Forest',
  group: 'Nature',
  pinned: true,
  style: 'Oil painting',
  prompt: 'Sunrise',
  quality: 'Fine detail',
  negative: 'Blur',
  model: 'nai-diffusion-4-5-full',
  width: 832,
  height: 1216,
  steps: 28,
  guidance: 5.5,
  sampler: 'k_euler',
  seed: 123,
  qualityToggle: false,
  ucPreset: 2,
  useCoords: true,
  roles: [
    CharacterPrompt(
      name: 'Iris',
      prompt: 'Pilot',
      negative: 'Hat',
      x: 10,
      y: 70,
    ),
  ],
  customDirTemplate: '{preset}/photos',
  customFileTemplate: '{time}_{seed}',
  createdAt: 1234,
  updatedAt: 4102444800000,
);

void main() {
  late _Storage storage;
  late AppController c;
  late int notifications;

  setUp(() {
    storage = _Storage();
    c = AppController(storage: storage);
    notifications = 0;
    c.addListener(() => notifications++);
    addTearDown(c.dispose);
  });

  test('legacy and Chrome groups need no new category records', () {
    c.importBackupJson(
      jsonEncode({
        'schema': 1,
        'items': [
          {'id': 'a', 'name': 'Alpha', 'group': '  Sky  ', 'updatedAt': 20},
          {
            'id': 'b',
            'name': 'Beta',
            'group': 'Sky',
            'updatedAt': 10,
            'pinned': true,
          },
          {'id': 'c', 'name': 'Gamma', 'group': '  ', 'updatedAt': 25},
          {'id': 'd', 'name': 'Delta'},
          {'name': 'Archive', 'group': 'Art', 'updatedAt': 5},
        ],
      }),
    );
    expect(c.presetCategories, ['Art', 'Sky']);
    expect(c.filterPresets().map((p) => p.name), [
      'Beta',
      'Gamma',
      'Alpha',
      'Archive',
      'Delta',
    ]);
    expect(c.filterPresets(category: '  Sky ').map((p) => p.id), ['b', 'a']);
    expect(c.filterPresets(category: '').map((p) => p.id), ['c', 'd']);
    expect(c.filterPresets(category: '  ').map((p) => p.id), ['c', 'd']);
    expect(c.filterPresets(category: 'missing'), isEmpty);
    expect(c.filterPresets(pinnedOnly: true).single.id, 'b');
    expect(c.filterPresets(category: 'Art').single.id, isNotEmpty);
    expect(c.categories.map((cat) => cat.name), isNot(contains('Sky')));
  });

  test(
    'search covers both previous UIs and combines with category and pin',
    () {
      c.upsertPreset(_full);
      c.upsertPreset(
        const Preset(id: 'other', name: 'Other', group: 'Elsewhere'),
      );
      for (final q in [
        ' FoReST ',
        'nature',
        'painting',
        'sunrise',
        'detail',
        'blur',
        'iris',
        'pilot',
        'hat',
        '4-5-full',
      ]) {
        expect(c.filterPresets(query: q).single.id, 'full', reason: q);
      }
      expect(
        c
            .filterPresets(
              category: 'Nature',
              query: ' forest ',
              pinnedOnly: true,
            )
            .single
            .id,
        'full',
      );
      expect(c.filterPresets(category: 'Elsewhere', query: 'forest'), isEmpty);
      expect(c.filterPresets(pinnedOnly: true, query: 'other'), isEmpty);
      expect(c.filterPresets().first.id, 'full');
    },
  );

  group('preset subcategories', () {
    const parent = 'Nature / Asia';
    const child = 'Blue / Gold';

    (String?, String?) filter() =>
        (c.studioPresetCategory, c.studioPresetSubgroup);
    Preset item(String id) => c.presets.singleWhere((p) => p.id == id);
    Iterable<String> ids(String? group, [String? sub]) =>
        c.filterPresets(category: group, subgroup: sub).map((p) => p.id);

    setUp(() {
      c.upsertPreset(
        _full.copyWith(group: '  Nature / Asia  ', subgroup: '  Blue / Gold  '),
      );
      for (final preset in const [
        Preset(
          id: 'peer',
          name: 'Hills',
          group: parent,
          subgroup: child,
          updatedAt: 4200000000000,
        ),
        Preset(id: 'rain', name: 'Clouds', group: parent, subgroup: 'Rain'),
        Preset(id: 'direct', name: 'Lake', group: parent),
        Preset(id: 'other', name: 'Poster', group: 'Art', subgroup: child),
        // Same displayed path as the first pair, with the slash at a different level.
        Preset(
          id: 'literal',
          name: 'Plateau',
          group: 'Nature',
          subgroup: 'Asia / Blue / Gold',
        ),
        Preset(id: 'loose', name: 'Study', group: ' ', subgroup: 'ignored'),
      ]) {
        c.upsertPreset(preset);
      }
      storage.writes.clear();
      notifications = 0;
    });

    test('filtering keeps literal slashes, direct presets and uncategorized presets distinct', () {
      expect(c.presetCategories, ['Art', 'Nature', parent]);
      expect(c.presetSubgroups(' Nature / Asia '), [child, 'Rain']);
      expect(c.presetSubgroups('Nature'), ['Asia / Blue / Gold']);
      expect(c.presetSubgroups('  '), isEmpty);
      expect(c.presetSubgroups('Missing'), isEmpty);
      expect(ids(null), hasLength(7));
      expect(ids(''), ['loose']);
      expect(item('loose').subgroup, isNull);
      expect(ids(parent), unorderedEquals(['full', 'peer', 'rain', 'direct']));
      expect(ids(parent, '  '), ['direct']);
      expect(ids(' Nature / Asia ', ' Blue / Gold '), ['full', 'peer']);
      expect(ids('Art', child), ['other']);
      expect(ids('Nature', child), isEmpty);
      expect(ids('Nature', 'Asia / Blue / Gold'), ['literal']);
      expect(storage.writes, isEmpty);
      expect(notifications, 0);
    });

    test('search includes the displayed path and composes with pin and subgroup filters', () {
      // The pinned preset must sort before its newer unpinned sibling.
      expect(item('peer').updatedAt, greaterThan(item('full').updatedAt!));
      expect(
        c.filterPresets(query: ' nATure / aSia / blUE ').map((p) => p.id),
        unorderedEquals(['full', 'peer', 'literal']),
      );
      expect(
        c.filterPresets(category: parent, query: '  gOLD ').map((p) => p.id),
        ['full', 'peer'],
      );
      expect(
        c
            .filterPresets(
              category: parent,
              subgroup: child,
              query: ' pILot ',
              pinnedOnly: true,
            )
            .single
            .id,
        'full',
      );
      expect(
        c.filterPresets(category: parent, subgroup: 'Rain', query: 'Pilot'),
        isEmpty,
      );
      c.togglePresetPin('peer');
      c.togglePresetPin('full');
      expect(
        c
            .filterPresets(
              category: parent,
              subgroup: child,
              query: 'Blue / Gold',
              pinnedOnly: true,
            )
            .single
            .id,
        'peer',
      );
      expect(ids(parent, child), ['peer', 'full']);
    });

    test('the Studio filter normalizes both levels and never persists view changes', () {
      c.setStudioPresetCategory(' Nature / Asia ', ' Blue / Gold ');
      expect(filter(), (parent, child));
      c.setStudioPresetCategory(parent, child);
      expect(notifications, 1);
      c.setStudioPresetCategory(parent, 'missing');
      expect(filter(), (parent, null));
      c.setStudioPresetCategory(parent, ' ');
      expect(filter(), (parent, ''));
      c.setStudioPresetCategory('  ', child);
      expect(filter(), ('', null));
      c.setStudioPresetCategory(null, child);
      expect(filter(), (null, null));
      c.setStudioPresetCategory('missing', child);
      expect(filter(), (null, null));
      expect(notifications, 5);
      expect(storage.writes, isEmpty);
    });

    test('renames follow the selected path, removal keeps the presets and never crosses parents', () {
      c.setStudioPresetCategory(parent, child);
      final before = item('full');
      final other = item('other');
      final literal = item('literal');
      notifications = 0;
      expect(c.renamePresetCategory(' Nature / Asia ', ' Sky / Land '), isTrue);
      expect(filter(), ('Sky / Land', child));
      expect(c.presetSubgroups('Sky / Land'), [child, 'Rain']);
      expect(ids('Sky / Land', ''), ['direct']);
      expect(
        c.renamePresetSubgroup(
          ' Sky / Land ',
          ' Blue / Gold ',
          ' Dawn / Blue ',
        ),
        isTrue,
      );
      expect(filter(), ('Sky / Land', 'Dawn / Blue'));
      expect(ids('Sky / Land', 'Dawn / Blue'), ['full', 'peer']);
      expect(c.deletePresetSubgroup(' Sky / Land ', ' Dawn / Blue '), isTrue);
      expect(filter(), ('Sky / Land', ''));
      expect(
        ids('Sky / Land', ''),
        unorderedEquals(['full', 'peer', 'direct']),
      );
      expect(c.presetSubgroups('Sky / Land'), ['Rain']);
      expect(c.deletePresetCategory('Sky / Land'), isTrue);
      expect(filter(), (null, null));
      expect(
        ids(''),
        unorderedEquals(['full', 'peer', 'rain', 'direct', 'loose']),
      );
      expect(item('other'), same(other));
      expect(item('literal'), same(literal));
      expect(notifications, 4);
      expect(storage.writes, hasLength(4));
      var revision = before.updatedAt!;
      for (final state in storage.writes) {
        expect(state.deletedPresetIds, isEmpty);
        final full = state.presets.singleWhere((p) => p.id == 'full');
        expect(full.updatedAt, greaterThan(revision));
        revision = full.updatedAt!;
      }
      expect(
        item('full').toJson(),
        before.copyWith(clearGroup: true, updatedAt: revision).toJson(),
      );
    });

    test('subgroup validation rejects local collisions and allows another parent to reuse the name', () {
      c.setStudioPresetCategory(parent, child);
      notifications = 0;
      expect(c.renamePresetSubgroup(parent, child, ' Rain '), isFalse);
      expect(c.renamePresetSubgroup(parent, child, ' Blue / Gold '), isFalse);
      expect(c.renamePresetSubgroup(parent, child, ' '), isFalse);
      expect(c.renamePresetSubgroup(parent, '', 'New'), isFalse);
      expect(c.deletePresetSubgroup(parent, ' '), isFalse);
      expect(c.deletePresetSubgroup(' ', child), isFalse);
      expect(c.deletePresetSubgroup(parent, 'Missing'), isFalse);
      expect(
        c.movePresetsToCategory(['full'], parent, subgroup: ' Blue / Gold '),
        0,
      );
      expect(notifications, 0);
      expect(storage.writes, isEmpty);
      expect(c.renamePresetSubgroup('Art', child, 'Rain'), isTrue);
      expect(filter(), (parent, child));
      expect(c.presetSubgroups('Art'), ['Rain']);
      expect(c.presetSubgroups(parent), [child, 'Rain']);
      expect(c.deletePresetSubgroup('Art', 'Rain'), isTrue);
      expect(filter(), (parent, child));
      expect(ids('Art', ''), ['other']);
    });

    test('moving or editing the final member clears only the filter level that became empty', () {
      c.setStudioPresetCategory(parent, child);
      expect(c.movePresetsToCategory(['full', 'full', 'direct'], parent), 1);
      expect(filter(), (parent, child));
      expect(c.movePresetsToCategory(['peer'], parent, subgroup: '  '), 1);
      expect(filter(), (parent, null));
      c.setStudioPresetCategory(parent, '');
      expect(
        c.movePresetsToCategory(
          ['direct', 'full', 'peer'],
          ' ',
          subgroup: child,
        ),
        3,
      );
      expect(filter(), (parent, null));
      expect(ids(''), unorderedEquals(['loose', 'direct', 'full', 'peer']));
      expect(item('full').subgroup, isNull);
      c.setStudioPresetCategory(parent, 'Rain');
      c.upsertPreset(item('rain').copyWith(group: 'Art', subgroup: child));
      expect(filter(), (null, null));
      c.setStudioPresetCategory('Art', child);
      c.deletePreset('rain');
      expect(filter(), ('Art', child));
      c.deletePreset('other');
      expect(filter(), (null, null));
    });
  });

  test(
    'a batch moves each selected preset once and preserves every other field',
    () {
      final original = c.upsertPreset(_full);
      final second = c.upsertPreset(const Preset(id: 'second', name: 'Beta'));
      final existing = c.upsertPreset(
        const Preset(id: 'third', name: 'Gamma', group: 'Art'),
      );
      final before = storage.writes.last;
      storage.writes.clear();
      notifications = 0;
      expect(
        c.movePresetsToCategory([
          'full',
          'second',
          'second',
          'missing',
          'third',
        ], ' Art '),
        2,
      );
      expect(notifications, 1);
      final after = storage.writes.single;
      expect(after.deletedPresetIds, isEmpty);
      expect(c.presetCategories, ['Art']);
      final moved = c.presets.singleWhere((p) => p.id == original.id);
      expect(moved.updatedAt, greaterThan(original.updatedAt!));
      expect(
        moved.toJson(),
        original.copyWith(group: 'Art', updatedAt: moved.updatedAt).toJson(),
      );
      expect(
        c.presets.singleWhere((p) => p.id == second.id).updatedAt,
        greaterThan(second.updatedAt!),
      );
      expect(c.presets.singleWhere((p) => p.id == existing.id), same(existing));
      expect(
        before.presets.singleWhere((p) => p.id == original.id).group,
        'Nature',
      );
      expect(c.movePresetsToCategory(['second'], '   '), 1);
      expect(c.filterPresets(category: '').single.group, isNull);
      expect(c.movePresetsToCategory(['full'], null), 1);
      expect(c.filterPresets(category: '').length, 2);
    },
  );

  test('rename and delete only affect the matching preset group', () {
    c.addCategory(
      const SnippetCategory(name: 'Nature', target: SnippetTarget.positive),
    );
    c.upsertPreset(_full);
    c.upsertPreset(const Preset(id: 'two', name: 'Other', group: 'Nature'));
    c.upsertPreset(const Preset(id: 'three', name: 'Third', group: 'Art'));
    final snippetCategories = c.categories;
    storage.writes.clear();
    notifications = 0;
    expect(c.renamePresetCategory(' Nature ', ' Posters '), isTrue);
    expect(c.presetCategories, ['Art', 'Posters']);
    expect(c.filterPresets(category: 'Posters'), hasLength(2));
    final renamed = storage.writes.single;
    expect(notifications, 1);
    expect(c.deletePresetCategory(' Posters '), isTrue);
    expect(storage.writes, hasLength(2));
    expect(notifications, 2);
    expect(c.categories, snippetCategories);
    expect(c.presetCategories, ['Art']);
    expect(c.presets, hasLength(3));
    expect(c.filterPresets(category: ''), hasLength(2));
    expect(storage.writes.last.deletedPresetIds, isEmpty);
    expect(storage.writes.last.deletedCategoryNames, isEmpty);
    for (final item in c.filterPresets(category: '')) {
      final prior = renamed.presets.singleWhere((p) => p.id == item.id);
      expect(item.updatedAt, greaterThan(prior.updatedAt!));
      expect(
        item.toJson(),
        prior.copyWith(clearGroup: true, updatedAt: item.updatedAt).toJson(),
      );
    }
  });

  test(
    'invalid, colliding and unchanged operations never notify or persist',
    () {
      final current = c.upsertPreset(_full);
      c.upsertPreset(const Preset(id: 'other', name: 'Other', group: 'Art'));
      storage.writes.clear();
      notifications = 0;
      expect(c.renamePresetCategory('Nature', ' Art  '), isFalse);
      expect(c.renamePresetCategory('Nature', 'Nature  '), isFalse);
      expect(c.renamePresetCategory('Nature', '  '), isFalse);
      expect(c.renamePresetCategory('  ', 'New'), isFalse);
      expect(c.renamePresetCategory('Missing', 'New'), isFalse);
      expect(c.deletePresetCategory(''), isFalse);
      expect(c.deletePresetCategory('Missing'), isFalse);
      expect(c.movePresetsToCategory([], 'New'), 0);
      expect(c.movePresetsToCategory(['full', 'missing'], ' Nature '), 0);
      expect(
        c.upsertPreset(current.copyWith(group: ' Nature ')),
        same(current),
      );
      c.togglePresetPin('missing');
      expect(c.presetCategories, ['Art', 'Nature']);
      expect(storage.writes, isEmpty);
      expect(notifications, 0);
    },
  );

  test(
    'save, duplicate and restore return or retain the actual saved group',
    () {
      final saved = c.upsertPreset(_full.copyWith(id: '', group: ' Art '));
      expect(saved.id, isNotEmpty);
      expect(saved.group, 'Art');
      expect(c.presets.single, same(saved));
      final duplicate = c.duplicatePreset(saved.id)!;
      expect(duplicate.group, 'Art');
      expect(duplicate.id, isNot(saved.id));
      c.togglePresetPin(saved.id);
      final removed = c.deletePreset(saved.id)!;
      final deletedAt = storage.writes.last.deletedPresetIds[saved.id]!;
      expect(deletedAt, greaterThan(removed.updatedAt!));
      c.restorePreset(removed);
      final restored = c.presets.singleWhere((p) => p.id == saved.id);
      expect(restored.group, 'Art');
      expect(restored.updatedAt, greaterThan(deletedAt));
      expect(storage.writes.last.deletedPresetIds, isEmpty);
      final fromStudio = c.createPresetFromStudio(
        name: ' Studio ',
        group: ' Work ',
      );
      expect(fromStudio.group, 'Work');
      expect(c.presets.first, same(fromStudio));
      expect(c.activePresetName, 'Studio');
      expect(
        c.upsertPreset(const Preset(id: '', name: 'Empty', group: '  ')).group,
        isNull,
      );
    },
  );

  test(
    'local storage and Drive keep same-name presets with different content',
    () async {
      c.upsertPreset(_full);
      c.upsertPreset(
        _full.copyWith(id: 'second', prompt: 'Moonlight', group: 'Night'),
      );
      const drive = GoogleDriveConfig(syncConfig: true);
      final initial = AppPersistedState(drive: drive, presets: c.presets);
      final baseline = DriveSyncPlan(
        storage,
        const [],
      ).syncedRevisionDigests(initial);
      expect(c.movePresetsToCategory(['second'], 'Nature'), 1);
      final dir = await Directory.systemTemp.createTemp('preset-groups-');
      addTearDown(() => dir.delete(recursive: true));
      final disk = StorageService(
        customFilePath: p.join(dir.path, 'state.json'),
      );
      await disk.save(storage.writes.last);
      final loaded = await disk.load();
      expect(loaded.presets.map((p) => p.group), ['Nature', 'Nature']);
      final merged = DriveSyncPlan(storage, [
        c.exportBackupJson(),
      ], baseline: baseline).resolve(initial, DriveConflictPolicy.ask);
      expect(merged.conflicts, 0);
      expect(merged.state.presets.map((p) => p.group), ['Nature', 'Nature']);
      expect(
        merged.state.presets.map((p) => p.prompt),
        unorderedEquals(['Sunrise', 'Moonlight']),
      );
      expect(c.deletePresetCategory('Nature'), isTrue);
      final cleared = DriveSyncPlan(
        storage,
        [c.exportBackupJson()],
        baseline: DriveSyncPlan(
          storage,
          const [],
        ).syncedRevisionDigests(merged.state),
      ).resolve(merged.state, DriveConflictPolicy.ask);
      expect(cleared.conflicts, 0);
      expect(cleared.state.presets, hasLength(2));
      expect(cleared.state.presets.every((p) => p.group == null), isTrue);
      expect(cleared.state.deletedPresetIds, isEmpty);
      final receiver = AppController(storage: _Storage());
      addTearDown(receiver.dispose);
      receiver.importBackupJson(storage.buildPortableBackupJson(cleared.state));
      expect(receiver.presetCategories, isEmpty);
      expect(receiver.filterPresets(category: ''), hasLength(2));
    },
  );
}
