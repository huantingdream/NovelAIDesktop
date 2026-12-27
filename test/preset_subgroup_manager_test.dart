import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/library/library_manager_page.dart';
import 'package:novel_ai_desktop/shared/widgets/preset_categories.dart';

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});
const _phone = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

class _Storage extends StorageService {
  AppPersistedState? last;
  @override
  Future<void> save(AppPersistedState state) async => last = state;
}

Future<AppController> _open(
  WidgetTester tester, {
  bool narrow = false,
  _Storage? storage,
}) async {
  tester.view.physicalSize = narrow
      ? const Size(320, 700)
      : const Size(1360, 910);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = AppController(storage: storage ?? _Storage())
    ..setManagerTabIndex(1);
  addTearDown(c.dispose);
  for (final p in const [
    Preset(
      id: 'a',
      name: 'Island',
      group: 'Scenes',
      subgroup: 'Sea',
      pinned: true,
      model: 'future-model',
      sampler: 'unknown-sampler',
      prompt: '  sky  ',
    ),
    Preset(id: 'b', name: 'Harbor', group: 'Scenes', subgroup: 'Sea'),
    Preset(id: 'c', name: 'Tower', group: 'Scenes', subgroup: 'City'),
    Preset(id: 'd', name: 'Grass', group: 'Scenes'),
    Preset(id: 'e', name: 'Blue', group: 'Styles', subgroup: 'Sea'),
  ]) {
    c.upsertPreset(p);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => LibraryManagerPage(controller: c),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Preset _get(AppController c, String id) =>
    c.presets.singleWhere((p) => p.id == id);

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);
String _value(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label).hitTestable()).controller!.text;

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _input(WidgetTester tester, String label, String value) async {
  await tester.enterText(_field(label).hitTestable(), value);
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, String label) async {
  await _tap(tester, find.byType(PresetCategoryFilter));
  // Both parents have a "Sea" subgroup. The first one belongs to Scenes.
  final items = find.descendant(
    of: find.byWidgetPredicate((w) => w is PopupMenuItem),
    matching: find.text(label),
  );
  await _tap(tester, items.first);
}

