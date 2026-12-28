import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/library/library_manager_page.dart';

class _Storage extends StorageService {
  AppPersistedState? last;
  int writes = 0;

  @override
  Future<void> save(AppPersistedState state) async {
    writes++;
    last = state;
  }
}

const _main = Snippet(
  id: 'main',
  name: 'Character',
  category: 'Used',
  target: SnippetTarget.positive,
  content: 'portrait',
);

Future<AppController> _showLibrary(
  WidgetTester tester,
  _Storage storage, {
  Size size = const Size(1440, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = AppController(storage: storage);
  addTearDown(c.dispose);
  c.deleteEmptyCategories(c.categories.map((cat) => cat.name).toSet());
  c.addCategory(
    const SnippetCategory(
      name: 'Legacy',
      target: SnippetTarget.positive,
      subgroups: ['Winter', 'Summer'],
    ),
  );
  c.addCategory(
    const SnippetCategory(name: 'Unused', target: SnippetTarget.positive),
  );
  c.upsertSnippet(_main);
  c.upsertSnippet(
    const Snippet(
      id: 'branch',
      parentId: 'main',
      name: 'Coat',
      category: 'Legacy',
      subgroup: 'Winter',
      branchGroup: 'Clothes',
      target: SnippetTarget.positive,
      content: 'coat',
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: ListenableBuilder(
        listenable: c,
        builder: (context, _) =>
            Scaffold(body: LibraryManagerPage(controller: c)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

Finder _inDialog(String text) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

Future<void> _clickWithMouse(
  WidgetTester tester,
  TestGesture mouse,
  Finder target,
) async {
  final position = tester.getCenter(target);
  await mouse.moveTo(position);
  await tester.pumpAndSettle();
  await mouse.down(position);
  await mouse.up();
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });

  testWidgets(
    'desktop mouse can delete unselected categories via the hover menu',
    (tester) async {
      final storage = _Storage();
      final c = await _showLibrary(tester, storage);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      Future<void> chooseDelete(String name) async {
        await mouse.moveTo(tester.getCenter(find.text(name).first));
        await tester.pumpAndSettle();
        await _clickWithMouse(
          tester,
          mouse,
          find.byIcon(Icons.more_horiz_rounded).hitTestable(),
        );
        await _clickWithMouse(tester, mouse, find.text('删除分类'));
      }

      await chooseDelete('Unused');
      expect(find.text('Unused'), findsNothing);
      expect(storage.last!.deletedCategoryTimestamps, contains('Unused'));

      await chooseDelete('Legacy');
      expect(_inDialog('删除分类「Legacy」？'), findsOneWidget);
      await _clickWithMouse(tester, mouse, _inDialog('取消'));
      expect(find.text('Legacy'), findsOneWidget);
      await chooseDelete('Legacy');
      await _clickWithMouse(tester, mouse, _inDialog('删除分类'));
      expect(c.categories.map((cat) => cat.name), ['角色词', 'Used']);
      expect(c.snippets, hasLength(2));
      final branch = c.snippetTree.childrenByParent['main']!.single;
      expect(branch.category, isEmpty);
      expect(branch.subgroup, isNull);
      expect(storage.last!.deletedCategoryTimestamps, contains('Legacy'));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  test('a category inferred from a snippet can be edited and stays deleted after undo', () {
    final c = AppController(storage: _Storage());
    addTearDown(c.dispose);
    c.upsertSnippet(_main.copyWith(subgroup: 'Original'));
    c.addSubgroupToCategory('Used', 'New');
    expect(
      c.categories.singleWhere((cat) => cat.name == 'Used').subgroups,
      containsAll(['Original', 'New']),
    );
    final snippet = c.deleteSnippet('main')!;
    c.deleteCategory('Used');
    c.restoreSnippet(snippet);
    expect(c.categories.map((cat) => cat.name), isNot(contains('Used')));
    expect(c.snippets.single.category, isEmpty);
    expect(c.snippets.single.subgroup, isNull);
  });

  for (final presets in [false, true]) {
    testWidgets(
      'library ${presets ? 'preset' : 'snippet'} menu keeps its target when the list reorders',
      (tester) async {
        final c = await _showLibrary(tester, _Storage());
        if (presets) {
          c.upsertPreset(const Preset(id: 'main', name: 'First', prompt: 'a'));
          c.setManagerTabIndex(1);
          await tester.pumpAndSettle();
        } else {
          await _tap(tester, '自定义排序');
        }
        await tester.tap(find.byTooltip(presets ? '预设操作' : '词块操作').first);
        await tester.pumpAndSettle();
        if (presets) {
          c.upsertPreset(
            const Preset(
              id: 'second',
              name: 'Second',
              prompt: 'b',
              pinned: true,
            ),
          );
        } else {
          c.upsertSnippet(
            _main.copyWith(id: 'second', name: 'Second', pinned: true),
          );
        }
        await tester.pumpAndSettle();
        final label = presets ? '删除预设' : '删除词块';
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, label));
        await tester.pumpAndSettle();
        final ids = presets
            ? c.presets.map((p) => p.id)
            : c.snippets.map((s) => s.id);
        expect(ids, contains('second'));
        expect(ids, isNot(contains('main')));
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.macOS,
      }),
    );
  }

  testWidgets(
    'cleanup is opt-in and preserves snippets and branch links',
    (tester) async {
      final storage = _Storage();
      final c = await _showLibrary(tester, storage);
      final before = storage.writes;
      await _tap(tester, '清理空分类');
      expect(_inDialog('角色词'), findsNothing);
      expect(_inDialog('Used'), findsNothing);
      expect(_inDialog('Unused'), findsOneWidget);
      expect(_inDialog('Legacy'), findsOneWidget);
      expect(_inDialog('2 个子分组 · 1 个分支引用'), findsOneWidget);
      expect(find.textContaining('下次同步词库'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '删除所选'))
            .onPressed,
        isNull,
      );
      await _tap(tester, '全选');
      expect(_inDialog('2 / 2'), findsOneWidget);
      await _tap(tester, '取消全选');
      expect(_inDialog('0 / 2'), findsOneWidget);
      await _tap(tester, '全选');
      await _tap(tester, '取消');
      expect(storage.writes, before);
      expect(c.categories, hasLength(4));

      await _tap(tester, '清理空分类');
      expect(_inDialog('0 / 2'), findsOneWidget);
      await _tap(tester, '全选');
      await _tap(tester, '删除所选');
      expect(storage.writes, before + 1);
      expect(
        storage.last!.deletedCategoryTimestamps.keys,
        containsAll(['Legacy', 'Unused']),
      );
      expect(c.categories.map((cat) => cat.name), ['角色词', 'Used']);
      expect(storage.last!.deletedCategoryTimestamps, isNot(contains('角色词')));
      expect(c.snippets, hasLength(2));
      final branch = c.snippetTree.childrenByParent['main']!.single;
      expect(branch.category, isEmpty);
      expect(branch.subgroup, isNull);
      expect(branch.content, 'coat');
      expect(branch.branchGroup, 'Clothes');
      expect(find.text('清理空分类'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('narrow English dialog deletes only the checked category', (
    tester,
  ) async {
    final c = await _showLibrary(
      tester,
      _Storage(),
      size: const Size(320, 720),
    );
    await _tap(tester, '分类');
    c.toggleLanguage();
    await tester.pumpAndSettle();
    await _tap(tester, 'Clean up empty categories');
    expect(_inDialog('2 subgroups · 1 branch'), findsOneWidget);
    await tester.ensureVisible(_inDialog('Unused'));
    await tester.pumpAndSettle();
    await tester.tap(_inDialog('Unused'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Delete selected');
    expect(
      c.categories.map((cat) => cat.name),
      unorderedEquals(['角色词', 'Legacy', 'Used']),
    );
    expect(c.snippetTree.childrenByParent['main']!.single.category, 'Legacy');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a category populated during review is preserved', (
    tester,
  ) async {
    final c = await _showLibrary(tester, _Storage());
    await _tap(tester, '清理空分类');
    await _tap(tester, '全选');
    c.upsertSnippet(_main.copyWith(id: 'new', category: 'Unused'));
    await tester.pumpAndSettle();
    await _tap(tester, '删除所选');
    expect(
      c.categories.map((cat) => cat.name),
      unorderedEquals(['角色词', 'Unused', 'Used']),
    );
    expect(c.snippets.singleWhere((s) => s.id == 'new').category, 'Unused');
    expect(find.text('清理空分类'), findsNothing);
  });
}
