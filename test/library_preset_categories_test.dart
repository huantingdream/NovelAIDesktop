import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart'
    show FontLoader, MethodChannel, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/library/library_manager_page.dart';
import 'package:novel_ai_desktop/shared/widgets/preset_categories.dart';
import 'package:path/path.dart' as p;

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});
const _mobile = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

Future<AppController> _open(
  WidgetTester tester, {
  double width = 1360,
  bool phone = false,
}) async {
  tester.view.physicalSize = Size(width, 840);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = AppController(storage: _Storage())..setManagerTabIndex(1);
  addTearDown(c.dispose);
  for (final preset in const [
    Preset(
      id: 'a',
      name: 'Island',
      group: 'Scenes',
      prompt: 'Blue sky',
      pinned: true,
    ),
    Preset(id: 'b', name: 'Beach', group: 'Scenes', prompt: 'Blue sea'),
    Preset(id: 'c', name: 'Forest', group: 'Places', prompt: 'Blue sky'),
    Preset(id: 'd', name: 'Study', prompt: 'sketch'),
  ]) {
    c.upsertPreset(preset);
  }
  if (phone) {
    c.selectDestination(AppDestination.library);
    await tester.pumpWidget(NovelAiDesktopApp(controller: c));
    await tester.pumpAndSettle();
    return c;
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

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);
Finder get _search => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText?.startsWith('搜索预设') == true,
);

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _filter(WidgetTester tester, String label) async {
  await _tap(tester, find.byType(PresetCategoryFilter));
  await _tap(tester, find.text(label));
}

