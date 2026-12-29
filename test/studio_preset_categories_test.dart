import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart'
    show FontLoader, MethodChannel, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';
import 'package:novel_ai_desktop/features/studio/studio_page.dart';
import 'package:novel_ai_desktop/shared/widgets/preset_categories.dart';
import 'package:path/path.dart' as p;

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

Future<AppController> _open(
  WidgetTester tester, {
  double width = 320,
  AppLanguage language = AppLanguage.zh,
  bool mobileApp = false,
}) async {
  tester.view.physicalSize = Size(width, mobileApp ? 568 : 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = AppController(storage: _Storage())..setLanguage(language);
  addTearDown(c.dispose);
  for (final preset in const [
    Preset(
      id: 'a',
      name: 'Beach',
      group: 'Places',
      prompt: 'sky',
      pinned: true,
    ),
    Preset(id: 'b', name: 'Forest', group: 'Places', prompt: 'trees'),
    Preset(id: 'c', name: 'Clouds', group: 'Weather', prompt: 'sky'),
    Preset(id: 'd', name: 'Study', prompt: 'sketch'),
  ]) {
    c.upsertPreset(preset);
  }
  if (mobileApp) {
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(NovelAiDesktopApp(controller: c));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('词库 · 预设'));
    await _tap(tester, find.text('预设'));
    return c;
  }
  c.setLibraryTabIndex(2);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => StudioLibraryPanel(controller: c),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _filter(WidgetTester tester, String label) async {
  await _tap(tester, find.byType(PresetCategoryFilter));
  await _tap(
    tester,
    find.descendant(of: find.byType(Dialog), matching: find.text(label)),
  );
}

Finder get _categoryField => find.descendant(
  of: find.byType(PresetCategoryField),
  matching: find.byType(TextField),
);

Finder get _subgroupField => find.descendant(
  of: find.byType(PresetSubgroupField),
  matching: find.byType(TextField),
);

Future<void> _searchOnPhone(WidgetTester tester) async {
  final search = find.descendant(
    of: find.byType(StudioLibraryPanel),
    matching: find.byType(TextField),
  );
  await tester.enterText(search, 'sky');
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  await tester.pumpAndSettle();
  expect(tester.testTextInput.isVisible, isTrue);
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
  const desktop = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
  });
  const mobile = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  for (final phone in [false, true]) {
    testWidgets(
      'Studio filters direct presets, inherits the subcategory and resets it on parent change (mobile: $phone)',
      (tester) async {
        final c = await _open(tester, mobileApp: phone);
        c.upsertPreset(
          const Preset(
            id: 'e',
            name: 'Pier',
            group: 'Places',
            subgroup: 'Harbor',
          ),
        );
        await tester.pumpAndSettle();
        await _filter(tester, '直属预设');
        expect(find.text('Beach'), findsOneWidget);
        expect(find.text('Pier'), findsNothing);
        await _filter(tester, 'Harbor');
        expect(c.studioPresetCategory, 'Places');
        expect(c.studioPresetSubgroup, 'Harbor');
        expect(find.text('Beach'), findsNothing);
        expect(find.text('Pier'), findsOneWidget);
        await _tap(tester, find.byTooltip('保存当前为预设'));
        expect(
          tester.widget<TextField>(_categoryField).controller!.text,
          'Places',
        );
        expect(
          tester.widget<TextField>(_subgroupField).controller!.text,
          'Harbor',
        );
        final name = find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .first;
        await tester.enterText(name, 'Rainy pier');
        await tester.pumpAndSettle();
        await _tap(tester, find.byTooltip('选择预设分类'));
        await _tap(tester, find.text('Weather'));
        expect(
          tester.widget<TextField>(_subgroupField).controller!.text,
          isEmpty,
        );
        await tester.enterText(_subgroupField, '  Rain  ');
        await tester.pumpAndSettle();
        await _tap(tester, find.text('保存'));
        expect(c.studioPresetCategory, 'Weather');
        expect(c.studioPresetSubgroup, 'Rain');
        expect(
          c.filterPresets(category: 'Weather', subgroup: 'Rain').single.name,
          'Rainy pier',
        );
        expect(tester.takeException(), isNull);
      },
      variant: phone ? mobile : desktop,
    );
  }

  testWidgets(
    'Mobile studio searches, filters and applies with the keyboard open',
    (tester) async {
      final c = await _open(tester, mobileApp: true);
      await _searchOnPhone(tester);
      await _tap(tester, find.byType(PresetCategoryFilter));
      expect(tester.testTextInput.isVisible, isFalse);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Places'));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('Clouds'), findsNothing);
      expect(find.text('Forest'), findsNothing);
      await _searchOnPhone(tester);
      await _tap(tester, find.text('Beach'));
      expect(tester.testTextInput.isVisible, isFalse);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(c.config.prompt, contains('sky'));
      await _tap(tester, find.text('去创作台'));
      expect(find.text('立即生图').hitTestable(), findsOneWidget);
      await _tap(tester, find.text('词库 · 预设'));
      expect(c.studioPresetCategory, 'Places');
      expect(find.text('Clouds'), findsNothing);
      await _searchOnPhone(tester);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('词块').hitTestable(), findsOneWidget);
      expect(find.text('Beach').hitTestable(), findsOneWidget);
    },
    variant: mobile,
  );

  testWidgets(
    'landscape phone keeps preset controls reachable with a keyboard',
    (tester) async {
      final c = await _open(tester, mobileApp: true);
      tester.view.physicalSize = const Size(740, 360);
      await tester.pumpAndSettle();
      Future<void> search() async {
        final field = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.hintText?.startsWith('搜索预设') == true,
        );
        await tester.enterText(field, 'sky');
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await tester.pumpAndSettle();
        expect(field.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      await search();
      expect(find.byType(PresetCategoryFilter).hitTestable(), findsOneWidget);
      expect(find.text('Beach').hitTestable(), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      c.openLibraryManager(tab: 1);
      await tester.pumpAndSettle();
      await search();
    },
    variant: mobile,
  );

  testWidgets(
    'Mobile studio saves a preset to a selected category from search',
    (tester) async {
      final c = await _open(tester, mobileApp: true);
      await _filter(tester, 'Places');
      await _searchOnPhone(tester);
      await _tap(tester, find.byTooltip('保存当前为预设'));
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(_categoryField).controller!.text,
        'Places',
      );
      await tester.enterText(fields.first, 'Evening');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('选择预设分类'));
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('选择预设分类'));
      expect(tester.testTextInput.isVisible, isFalse);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Weather'));
      await _tap(tester, find.text('保存'));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(c.studioPresetCategory, 'Weather');
      expect(
        c.presets.singleWhere((p) => p.name == 'Evening').group,
        'Weather',
      );
      expect(find.text('Evening').hitTestable(), findsOneWidget);
      expect(find.text('Beach'), findsNothing);
    },
    variant: mobile,
  );

  testWidgets(
    'Category and search combine without losing pinned order or menu actions',
    (tester) async {
      final c = await _open(tester);
      expect(find.byTooltip('筛选预设分类'), findsOneWidget);
      await _filter(tester, 'Places');
      expect(
        find.descendant(
          of: find.byType(PresetCategoryFilter),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(find.text('Clouds'), findsNothing);
      expect(find.text('Study'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Beach')).dy,
        lessThan(tester.getTopLeft(find.text('Forest')).dy),
      );
      await tester.enterText(find.byType(TextField), 'SKY');
      await tester.pumpAndSettle();
      expect(find.text('Beach'), findsOneWidget);
      expect(find.text('Forest'), findsNothing);
      await _tap(tester, find.byTooltip('更多套用方式'));
      await _tap(tester, find.text('仅套用提示词与负面词'));
      expect(c.config.prompt, contains('sky'));
      await _filter(tester, '全部分类');
      expect(find.text('Clouds'), findsOneWidget);
      expect(find.text('Forest'), findsNothing);
      await _filter(tester, '未分类');
      expect(find.text('没有匹配的预设'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.text('Study'), findsOneWidget);
      expect(find.text('Beach'), findsNothing);
    },
    variant: desktop,
  );

  testWidgets(
    'prompt dock and preset panel share the active category when saving',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(storage: _Storage())..setLibraryTabIndex(2);
      addTearDown(c.dispose);
      c.upsertPreset(const Preset(id: 'a', name: 'Beach', group: 'Places'));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => StudioPage(controller: c),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _filter(tester, 'Places');
      await _tap(tester, find.text('存为预设'));
      final group = find.descendant(
        of: find.byType(PresetCategoryField),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(group).controller!.text, 'Places');
      await tester.enterText(group, 'Sky');
      await _tap(tester, find.text('保存'));
      expect(c.filterPresets(category: 'Sky').single.name, c.activePresetName);
      expect(c.studioPresetCategory, 'Sky');
      expect(find.text('Beach'), findsNothing);
      expect(find.text(c.activePresetName), findsOneWidget);
    },
    variant: desktop,
  );

  testWidgets(
    'Saving defaults to the active category and reveals a newly typed one',
    (tester) async {
      final c = await _open(tester);
      await _filter(tester, 'Weather');
      await tester.enterText(find.byType(TextField), 'Clouds');
      await _tap(tester, find.byTooltip('保存当前为预设'));
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(_categoryField).controller!.text,
        'Weather',
      );
      await tester.enterText(fields.first, 'Evening');
      await tester.enterText(_categoryField, '  Night  ');
      await _tap(tester, find.text('保存'));
      expect(c.presets.singleWhere((p) => p.name == 'Evening').group, 'Night');
      expect(find.text('Evening'), findsOneWidget);
      expect(find.text('Beach'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await _tap(tester, find.byTooltip('更多套用方式'));
      await _tap(tester, find.text('删除预设'));
      expect(c.presetCategories, isNot(contains('Night')));
      expect(find.text('Beach'), findsOneWidget);
      await _tap(tester, find.text('撤销'));
      expect(c.presetCategories, contains('Night'));
    },
    variant: desktop,
  );

  testWidgets('New category stays a draft until the user saves the preset', (
    tester,
  ) async {
    final c = await _open(tester);
    await _tap(tester, find.byTooltip('保存当前为预设'));
    await _tap(tester, find.byTooltip('选择预设分类'));
    await _tap(tester, find.text('新建分类'));
    final name = find.descendant(
      of: find.byType(AlertDialog).last,
      matching: find.byType(TextField),
    );
    await tester.enterText(name, '  Seasons ');
    await tester.pump();
    await _tap(tester, find.text('确定'));
    final group = find.descendant(
      of: find.byType(PresetCategoryField),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(group).controller!.text, 'Seasons');
    await _tap(tester, find.text('取消'));
    expect(c.presetCategories, isNot(contains('Seasons')));
    expect(c.presets, hasLength(4));
  }, variant: desktop);

  testWidgets('Saving lets users pick a category without typing its name', (
    tester,
  ) async {
    final c = await _open(tester);
    await _filter(tester, '未分类');
    await _tap(tester, find.byTooltip('保存当前为预设'));
    await _tap(tester, find.byTooltip('选择预设分类'));
    await _tap(tester, find.text('Places'));
    await _tap(tester, find.text('保存'));
    expect(
      c.presets.singleWhere((p) => p.name == c.activePresetName).group,
      'Places',
    );
    expect(find.text('Beach'), findsOneWidget);
    expect(find.text('Study'), findsNothing);
  }, variant: desktop);

  testWidgets('PNG import inherits the current category and reads its prompt', (
    tester,
  ) async {
    final c = await _open(tester);
    await _filter(tester, 'Places');
    final dir = Directory.systemTemp.createTempSync('preset_png_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File(p.join(dir.path, 'Island.PNG'));
    final description = [...'Description'.codeUnits, 0, ...'island'.codeUnits];
    file.writeAsBytesSync([
      137, 80, 78, 71, 13, 10, 26, 10,
      0, 0, 0, description.length,
      ...'tEXt'.codeUnits, ...description,
      0, 0, 0, 0, // The metadata reader ignores the CRC.
    ]);
    const channel = MethodChannel('plugins.flutter.io/file_selector');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openFile');
      return [file.path];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.runAsync(() async {
      final imported = Completer<void>();
      void onImport() {
        if (!imported.isCompleted && c.presets.any((p) => p.name == 'Island')) {
          imported.complete();
        }
      }

      c.addListener(onImport);
      try {
        await tester.tap(find.byTooltip('从 PNG 读图建预设'));
        await imported.future.timeout(const Duration(seconds: 5));
      } finally {
        c.removeListener(onImport);
      }
    });
    await tester.pumpAndSettle();
    final imported = c.presets.singleWhere((p) => p.name == 'Island');
    expect(imported.group, 'Places');
    expect(imported.combinedPositive, contains('island'));
    expect(find.text('Island'), findsOneWidget);
  }, variant: desktop);

  testWidgets(
    'English preset cards fit a narrow dock and reset after category removal',
    (tester) async {
      final c = await _open(tester, width: 236, language: AppLanguage.en);
      final group = 'Long category name ' * 6;
      c.upsertPreset(Preset(id: 'e', name: 'Studio', group: group));
      await tester.pumpAndSettle();
      expect(find.text(group.trim()), findsWidgets);
      await _filter(tester, group.trim());
      expect(find.text('Beach'), findsNothing);
      c.deletePreset('e');
      await tester.pumpAndSettle();
      expect(find.text('Beach'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: desktop,
  );
}
