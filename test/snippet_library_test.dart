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

  test('Deleting the last category keeps snippets and branches unassigned across saves', () async {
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
    expect(controller.categories, isEmpty);
    expect(
      controller.snippetTree.childrenByParent['main']!.single.content,
      'hat',
    );
    final master = controller.snippets.singleWhere((s) => s.id == 'main');
    controller.upsertSnippet(master.copyWith(name: '重新保存'));
    await storage.saved;
    final loaded = await storage.load();
    expect(loaded.categories, isEmpty);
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
    expect(restored.categories.single.name, snippet.category);
    expect(restored.deletedCategoryNames, isNot(contains(snippet.category)));
  });
}