Future<void> _keyboard(WidgetTester tester, bool visible) async {
  tester.view.viewInsets = FakeViewPadding(bottom: visible ? 320 : 0);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _reach(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await _tap(tester, target);
}

String _value(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

Preset _preset(AppController c, String id) =>
    c.presets.singleWhere((p) => p.id == id);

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
    'phone keyboard leaves search results reachable and loses focus on pane switches',
    (tester) async {
      final c = await _open(tester, width: 320, phone: true);
      tester.view.physicalSize = const Size(320, 568);
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.enterText(_search, 'sea');
      await _keyboard(tester, true);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -260),
      );
      await tester.pumpAndSettle();
      await _reach(tester, find.byKey(const ValueKey('b')));
      expect(_field('预设名称'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      await _keyboard(tester, false);
      expect(_value(tester, '预设名称'), 'Beach');
      await tester.enterText(_field('预设分类'), 'Phone category');
      await _keyboard(tester, true);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.ensureVisible(_field('预设分类'));
      await tester.pumpAndSettle();
      expect(_field('预设分类').hitTestable(), findsOneWidget);
      await _tap(tester, find.text('预设列表'));
      expect(tester.testTextInput.isVisible, isFalse);
      await _keyboard(tester, false);
      await _tap(tester, find.text('编辑预设'));
      expect(_value(tester, '预设分类'), 'Phone category');
      await tester.enterText(_field('预设名称'), 'Edited');
      await _keyboard(tester, true);
      await _tap(tester, find.text('保存修改 *'));
      await _keyboard(tester, false);
      expect(_preset(c, 'b').group, 'Phone category');
      expect(_preset(c, 'b').name, 'Edited');
    },
    variant: _mobile,
  );

  testWidgets(
    'phone touch selection can move filtered presets while the keyboard is open',
    (tester) async {
      final c = await _open(tester, width: 320, phone: true);
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await _filter(tester, 'Scenes');
      await tester.enterText(_search, 'Blue');
      await _keyboard(tester, true);
      await _reach(tester, find.text('批量归类'));
      await _reach(tester, find.text('全选当前'));
      await _reach(tester, find.text('移至分类 (2)'));
      await _keyboard(tester, false);
      final field = _field('预设分类').hitTestable();
      await tester.enterText(field, 'Phone');
      await _keyboard(tester, true);
      await _reach(tester, find.text('移动'));
      await _keyboard(tester, false);
      expect(_preset(c, 'a').group, 'Phone');
      expect(_preset(c, 'b').group, 'Phone');
      expect(_preset(c, 'c').group, 'Places');
    },
    variant: _mobile,
  );

  testWidgets(
    'category, starred and search filters compose and limit bulk selection',
    (tester) async {
      final c = await _open(tester);
      await _filter(tester, 'Scenes');
      await tester.enterText(_search, 'BLUE');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('仅看星标'));
      expect(find.byKey(const ValueKey('a')), findsOneWidget);
      expect(find.byKey(const ValueKey('b')), findsNothing);
      expect(find.byKey(const ValueKey('c')), findsNothing);
      await _tap(tester, find.text('批量归类'));
      await _tap(tester, find.text('全选当前'));
      expect(find.text('移至分类 (1)'), findsOneWidget);
      await _tap(tester, find.text('仅看星标'));
      expect(find.text('移至分类 (0)'), findsOneWidget);
      await _tap(tester, find.text('全选当前'));
      await _tap(tester, find.text('移至分类 (2)'));
      await _tap(tester, find.text('取消'));
      expect(c.presetCategories, ['Places', 'Scenes']);
      await _tap(tester, find.text('移至分类 (2)'));
      await tester.enterText(_field('预设分类').hitTestable(), '  Ocean  ');
      await _tap(tester, find.text('移动'));
      expect(c.presetCategories, ['Ocean', 'Places']);
      expect(_preset(c, 'a').group, 'Ocean');
      expect(_preset(c, 'b').group, 'Ocean');
      expect(_preset(c, 'c').group, 'Places');
      expect(
        tester
            .widget<PresetCategoryFilter>(find.byType(PresetCategoryFilter))
            .value,
        'Ocean',
      );
      await _tap(tester, find.byTooltip('清空搜索'));
      await _filter(tester, '未分类');
      expect(find.byKey(const ValueKey('d')), findsOneWidget);
      expect(find.byKey(const ValueKey('a')), findsNothing);
      expect(find.byTooltip('删除分类'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'rename and removal preserve unsaved edits and never restore the former category',
    (tester) async {
      final c = await _open(tester);
      await _filter(tester, 'Scenes');
      await tester.enterText(_field('预设名称'), 'Island edited');
      await _tap(tester, find.byTooltip('重命名分类'));
      await tester.enterText(_field('分类名称'), 'Places');
      await tester.pumpAndSettle();
      expect(find.text('分类名称已存在'), findsOneWidget);
      await tester.enterText(_field('分类名称'), 'Nature');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('保存'));
      expect(_value(tester, '预设分类'), 'Nature');
      expect(_value(tester, '预设名称'), 'Island edited');
      await _tap(tester, find.byTooltip('删除分类'));
      await _tap(tester, find.text('取消'));
      expect(_preset(c, 'a').group, 'Nature');
      await _tap(tester, find.byTooltip('删除分类'));
      await _tap(tester, find.text('删除分类'));
      expect(_value(tester, '预设分类'), isEmpty);
      await _tap(tester, find.text('保存修改 *'));
      expect(_preset(c, 'a').name, 'Island edited');
      expect(_preset(c, 'a').pinned, isTrue);
      expect(_preset(c, 'a').group, isNull);
      expect(_preset(c, 'b').group, isNull);
      expect(c.presets, hasLength(4));
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'single move targets the selected id after a reorder and keeps the draft',
    (tester) async {
      final c = await _open(tester);
      await _tap(tester, find.byKey(const ValueKey('b')));
      await tester.enterText(_field('预设名称'), 'Updated beach');
      await _tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('b')),
          matching: find.byTooltip('预设操作'),
        ),
      );
      c.upsertPreset(const Preset(id: 'other', name: 'Beach', pinned: true));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('移至分类'));
      await _tap(tester, find.byTooltip('选择预设分类'));
      await _tap(tester, find.text('Places'));
      await _tap(tester, find.text('移动'));
      expect(_value(tester, '预设分类'), 'Places');
      await _tap(tester, find.text('保存修改 *'));
      expect(_preset(c, 'b').group, 'Places');
      expect(_preset(c, 'b').name, 'Updated beach');
      expect(_preset(c, 'other').group, isNull);
      expect(_preset(c, 'a').group, 'Scenes');
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'saving across filters clears selections and respects concurrent changes',
    (tester) async {
      final c = await _open(tester);
      await _filter(tester, 'Scenes');
      await tester.enterText(_field('预设分类'), 'Archive');
      await _filter(tester, 'Places');
      await _tap(tester, find.text('批量归类'));
      await _tap(tester, find.text('全选当前'));
      expect(find.text('移至分类 (1)'), findsOneWidget);
      c.upsertPreset(
        _preset(c, 'a').copyWith(name: 'Renamed', prompt: 'New sky', steps: 34),
      );
      await tester.pumpAndSettle();
      expect(_value(tester, '预设名称'), 'Renamed');
      expect(_value(tester, '预设分类'), 'Archive');
      await _tap(tester, find.text('保存修改 *'));
      final a = _preset(c, 'a');
      expect(a.name, 'Renamed');
      expect(a.prompt, 'New sky');
      expect(a.steps, 34);
      expect(a.group, 'Archive');
      await _tap(tester, find.text('批量归类'));
      expect(find.text('移至分类 (0)'), findsOneWidget);
      expect(_preset(c, 'c').group, 'Places');
    },
    variant: _desktop,
  );

  testWidgets('switching to a filtered preset protects unsaved edits', (
    tester,
  ) async {
    final c = await _open(tester);
    await tester.enterText(_field('预设名称'), 'Draft title');
    await _filter(tester, 'Places');
    await _tap(tester, find.text('Forest'));
    await _tap(tester, find.text('继续编辑'));
    expect(_value(tester, '预设名称'), 'Draft title');
    await _tap(tester, find.text('Forest'));
    await _tap(tester, find.text('放弃修改'));
    expect(_value(tester, '预设名称'), 'Forest');
    expect(_preset(c, 'a').name, 'Island');
    await _tap(tester, find.text('新建空白预设'));
    await tester.enterText(_field('预设名称'), 'Another draft');
    await _tap(tester, find.text('新建空白预设'));
    await _tap(tester, find.text('放弃修改'));
    expect(_value(tester, '预设名称'), isEmpty);
    expect(_value(tester, '预设分类'), 'Places');
  }, variant: _desktop);

  testWidgets(
    'a narrow editor keeps a draft, creates a category and reveals the saved id',
    (tester) async {
      final c = await _open(tester, width: 320);
      await _filter(tester, 'Scenes');
      await _tap(tester, find.text('仅看星标'));
      await tester.enterText(_search, 'Island');
      await _tap(tester, find.text('新建空白预设'));
      expect(_value(tester, '预设分类'), 'Scenes');
      await tester.enterText(_field('预设名称'), 'Beach');
      await _tap(tester, find.text('预设列表'));
      await _tap(tester, find.text('编辑预设'));
      expect(_value(tester, '预设名称'), 'Beach');
      final longName = ('Long category ' * 10).trim();
      await tester.enterText(_field('预设分类'), longName);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('保存修改 *'));
      final created = c.presets.singleWhere((p) => p.group == longName);
      expect(created.name, 'Beach');
      expect(created.id, isNot('b'));
      await _tap(tester, find.text('预设列表'));
      expect(find.byKey(ValueKey(created.id)), findsOneWidget);
      expect(find.byKey(const ValueKey('b')), findsNothing);
      c.setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Rename category'), findsOneWidget);
      c.deletePreset(created.id);
      await tester.pumpAndSettle();
      expect(find.text('All categories'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'editing only the category preserves imported generation settings and missing values',
    (tester) async {
      final c = await _open(tester);
      final original = c.upsertPreset(
        const Preset(
          id: 'imported',
          name: 'Imported',
          group: 'Legacy',
          model: 'external-model-v7',
          sampler: 'external-sampler',
          prompt: '  original prompt  ',
          customFileTemplate: '{seed}',
        ),
      );
      await tester.pumpAndSettle();
      await _filter(tester, 'Legacy');
      await tester.enterText(_field('预设分类'), 'Archive');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('保存修改 *'));
      final saved = _preset(c, original.id);
      expect(saved.group, 'Archive');
      expect(
        saved.toJson()..remove('updatedAt'),
        original.copyWith(group: 'Archive').toJson()..remove('updatedAt'),
      );
      expect(_value(tester, '预设分类'), 'Archive');
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'studio and PNG captures inherit the category despite active filters',
    (tester) async {
      final c = await _open(tester);
      await _filter(tester, 'Places');
      await _tap(tester, find.text('仅看星标'));
      await _tap(tester, find.text('抓取当前创作台'));
      expect(
        c.presets.singleWhere((p) => p.name == c.activePresetName).group,
        'Places',
      );
      final dir = Directory.systemTemp.createTempSync('preset_library_png_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(p.join(dir.path, 'Sunset.png'));
      final payload = [
        ...'Description'.codeUnits,
        0,
        ...'orange sky'.codeUnits,
      ];
      file.writeAsBytesSync([
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        0,
        0,
        0,
        payload.length,
        ...'tEXt'.codeUnits,
        ...payload,
        0,
        0,
        0,
        0,
      ]);
      const channel = MethodChannel('plugins.flutter.io/file_selector');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => [file.path]);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.runAsync(() async {
        final imported = Completer<void>();
        void loaded() {
          if (!imported.isCompleted &&
              c.presets.any((p) => p.name == 'Sunset')) {
            imported.complete();
          }
        }

        c.addListener(loaded);
        try {
          await tester.tap(find.text('从 PNG 建预设'));
          await imported.future.timeout(const Duration(seconds: 5));
        } finally {
          c.removeListener(loaded);
        }
      });
      await tester.pumpAndSettle();
      final result = c.presets.singleWhere((p) => p.name == 'Sunset');
      expect(result.group, 'Places');
      expect(result.combinedPositive, contains('orange sky'));
      expect(_value(tester, '预设名称'), result.name);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );
}
