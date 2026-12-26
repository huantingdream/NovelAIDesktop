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
    'cleanup is opt-in and preserves snippets and branch links',
    (tester) async {
      final storage = _Storage();
      final c = await _showLibrary(tester, storage);
      final before = storage.writes;
      await _tap(tester, '清理空分类');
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
      expect(c.categories, hasLength(3));

      await _tap(tester, '清理空分类');
      expect(_inDialog('0 / 2'), findsOneWidget);
      await _tap(tester, '全选');
      await _tap(tester, '删除所选');
      expect(storage.writes, before + 1);
      expect(
        storage.last!.deletedCategoryTimestamps.keys,
        containsAll(['Legacy', 'Unused']),
      );
      expect(c.categories.single.name, 'Used');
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
      unorderedEquals(['Legacy', 'Used']),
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
      unorderedEquals(['Unused', 'Used']),
    );
    expect(c.snippets.singleWhere((s) => s.id == 'new').category, 'Unused');
    expect(find.text('清理空分类'), findsNothing);
  });
}