PresetCategoryFilter _filter(WidgetTester tester) =>
    tester.widget<PresetCategoryFilter>(find.byType(PresetCategoryFilter));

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
    'a local parent rename follows a typed destination and keeps existing children',
    (tester) async {
      final c = await _open(tester);
      await _select(tester, 'Scenes');
      await _input(tester, '预设子分类', 'Draft child');
      await _tap(tester, find.byTooltip('重命名分类'));
      await _input(tester, '分类名称', 'Nature');
      await _tap(tester, find.text('保存'));
      expect(_value(tester, '预设分类'), 'Nature');
      expect(_value(tester, '预设子分类'), 'Draft child');
      expect(_get(c, 'a').subgroup, 'Sea');
      await _tap(tester, find.text('保存修改 *'));
      expect(_get(c, 'a').group, 'Nature');
      expect(_get(c, 'a').subgroup, 'Draft child');
      expect(_get(c, 'b').subgroup, 'Sea');
      expect(_get(c, 'c').subgroup, 'City');
      expect(c.presetCategories, ['Nature', 'Styles']);
      await _select(tester, '直属预设');
      expect(_filter(tester).subgroup, '');
      expect(find.byTooltip('删除分类'), findsNothing);
      c.movePresetsToCategory(['d'], 'Nature', subgroup: 'City');
      await tester.pumpAndSettle();
      expect(_filter(tester).value, 'Nature');
      expect(_filter(tester).subgroup, isNull);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'discarding a recovered draft opens a restored preset with its original fields',
    (tester) async {
      final c = await _open(tester);
      await _input(tester, '预设子分类', 'Unsaved');
      final removed = c.deletePreset('a')!;
      await tester.pumpAndSettle();
      c.restorePreset(removed);
      await tester.pumpAndSettle();
      expect(_value(tester, '预设子分类'), 'Unsaved');
      await _tap(tester, find.byKey(const ValueKey('a')));
      await _tap(tester, find.text('放弃修改'));
      expect(_value(tester, '预设子分类'), 'Sea');
      expect(find.text('另存为新预设'), findsNothing);
      expect(find.text('保存修改 *'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'renaming and deleting a child is scoped to its parent and preserves an edited preset',
    (tester) async {
      final c = await _open(tester);
      await _select(tester, 'Sea');
      expect(_filter(tester).value, 'Scenes');
      expect(_filter(tester).subgroup, 'Sea');
      expect(find.byTooltip('Scenes / Sea'), findsNWidgets(2));
      expect(find.byKey(const ValueKey('e')), findsNothing);
      await _input(tester, '预设名称', 'Edited island');
      await _tap(tester, find.byTooltip('重命名子分类'));
      await _input(tester, '子分类名称', 'City');
      expect(find.text('子分类名称已存在'), findsOneWidget);
      await _input(tester, '子分类名称', '  Coast / west  ');
      await _tap(tester, find.text('保存'));
      expect(_filter(tester).subgroup, 'Coast / west');
      expect(_value(tester, '预设子分类'), 'Coast / west');
      expect(_get(c, 'b').subgroup, 'Coast / west');
      expect(_get(c, 'e').subgroup, 'Sea');
      await _tap(tester, find.byTooltip('删除子分类'));
      await _tap(tester, find.text('取消'));
      expect(_get(c, 'a').subgroup, 'Coast / west');
      await _tap(tester, find.byTooltip('删除子分类'));
      await _tap(tester, find.text('删除子分类'));
      expect(_filter(tester).subgroup, '');
      expect(find.byTooltip('删除分类'), findsNothing);
      expect(find.byTooltip('删除子分类'), findsNothing);
      expect(find.byKey(const ValueKey('c')), findsNothing);
      expect(_value(tester, '预设分类'), 'Scenes');
      expect(_value(tester, '预设子分类'), isEmpty);
      expect(_value(tester, '预设名称'), 'Edited island');
      await _tap(tester, find.text('保存修改 *'));
      expect(_get(c, 'a').name, 'Edited island');
      expect(_get(c, 'a').pinned, isTrue);
      expect(_get(c, 'a').subgroup, isNull);
      expect(_get(c, 'b').subgroup, isNull);
      expect(_get(c, 'c').subgroup, 'City');
      expect(c.presets, hasLength(5));
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'moving all visible presets to a sibling keeps other groups and the active edit intact',
    (tester) async {
      final c = await _open(tester);
      c.setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      await _select(tester, 'Sea');
      await _input(tester, 'Preset Name', 'New island');
      await _tap(tester, find.text('Organize'));
      await _tap(tester, find.text('Select all'));
      await _tap(tester, find.text('Move (2)'));
      expect(_value(tester, 'Category'), 'Scenes');
      expect(_value(tester, 'Subcategory'), 'Sea');
      await _tap(tester, find.byTooltip('Choose preset subcategory'));
      await _tap(tester, find.text('City'));
      await _tap(tester, find.text('Move'));
      expect(_filter(tester).subgroup, 'City');
      expect(_value(tester, 'Subcategory'), 'City');
      expect(_value(tester, 'Preset Name'), 'New island');
      expect(_get(c, 'b').subgroup, 'City');
      expect(_get(c, 'd').subgroup, isNull);
      expect(_get(c, 'e').subgroup, 'Sea');
      await _tap(tester, find.text('Save *'));
      expect(_get(c, 'a').name, 'New island');
      expect(_get(c, 'a').subgroup, 'City');
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'concurrent changes never mix a typed path with a synced path or resurrect a deleted ID',
    (tester) async {
      final storage = _Storage();
      final c = await _open(tester, storage: storage);
      await _select(tester, 'Sea');
      await _input(tester, '预设子分类', 'New child');
      c.upsertPreset(
        _get(c, 'a').copyWith(
          name: 'Updated',
          group: 'Remote',
          subgroup: 'New group',
          seed: 42,
        ),
      );
      await tester.pumpAndSettle();
      expect(_value(tester, '预设名称'), 'Updated');
      expect(_value(tester, '预设分类'), 'Scenes');
      expect(_value(tester, '预设子分类'), 'New child');
      await _input(tester, '预设名称', 'Revised');
      c.deletePreset('a');
      await tester.pumpAndSettle();
      expect(_value(tester, '预设名称'), 'Revised');
      expect(_value(tester, '预设分类'), 'Scenes');
      expect(_value(tester, '预设子分类'), 'New child');
      await _tap(tester, find.text('Harbor'));
      await _tap(tester, find.text('继续编辑'));
      await _tap(tester, find.text('另存为新预设'));
      final copy = c.presets.singleWhere((p) => p.name == 'Revised');
      expect(copy.id, isNot('a'));
      expect(copy.group, 'Scenes');
      expect(copy.subgroup, 'New child');
      expect(copy.prompt, '  sky  ');
      expect(copy.sampler, 'unknown-sampler');
      expect(copy.model, 'future-model');
      expect(copy.width, isNull);
      expect(copy.seed, 42);
      expect(c.presets.any((p) => p.id == 'a'), isFalse);
      expect(storage.last!.deletedPresetIds, contains('a'));
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'deleting an edited preset asks before discarding from both menus',
    (tester) async {
      final c = await _open(tester);
      await _input(tester, '预设子分类', 'Draft child');
      await _tap(tester, find.byTooltip('删除预设'));
      await _tap(tester, find.text('继续编辑'));
      expect(_value(tester, '预设子分类'), 'Draft child');
      expect(_get(c, 'a').subgroup, 'Sea');
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('a')),
          matching: find.byTooltip('预设操作'),
        ),
      );
      await _tap(tester, find.text('删除预设'));
      await _tap(tester, find.text('放弃修改'));
      expect(c.presets.any((p) => p.id == 'a'), isFalse);
      expect(find.text('另存为新预设'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'narrow layout carries subgroups through studio capture and a new draft',
    (tester) async {
      final c = await _open(tester, narrow: true);
      await _select(tester, 'Sea');
      await _tap(tester, find.text('抓取当前创作台'));
      final capture = c.presets.singleWhere(
        (p) => p.name == c.activePresetName,
      );
      expect(capture.group, 'Scenes');
      expect(capture.subgroup, 'Sea');
      await _tap(tester, find.text('新建空白预设'));
      expect(_value(tester, '预设子分类'), 'Sea');
      await _input(tester, '预设名称', 'New preset');
      await _tap(tester, find.text('预设列表'));
      await _select(tester, 'City');
      await _tap(tester, find.text('编辑预设'));
      expect(_value(tester, '预设子分类'), 'Sea');
      await _input(tester, '预设分类', 'Styles');
      expect(_value(tester, '预设子分类'), isEmpty);
      await _input(tester, '预设子分类', 'Long subcategory ' * 10);
      await _tap(tester, find.text('保存修改 *'));
      await _tap(tester, find.text('预设列表'));
      expect(_filter(tester).value, 'Styles');
      expect(_filter(tester).subgroup, ('Long subcategory ' * 10).trim());
      c.setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Rename subcategory'), findsOneWidget);
      expect(find.byTooltip('Delete subcategory'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _phone,
  );
}
