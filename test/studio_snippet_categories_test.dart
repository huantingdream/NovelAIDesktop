import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

AppController _library() {
  final c = AppController(storage: _Storage());
  addTearDown(c.dispose);
  c.deleteEmptyCategories(c.categories.map((cat) => cat.name).toSet());
  for (var i = 1; i <= 22; i++) {
    c.addCategory(
      SnippetCategory(
        name: i == 10 ? '角色' : '分类$i',
        target: i == 10 ? SnippetTarget.character : SnippetTarget.positive,
        subgroups: i == 10 ? List.generate(20, (n) => '子组${n + 1}') : const [],
      ),
    );
  }
  c.deleteCategory('角色词');
  c.reorderCategories(8, 1);
  for (final (name, group) in [
    ('Alice', '子组1'),
    ('Bob', '子组20'),
    ('Sky', null),
  ]) {
    c.upsertSnippet(
      Snippet(
        id: name,
        name: name,
        category: group == null ? '分类22' : '角色',
        subgroup: group,
        target: group == null
            ? SnippetTarget.positive
            : SnippetTarget.character,
        content: name.toLowerCase(),
      ),
    );
  }
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
  });

  testWidgets(
    'Studio keeps ordered shortcuts and searches hidden categories and subgroups',
    (tester) async {
      final phone = DesktopPlatform.isMobile;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = phone
          ? const Size(320, 740)
          : const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final c = _library();
      expect(c.categories, hasLength(22));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: SizedBox(
              width: phone ? 320 : 236,
              child: ListenableBuilder(
                listenable: c,
                builder: (_, _) => StudioLibraryPanel(controller: c),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Future<void> search(Finder open, String query, String label) async {
        await tap(open);
        final dialog = find.byType(Dialog);
        final field = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        await tester.enterText(field, query);
        await tester.pumpAndSettle();
        await tap(find.descendant(of: dialog, matching: find.text(label)));
        expect(dialog, findsNothing);
      }

      expect(
        tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .where({'全部', '角色', '分类8', '分类1'}.contains),
        ['全部', '角色', '分类8', '分类1'],
      );
      expect(find.text('分类22'), findsNothing);
      final more = find.byTooltip('搜索「角色」的全部 20 个子组');
      expect(more, findsNothing);
      await tap(find.text('角色'));
      for (final label in ['全部子组', '子组1', '子组2']) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      expect(more, findsOneWidget);
      expect(find.text('子组20'), findsNothing);

      // Inline expand/collapse is mobile-only; desktop uses the 2-pane menu.
      if (phone) {
        await tap(find.byKey(const ValueKey('expand-subgroups-inline')));
        expect(
          find.byKey(const ValueKey('collapse-subgroups-inline')),
          findsOneWidget,
        );
        await tap(find.byKey(const ValueKey('collapse-subgroups-inline')));
        expect(
          find.byKey(const ValueKey('expand-subgroups-inline')),
          findsOneWidget,
        );
      }

      await search(more, '20', '子组20');
      expect(find.text('Bob').hitTestable(), findsOneWidget);
      expect(find.text('Alice'), findsNothing);

      if (phone) {
        await tap(find.byKey(const ValueKey('expand-categories-inline')));
        expect(
          find.byKey(const ValueKey('collapse-categories-inline')),
          findsOneWidget,
        );
        await tap(find.byKey(const ValueKey('collapse-categories-inline')));
      }

      final quick = find.byTooltip('按分类快速筛选');
      await tap(find.byIcon(Icons.close_rounded));
      await tap(quick);
      final browserDialog = find.byType(Dialog);
      if (phone) {
        // Mobile keeps the collapsible accordion tree collapsed when > 6.
        expect(
          find.descendant(of: browserDialog, matching: find.text('子组1')),
          findsNothing,
        );
        expect(
          find.descendant(of: browserDialog, matching: find.text('子组20')),
          findsNothing,
        );
        await tap(find.byKey(const ValueKey('category-toggle-1')));
        expect(
          find.descendant(of: browserDialog, matching: find.text('子组1')),
          findsOneWidget,
        );
      } else {
        // Desktop renders a 2-pane cascading menu: left parents, right submenu.
        final rightPane = find.byKey(
          const ValueKey('category-browser-right-pane'),
        );
        expect(rightPane, findsOneWidget);
        expect(
          find.descendant(of: rightPane, matching: find.text('子组1')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: browserDialog, matching: find.text('分类8')),
          findsOneWidget,
        );
      }
      await tap(
        find.descendant(
          of: browserDialog,
          matching: find.byIcon(Icons.close_rounded),
        ),
      );

      await search(quick, '22', '分类22');
      expect(more, findsNothing);
      expect(find.text('Sky').hitTestable(), findsOneWidget);
      expect(find.text('Bob'), findsNothing);
      await search(quick, '子组20', '角色 / 子组20');
      expect(find.text('Bob').hitTestable(), findsOneWidget);
      expect(find.text('Alice'), findsNothing);
      expect(find.text('Sky'), findsNothing);
      expect(find.byTooltip('管理分类与子分组').hitTestable(), findsOneWidget);

      c.toggleLanguage();
      await tester.pumpAndSettle();
      final moreEn = find.byTooltip('Search all 20 subgroups in 角色');
      expect(moreEn, findsOneWidget);
      expect(find.text('角色 / 子组20').hitTestable(), findsOneWidget);
      await search(moreEn, '1', '子组1');
      expect(find.text('Alice').hitTestable(), findsOneWidget);
      expect(find.text('Bob'), findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
