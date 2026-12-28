import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/library/library_manager_page.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

const _platforms = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.android,
  TargetPlatform.iOS,
});

const _snippet = Snippet(
  id: 's',
  name: 'Character',
  content: 'portrait',
  category: 'Used',
  target: SnippetTarget.positive,
);

Future<AppController> _open(WidgetTester tester) async {
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(390, 844)
      : const Size(1360, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = AppController(storage: _Storage());
  addTearDown(c.dispose);
  c.deleteEmptyCategories(c.categories.map((cat) => cat.name).toSet());
  c.addCategory(
    const SnippetCategory(name: 'Unused', target: SnippetTarget.positive),
  );
  c.upsertSnippet(_snippet);
  c.upsertPreset(const Preset(id: 'p', name: 'Island', prompt: 'sky'));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: ListenableBuilder(
        listenable: c,
        builder: (_, _) => Scaffold(body: LibraryManagerPage(controller: c)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _menu(WidgetTester tester, Finder target) async {
  final point = tester.getCenter(target.hitTestable().first);
  if (DesktopPlatform.isMobile) {
    await tester.longPressAt(point);
  } else {
    await tester.tapAt(
      point,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
  }
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String name) async {
  await tester.tap(find.widgetWithText(PopupMenuItem<String>, name));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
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
  testWidgets('category row context menu works without selecting the row', (
    tester,
  ) async {
    final c = await _open(tester);
    if (DesktopPlatform.isMobile) {
      await tester.tap(find.text('分类'));
      await tester.pumpAndSettle();
    }
    await _menu(tester, find.text('Unused'));
    await _choose(tester, '删除分类');
    expect(c.categories.map((cat) => cat.name), isNot(contains('Unused')));
    expect(c.snippets.single.id, 's');
  }, variant: _platforms);

  testWidgets('category search temporarily expands matching groups', (
    tester,
  ) async {
    final c = await _open(tester);
    c.addSubgroupToCategory('Unused', 'Winter');
    c.addSubgroupToCategory('Unused', 'Summer');
    if (DesktopPlatform.isMobile) await tester.tap(find.text('分类'));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('library-category-search'));
    final category = find.byKey(const ValueKey('Unused'));
    expect(find.text('Winter'), findsNothing);
    await tester.enterText(search, 'wIn');
    await tester.pumpAndSettle();
    expect(category, findsOneWidget);
    expect(find.byKey(const ValueKey('Used')), findsNothing);
    expect(find.text('Winter'), findsOneWidget);
    expect(find.text('Summer'), findsNothing);
    if (!DesktopPlatform.isMobile) expect(find.text('portrait'), findsWidgets);

    await tester.tap(find.byTooltip('清空分类搜索'));
    await tester.pumpAndSettle();
    expect(find.text('Winter'), findsNothing);
    await tester.tap(find.byTooltip('展开「Unused」'));
    await tester.pumpAndSettle();
    expect(find.text('Summer'), findsOneWidget);
    await tester.tap(find.byTooltip('收起「Unused」'));
    await tester.pumpAndSettle();
    expect(find.text('Summer'), findsNothing);
    expect(search, findsOneWidget);
    await tester.enterText(search, 'unus');
    await tester.pumpAndSettle();
    expect(category, findsOneWidget);
    expect(find.byKey(const ValueKey('Used')), findsNothing);
    await tester.tap(find.text('Unused').hitTestable().first);
    await tester.pumpAndSettle();
    if (DesktopPlatform.isMobile) expect(search, findsNothing);
    expect(find.text('portrait'), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: _platforms);

  testWidgets(
    'the pinned character category keeps its menu and sort protections',
    (tester) async {
      final c = await _open(tester);
      c.addCategory(
        const SnippetCategory(name: '角色', target: SnippetTarget.character),
      );
      if (DesktopPlatform.isMobile) await tester.tap(find.text('分类'));
      await tester.pumpAndSettle();
      expect(c.categories.first.name, '角色');
      await _menu(tester, find.byKey(const ValueKey('角色')));
      expect(find.text('删除分类'), findsNothing);
      expect(find.text('重命名分类'), findsNothing);
      expect(find.text('新增子分组'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, '角色单选'),
      );
      await tester.pumpAndSettle();
      expect(c.categories.first.singleCharacter, isFalse);
      await tester.enterText(
        find.byKey(const ValueKey('library-category-search')),
        'unused',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('角色')), findsNothing);
      await tester.tap(find.byTooltip('自定义分类排序'));
      await tester.pumpAndSettle();
      final fixed = find.byKey(const ValueKey('tree-cat-sort-角色'));
      final firstMovable = c.categories[1].name;
      final movable = find.byKey(ValueKey('tree-cat-sort-$firstMovable'));
      expect(
        tester.getTopLeft(fixed).dy,
        lessThan(tester.getTopLeft(movable).dy),
      );
      expect(
        find.descendant(
          of: fixed,
          matching: find.byType(ReorderableDragStartListener),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: fixed, matching: find.byType(IconButton)),
        findsNothing,
      );
      final up = find.descendant(
        of: movable,
        matching: find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
      );
      expect(tester.widget<IconButton>(up).onPressed, isNull);
      await tester.tap(
        find.descendant(
          of: movable,
          matching: find.byIcon(Icons.arrow_downward_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(c.categories.first.name, '角色');
      expect(c.categories[2].name, firstMovable);
      await tester.tap(find.byTooltip('完成分类排序'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('角色')), findsNothing);
      expect(find.byKey(const ValueKey('Unused')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );
  testWidgets('single character mode can be toggled on an inferred category', (
    tester,
  ) async {
    final c = await _open(tester);
    c.upsertSnippet(_snippet.copyWith(target: SnippetTarget.character));
    if (DesktopPlatform.isMobile) await tester.tap(find.text('分类'));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(CheckedPopupMenuItem<String>, '角色单选');
    await _menu(tester, find.byKey(const ValueKey('Used')));
    expect(
      tester.widget<CheckedPopupMenuItem<String>>(toggle).checked,
      isFalse,
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    c.renameCategory('Used', 'Cast');
    await tester.pumpAndSettle();
    await _menu(tester, find.byKey(const ValueKey('Cast')));
    expect(tester.widget<CheckedPopupMenuItem<String>>(toggle).checked, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(
      c.categories.singleWhere((cat) => cat.name == 'Cast').singleCharacter,
      isFalse,
    );
    expect(c.snippets.single.target, SnippetTarget.character);
  }, variant: _platforms);
  testWidgets(
    'both snippet sort modes expose the same card menu as their button',
    (tester) async {
      final c = await _open(tester);
      await _menu(tester, find.text('portrait'));
      await _choose(tester, '复制一份');
      expect(c.snippets, hasLength(2));
      await tester.tap(find.text('自定义排序'));
      await tester.pumpAndSettle();
      await _menu(tester, find.byKey(const ValueKey('s')));
      c.upsertSnippet(
        _snippet.copyWith(id: 'other', name: 'Other', pinned: true),
      );
      await tester.pumpAndSettle();
      await _choose(tester, '删除词块');
      expect(c.snippets.map((s) => s.id), isNot(contains('s')));
      expect(c.snippets.map((s) => s.id), contains('other'));
    },
    variant: _platforms,
  );
  testWidgets('preset context action stays bound to its ID through a reorder', (
    tester,
  ) async {
    final c = await _open(tester);
    c.setManagerTabIndex(1);
    await tester.pumpAndSettle();
    await _menu(tester, find.byKey(const ValueKey('p')));
    c.upsertPreset(
      const Preset(
        id: 'other',
        name: 'Mountain',
        prompt: 'hills',
        pinned: true,
      ),
    );
    await tester.pumpAndSettle();
    await _choose(tester, '删除预设');
    expect(c.presets.single.id, 'other');
  }, variant: _platforms);
}
