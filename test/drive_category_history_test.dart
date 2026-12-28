import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/drive_restore.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/snippet_tree.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

const config = GoogleDriveConfig(syncConfig: true);
const moved = Snippet(
  id: 's',
  name: 's',
  category: '新分类',
  target: SnippetTarget.positive,
  content: 'edited',
  updatedAt: 200,
);
const old = SnippetCategory(name: '旧分类', target: SnippetTarget.positive);
const current = SnippetCategory(name: '新分类', target: SnippetTarget.positive);
const empty = SnippetCategory(name: '留空备用', target: SnippetTarget.positive);
final storage = StorageService();
String snapshot(AppPersistedState s) => storage.buildPortableBackupJson(s);

void main() {
  test(
    'Legacy character categories keep their selection mode across renames',
    () {
      for (final name in ['角色', '角色词', 'Characters']) {
        final legacy = {'name': name, 'target': 'character'};
        final category = SnippetCategory.fromJson(legacy);
        expect(category.singleCharacter, isTrue);
        expect(category.toJson(), legacy);
        final renamed = category.copyWith(name: 'Cast');
        expect(
          SnippetCategory.fromJson(renamed.toJson()).singleCharacter,
          isTrue,
        );
        final disabled = category.copyWith(singleCharacter: false);
        expect(
          SnippetCategory.fromJson(disabled.toJson()).singleCharacter,
          isFalse,
        );
      }
      const poses = SnippetCategory(
        name: '姿势',
        target: SnippetTarget.character,
      );
      expect(poses.singleCharacter, isFalse);
      expect(poses.copyWith(name: '角色词').singleCharacter, isFalse);
      expect(
        const SnippetCategory(
          name: '角色词',
          target: SnippetTarget.positive,
        ).singleCharacter,
        isFalse,
      );
      expect(
        const SnippetCategory(
          name: '人物',
          target: SnippetTarget.character,
        ).singleCharacter,
        isFalse,
      );
    },
  );

  for (final name in ['角色', '角色词']) {
    final category = SnippetCategory(
      name: name,
      target: SnippetTarget.character,
      subgroups: const ['A'],
      singleCharacter: false,
    );
    final hero = moved.copyWith(
      category: name,
      target: SnippetTarget.character,
      subgroup: 'A',
    );
    final library = AppPersistedState(
      drive: config,
      categories: [category],
      snippets: [hero],
    );
    final deleted = AppPersistedState(
      drive: config,
      deletedCategoryNames: {name},
      deletedCategoryTimestamps: {name: 400},
    );

    test(
      'Legacy category deletion leaves $name and its assignments intact',
      () {
        for (final (local, peers) in [
          (library, [snapshot(deleted)]),
          (deleted, [snapshot(library)]),
          (deleted, [snapshot(library), snapshot(deleted)]),
        ]) {
          final result = DriveSyncPlan(
            storage,
            peers,
          ).resolve(local, DriveConflictPolicy.merge).state;
          expect(result.categories.single.toJson(), category.toJson());
          expect(result.snippets.single.category, name);
          expect(result.snippets.single.subgroup, 'A');
          expect(result.deletedCategoryNames, isEmpty);
          expect(result.deletedCategoryTimestamps, isEmpty);
        }
      },
    );

    test('Sync and restore can delete the final snippet but keep $name', () {
      final history = snapshot(
        AppPersistedState(
          deletedSnippetIds: {hero.id: 500},
          deletedCategoryTimestamps: {name: 500},
        ),
      );
      for (final result in [
        DriveSyncPlan(storage, [
          history,
        ]).resolve(library, DriveConflictPolicy.remote).state,
        restoreDriveConfiguration(library, history, storage),
      ]) {
        expect(result.categories.single.toJson(), category.toJson());
        expect(result.deletedCategoryTimestamps, isEmpty);
        expect(result.snippets, isEmpty);
        expect(result.deletedSnippetIds, contains(hero.id));
      }
    });

    test('A snippet edit survives a legacy deletion of $name', () {
      final history = snapshot(
        AppPersistedState(
          snippets: [hero.copyWith(content: 'revised', updatedAt: 300)],
          deletedCategoryTimestamps: {name: 400},
        ),
      );
      for (final result in [
        DriveSyncPlan(storage, [
          history,
        ]).resolve(library, DriveConflictPolicy.remote).state,
        restoreDriveConfiguration(library, history, storage),
      ]) {
        expect(result.snippets.single.content, 'revised');
        expect(result.snippets.single.category, name);
        expect(result.snippets.single.subgroup, 'A');
        expect(result.categories.single.toJson(), category.toJson());
      }
    });
  }

  test('An existing 角色 suppresses only the unused starter 角色词', () {
    const role = SnippetCategory(name: '角色', target: SnippetTarget.character);
    const starter = SnippetTreeHelper.defaultCharacterCategory;
    const fresh = AppPersistedState(drive: config, categories: [starter]);
    final library = AppPersistedState(
      drive: config,
      categories: const [role],
      snippets: [moved.copyWith(category: role.name, target: role.target)],
    );
    for (final (local, peer) in [(fresh, library), (library, fresh)]) {
      final result = DriveSyncPlan(storage, [
        snapshot(peer),
      ]).resolve(local, DriveConflictPolicy.merge).state;
      expect(result.categories.single.name, role.name);
      expect(result.snippets.single.category, role.name);
      final restored = restoreDriveConfiguration(
        local,
        snapshot(peer),
        storage,
      );
      expect(restored.categories.single.name, role.name);
    }
    final second = AppPersistedState(
      categories: const [starter],
      snippets: [
        moved.copyWith(
          id: 'other',
          name: 'other',
          category: starter.name,
          target: starter.target,
          content: 'other',
        ),
      ],
    );
    final both = DriveSyncPlan(storage, [
      snapshot(second),
    ]).resolve(library, DriveConflictPolicy.merge).state;
    expect(both.categories.map((c) => c.name), unorderedEquals(['角色', '角色词']));
  });

  test('Custom character categories still honor deletion with no starter', () {
    const local = AppPersistedState(
      drive: config,
      categories: [
        SnippetCategory(name: 'Characters', target: SnippetTarget.character),
        SnippetCategory(name: '角色', target: SnippetTarget.positive),
      ],
    );
    final peer = snapshot(
      const AppPersistedState(
        deletedCategoryTimestamps: {'Characters': 400, '角色': 400},
      ),
    );
    final merged = DriveSyncPlan(storage, [
      peer,
    ]).resolve(local, DriveConflictPolicy.merge).state;
    expect(merged.categories, isEmpty);
    expect(restoreDriveConfiguration(local, peer, storage).categories, isEmpty);
  });

  test(
    'Drive sync preserves a character category toggle alongside subgroup edits',
    () {
      const cast = SnippetCategory(
        name: 'Cast',
        target: SnippetTarget.character,
      );
      const original = AppPersistedState(drive: config, categories: [cast]);
      final baseline = DriveSyncPlan(
        storage,
        [],
      ).syncedRevisionDigests(original);
      final remote = AppPersistedState(
        drive: config,
        categories: [cast.copyWith(singleCharacter: true)],
        categoryUpdatedAt: {'Cast': 20},
      );
      final plan = DriveSyncPlan(storage, [
        snapshot(remote),
      ], baseline: baseline);
      final incoming = plan.resolve(original, DriveConflictPolicy.ask);
      expect(incoming.details, isEmpty);
      expect(incoming.state.categories.single.singleCharacter, isTrue);
      final local = AppPersistedState(
        drive: config,
        categories: [
          cast.copyWith(subgroups: ['Winter']),
        ],
        categoryUpdatedAt: {'Cast': 10},
      );
      final conflict = plan.resolve(local, DriveConflictPolicy.ask);
      expect(conflict.details.single.key, 'category/Cast');
      expect(conflict.details.single.remote!['singleCharacter'], isTrue);
    },
  );

  test(
    'An independent move and content edit merge both ways without a conflict',
    () {
      final base = AppPersistedState(
        drive: config,
        snippets: [
          moved.copyWith(
            category: old.name,
            subgroup: 'a',
            content: 'base',
            updatedAt: 10,
          ),
        ],
        categories: [old],
      );
      final baseline = DriveSyncPlan(storage, []).syncedRevisionDigests(base);
      final a = AppPersistedState(
        drive: config,
        snippets: [moved.copyWith(content: 'base')],
        categories: [current],
        deletedCategoryTimestamps: {old.name: 200},
      );
      final b = AppPersistedState(
        drive: config,
        snippets: [
          base.snippets.single.copyWith(content: 'new text', updatedAt: 210),
        ],
        categories: [old],
      );
      for (final (here, peer) in [(a, b), (b, a)]) {
        final result = DriveSyncPlan(storage, [
          snapshot(peer),
        ], baseline: baseline).resolve(here, DriveConflictPolicy.ask);
        expect(result.details, isEmpty);
        expect(result.state.snippets.single.content, 'new text');
        expect(result.state.snippets.single.category, current.name);
        expect(result.state.snippets.single.subgroup, isNull);
        expect(result.state.snippets.single.updatedAt, greaterThan(210));
        expect(result.state.categories.map((c) => c.name), [current.name]);
      }
    },
  );

  test('Renaming a group on both devices keeps a decision for the user', () {
    final base = AppPersistedState(
      drive: config,
      categories: [old],
      snippets: [moved.copyWith(category: old.name)],
    );
    final local = AppPersistedState(
      drive: config,
      categories: [current],
      snippets: [moved],
      deletedCategoryTimestamps: {old.name: 250},
    );
    final peer = AppPersistedState(
      drive: config,
      categories: [empty],
      snippets: [moved.copyWith(category: empty.name)],
      deletedCategoryTimestamps: {old.name: 240},
    );
    final plan = DriveSyncPlan(storage, [
      snapshot(peer),
    ], baseline: DriveSyncPlan(storage, []).syncedRevisionDigests(base));
    final result = plan.resolve(local, DriveConflictPolicy.ask);
    expect(result.details.single.key, 'snippet/s');
    final selected = plan.resolve(
      local,
      DriveConflictPolicy.local,
      conflictsOnly: true,
      choices: {'snippet/s': DriveConflictPolicy.local},
    );
    expect(selected.state.snippets.single.category, current.name);
    expect(selected.state.categories.map((c) => c.name), [current.name]);
  });

  test('Simultaneous new subgroups merge but editing a deleted category needs a decision', () {
    final baseline = DriveSyncPlan(storage, []).syncedRevisionDigests(
      const AppPersistedState(drive: config, categories: [old]),
    );
    final local = AppPersistedState(
      drive: config,
      categories: [
        old.copyWith(subgroups: ['L']),
      ],
      categoryUpdatedAt: {old.name: 100},
    );
    final peer = AppPersistedState(
      drive: config,
      categories: [
        old.copyWith(subgroups: ['R']),
      ],
      categoryUpdatedAt: {old.name: 120},
    );
    final merged = DriveSyncPlan(storage, [
      snapshot(peer),
    ], baseline: baseline).resolve(local, DriveConflictPolicy.ask);
    expect(merged.details, isEmpty);
    expect(
      merged.state.categories.single.subgroups,
      unorderedEquals(['L', 'R']),
    );
    final deleted = AppPersistedState(
      drive: config,
      deletedCategoryTimestamps: {old.name: 200},
    );
    final plan = DriveSyncPlan(storage, [
      snapshot(deleted),
    ], baseline: baseline);
    final preview = plan.resolve(local, DriveConflictPolicy.ask);
    expect(preview.details.single.remote, isNull);
    final kept = plan.resolve(
      local,
      DriveConflictPolicy.merge,
      conflictsOnly: true,
      choices: {'category/旧分类': DriveConflictPolicy.local},
    );
    expect(kept.state.categories.single.subgroups, ['L']);
    expect(kept.state.categoryUpdatedAt[old.name], greaterThan(200));
    expect(kept.state.deletedCategoryTimestamps, isEmpty);
  });

  test('Keep local does not reimport stale empty categories after moving snippets, even with a branch and a legacy snapshot', () {
    final branch = moved.copyWith(
      id: 'branch',
      category: '旧分类',
      parentId: 's',
      branchGroup: '服装',
    );
    final local = AppPersistedState(
      drive: config,
      snippets: [moved, branch],
      categories: [current, empty],
    );
    final peer = snapshot(
      AppPersistedState(
        snippets: [
          moved.copyWith(category: old.name, updatedAt: 100),
          moved.copyWith(id: 'new', name: 'new', category: '云端新增'),
        ],
        categories: [
          old,
          old.copyWith(name: '历史空分类'),
          old.copyWith(name: '云端新增', subgroups: ['a']),
        ],
      ),
    );
    final result = DriveSyncPlan(storage, [
      peer,
    ]).resolve(local, DriveConflictPolicy.local).state;
    expect(result.categories.map((v) => v.name), ['新分类', '留空备用', '云端新增']);
    expect(result.snippets.firstWhere((s) => s.id == 'branch').parentId, 's');
    expect(result.categories.last.subgroups, ['a']);
    expect(result.snippets.length, 3);
    final again = DriveSyncPlan(storage, [
      peer,
    ]).resolve(result, DriveConflictPolicy.ask).state;
    expect(again.categories.map((v) => v.name), ['新分类', '留空备用', '云端新增']);
    expect(
      SnippetTreeHelper.allCategories([branch], []).single.name,
      old.name,
      reason: 'Orphans are independent roots',
    );
  });

  test('A local rename wins over faster peer clocks and persists on another device', () {
    const local = AppPersistedState(
      drive: config,
      snippets: [moved],
      categories: [current],
      deletedCategoryTimestamps: {'旧分类': 200},
      deletedCategoryNames: {'旧分类'},
    );
    final stale = AppPersistedState(
      drive: config,
      snippets: [moved.copyWith(category: old.name, updatedAt: 500)],
      categories: [old],
      categoryUpdatedAt: {old.name: 500},
    );
    final result = DriveSyncPlan(storage, [
      snapshot(stale),
    ]).resolve(local, DriveConflictPolicy.local).state;
    expect(result.categories.map((c) => c.name), [current.name]);
    expect(result.deletedCategoryTimestamps[old.name], greaterThan(500));
    final next = DriveSyncPlan(storage, [
      snapshot(result),
    ]).resolve(stale, DriveConflictPolicy.merge).state;
    expect(next.categories.map((c) => c.name), [current.name]);
    expect(next.snippets.single.category, current.name);
  });

  test('A per-item keep-local decision for a move also retires the rejected old name', () {
    const local = AppPersistedState(
      drive: config,
      snippets: [moved],
      categories: [current],
      deletedCategoryTimestamps: {'旧分类': 200},
      deletedCategoryNames: {'旧分类'},
    );
    final stale = snapshot(
      AppPersistedState(
        snippets: [moved.copyWith(category: old.name, updatedAt: 500)],
        categories: [old],
        categoryUpdatedAt: {old.name: 500},
      ),
    );
    final first = DriveSyncPlan(storage, [stale]);
    final kept = first
        .resolve(
          local,
          DriveConflictPolicy.local,
          conflictsOnly: true,
          choices: const {'snippet/s': DriveConflictPolicy.local},
        )
        .state;
    final replay = DriveSyncPlan(
      storage,
      [stale],
      baseline: first.syncedRevisionDigests(kept),
    ).resolve(kept, DriveConflictPolicy.ask);
    expect(replay.conflicts, 0);
    expect(replay.state.categories.map((c) => c.name), [current.name]);
    expect(replay.state.deletedCategoryTimestamps[old.name], greaterThan(500));
  });

  test('Old Chrome metadata cannot add a removed subgroup, whichever snapshot comes first', () {
    final chrome = jsonEncode({
      'settings': {
        'snippetCategories': [
          old.copyWith(subgroups: ['obsolete']).toJson(),
        ],
      },
    });
    final desktop = snapshot(
      const AppPersistedState(
        categories: [old],
        categoryUpdatedAt: {'旧分类': 100},
      ),
    );
    for (final peers in [
      [desktop, chrome],
      [chrome, desktop],
    ]) {
      final result = DriveSyncPlan(storage, peers).resolve(
        const AppPersistedState(drive: config),
        DriveConflictPolicy.merge,
      );
      expect(result.state.categories.single.subgroups, isEmpty);
    }
  });

  test(
    'A real later re-creation overrides a legacy local delete in merge mode',
    () {
      final newer = snapshot(
        const AppPersistedState(
          categories: [old],
          categoryUpdatedAt: {'旧分类': 200},
        ),
      );
      const local = AppPersistedState(
        drive: config,
        deletedCategoryNames: {'旧分类'},
        deletedCategoryTimestamps: {'旧分类': 100},
      );
      final state = DriveSyncPlan(storage, [
        newer,
      ]).resolve(local, DriveConflictPolicy.merge).state;
      expect(state.categories.single.name, old.name);
      expect(state.deletedCategoryTimestamps, isEmpty);
    },
  );
}
