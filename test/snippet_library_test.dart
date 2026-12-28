import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

class _TestStorage extends StorageService {
  _TestStorage(String path) : super(customFilePath: path);
  late Future<void> saved;
  @override
  Future<void> save(AppPersistedState state) => saved = super.save(state);
}

void main() {
  test('A fresh studio has no positive, negative or block prompts', () {
    final controller = AppController();
    addTearDown(controller.dispose);
    for (final blocks in [true, false, true]) {
      controller.setUseBlocksMode(blocks);
      expect(controller.config.prompt, isEmpty);
      expect(controller.config.negativePrompt, isEmpty);
      expect(controller.promptBlocks, isEmpty);
    }
    controller.addPromptBlock(content: 'new prompt');
    expect(controller.config.prompt, 'new prompt');
  });

  test('undo parent deletion restores only unchanged outfit branches and persists their defaults', () async {
    final dir = await Directory.systemTemp.createTemp('nai-branch-undo-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = _TestStorage(p.join(dir.path, 'state.json'));
    final c = AppController(storage: storage);
    addTearDown(c.dispose);
    final root = c.upsertSnippet(
      const Snippet(
        id: 'root',
        name: '角色',
        category: '人物',
        content: 'portrait',
        target: SnippetTarget.character,
      ),
    );
    for (final id in ['coat', 'hat', 'bag']) {
      c.upsertSnippet(
        root.copyWith(
          id: id,
          name: id,
          content: id,
          parentId: root.id,
          branchGroup: '穿搭',
          branchDefault: true,
        ),
      );
    }
    final deleted = c.deleteSnippet(root.id)!;
    await storage.saved;
    final detached = (await storage.load()).snippets;
    expect(detached, hasLength(3));
    expect(
      detached.every(
        (s) => s.parentId == null && s.branchGroup == null && !s.branchDefault,
      ),
      isTrue,
    );
    final hat = c.snippets.singleWhere((s) => s.id == 'hat');
    c.upsertSnippet(hat.copyWith(content: 'edited independently'));
    c.deleteSnippet('bag');
    c.restoreSnippet(deleted);
    await storage.saved;
    final result = (await storage.load()).snippets;
    expect(result.map((s) => s.id), unorderedEquals(['root', 'coat', 'hat']));
    final coat = result.singleWhere((s) => s.id == 'coat');
    expect(coat.parentId, 'root');
    expect(coat.branchGroup, '穿搭');
    expect(coat.branchDefault, isTrue);
    expect(
      coat.updatedAt,
      greaterThan(detached.singleWhere((s) => s.id == 'coat').updatedAt!),
    );
    final edited = result.singleWhere((s) => s.id == 'hat');
    expect(edited.parentId, isNull);
    expect(edited.content, 'edited independently');
  });

  test(
    'Only the built-in character category stays pinned and protected',
    () async {
      final dir = await Directory.systemTemp.createTemp('nai-category-order-');
      addTearDown(() => dir.delete(recursive: true));
      final storage = _TestStorage(p.join(dir.path, 'state.json'));
      final c = AppController(storage: storage);
      addTearDown(c.dispose);
      final original = c.categories.map((cat) => cat.name).toList();
      expect(original.first, '角色词');
      expect(c.defaultSnippetCategoryName, original[1]);
      c.setCategorySingleCharacter('角色词', false);
      c.addSubgroupToCategory('角色词', 'Friends');
      c.addCategory(
        const SnippetCategory(name: '角色词', target: SnippetTarget.positive),
      );
      c.deleteCategory('角色词');
      c.renameCategory('角色词', 'Renamed');
      expect(c.deleteEmptyCategories({'角色词'}), 0);
      expect(c.categories.map((cat) => cat.name), original);
      expect(c.categories.first.target, SnippetTarget.character);
      expect(c.categories.first.singleCharacter, isFalse);
      expect(c.categories.first.subgroups, ['Friends']);

      c.addCategory(
        const SnippetCategory(name: '角色', target: SnippetTarget.positive),
      );
      expect(c.isFixedCharacterCategory('角色'), isFalse);
      c.deleteCategory('角色');
      for (final name in ['Characters', 'Cast']) {
        c.addCategory(
          SnippetCategory(name: name, target: SnippetTarget.character),
        );
        c.setCategorySingleCharacter(name, true);
      }
      c.reorderCategories(c.categories.length - 1, 0);
      expect(c.defaultSnippetCategoryName, 'Cast');
      c.renameCategory('Cast', 'Leads');
      expect(c.categories[1].name, 'Leads');
      expect(c.deleteEmptyCategories({'角色词', 'Characters', 'Leads'}), 2);
      await storage.saved;
      final reloaded = await storage.load();
      expect(reloaded.categories.map((cat) => cat.name), original);
      expect(reloaded.categories.first.singleCharacter, isFalse);
      expect(reloaded.categories.first.subgroups, ['Friends']);
      expect(reloaded.deletedCategoryNames, isNot(contains('角色词')));
      expect(reloaded.deletedCategoryTimestamps, isNot(contains('角色词')));
    },
  );

  test(
    'A saved character category named 角色 takes precedence over 角色词',
    () async {
      final dir = await Directory.systemTemp.createTemp('nai-role-category-');
      addTearDown(() => dir.delete(recursive: true));
      final storage = _TestStorage(p.join(dir.path, 'state.json'));
      await storage.save(
        const AppPersistedState(
          categories: [
            SnippetCategory(name: 'Style', target: SnippetTarget.positive),
            SnippetCategory(name: '角色', target: SnippetTarget.character),
            SnippetCategory(name: 'Light', target: SnippetTarget.positive),
          ],
        ),
      );
      final c = AppController(storage: storage);
      addTearDown(c.dispose);
      await c.initialize();
      expect(c.categories.map((cat) => cat.name), ['角色', 'Style', 'Light']);
      expect(c.defaultSnippetCategoryName, 'Style');
      c.addCategory(
        const SnippetCategory(name: '角色词', target: SnippetTarget.character),
      );
      expect(c.isFixedCharacterCategory('角色'), isTrue);
      expect(c.isFixedCharacterCategory('角色词'), isFalse);
      expect(c.categories.map((cat) => cat.name), contains('角色词'));
      c.deleteCategory('角色词');
      c.deleteCategory('角色');
      c.renameCategory('角色', 'Cast');
      c.reorderCategories(0, 2);
      await storage.saved;
      expect(c.categories.map((cat) => cat.name), ['角色', 'Style', 'Light']);
      expect(
        (await storage.load()).categories.map((cat) => cat.name),
        unorderedEquals(['角色', 'Style', 'Light']),
      );
    },
  );

  test(
    'Import uses the existing 角色 and keeps its subgroups and manual order',
    () async {
      final dir = await Directory.systemTemp.createTemp('nai-role-import-');
      addTearDown(() => dir.delete(recursive: true));
      final storage = _TestStorage(p.join(dir.path, 'state.json'));
      final c = AppController(storage: storage);
      addTearDown(c.dispose);
      const roles = SnippetCategory(
        name: '角色',
        target: SnippetTarget.character,
        subgroups: ['Group A', 'Group B'],
      );
      final ordinary = c.categories.skip(1).map((c) => c.name).toList();
      c.importBackupJson(
        storage.buildPortableBackupJson(
          const AppPersistedState(categories: [roles]),
        ),
      );
      await storage.saved;
      expect(c.categories.map((cat) => cat.name), ['角色', ...ordinary]);
      expect(c.categories.first.subgroups, roles.subgroups);
      expect(c.categories.first.singleCharacter, isTrue);
      expect(c.defaultSnippetCategoryName, ordinary.first);
    },
  );

  test('Deleting the last editable category keeps snippets and branches unassigned across saves', () async {
    final dir = await Directory.systemTemp.createTemp('novelai-categories-');
    final file = File(p.join(dir.path, 'state.json'));
    addTearDown(() async {
      await dir.delete(recursive: true);
    });
    final storage = _TestStorage(file.path);
    expect((await storage.load()).categories, isNotEmpty);
    await file.writeAsString('{}');
    expect((await storage.load()).categories, isNotEmpty);

    final controller = AppController(storage: storage);
    addTearDown(controller.dispose);
    const snippet = Snippet(
      id: 'main',
      name: '主词块',
      category: '导入的分类',
      subgroup: '服饰',
      content: 'outfit',
      target: SnippetTarget.character,
    );
    controller.upsertSnippet(snippet);
    controller.upsertSnippet(
      snippet.copyWith(
        id: 'branch',
        parentId: 'main',
        branchGroup: '配饰',
        content: 'hat',
      ),
    );
    expect(controller.categories.last.name, snippet.category);
    for (final cat in controller.categories) {
      controller.deleteCategory(cat.name);
    }
    expect(controller.categories.single.name, '角色词');
    expect(controller.defaultSnippetCategoryName, isEmpty);
    expect(
      controller.snippetTree.childrenByParent['main']!.single.content,
      'hat',
    );
    final master = controller.snippets.singleWhere((s) => s.id == 'main');
    controller.upsertSnippet(master.copyWith(name: '重新保存'));
    await storage.saved;
    final loaded = await storage.load();
    expect(loaded.categories.single.name, '角色词');
    expect(loaded.snippets, hasLength(2));
    expect(loaded.deletedCategoryNames, contains(snippet.category));
    for (final item in loaded.snippets) {
      expect(item.category, isEmpty);
      expect(item.subgroup, isNull);
      expect(item.target, SnippetTarget.character);
    }
    controller.addCategory(
      const SnippetCategory(name: '导入的分类', target: SnippetTarget.positive),
    );
    await storage.saved;
    final restored = await storage.load();
    expect(restored.categories.map((cat) => cat.name), [
      '角色词',
      snippet.category,
    ]);
    expect(controller.defaultSnippetCategoryName, snippet.category);
    expect(restored.deletedCategoryNames, isNot(contains(snippet.category)));
  });
}
