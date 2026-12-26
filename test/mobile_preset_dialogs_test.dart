import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/shared/widgets/preset_categories.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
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
    'mobile keyboard, long category list and nested new category dialog',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final c = AppController(storage: _Storage())..setLibraryTabIndex(2);
      addTearDown(c.dispose);
      for (var i = 0; i < 24; i++) {
        c.upsertPreset(
          Preset(
            id: '$i',
            name: 'Image $i',
            group: 'Group ${i.toString().padLeft(2, '0')}',
          ),
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSaveStudioPresetDialog(context, c),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      Future<void> keyboard(double bottom) async {
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Future<void> tap(Finder f) async {
        expect(f.hitTestable(), findsOneWidget);
        expect(
          tester.getCenter(f.hitTestable()).dy,
          lessThan(
            tester.view.physicalSize.height - tester.view.viewInsets.bottom,
          ),
        );
        await tester.tap(f.hitTestable());
        await tester.pumpAndSettle();
      }

      final picker = find.byTooltip('选择预设分类');
      await tap(find.text('open'));
      await keyboard(300);
      await tester.enterText(find.byType(TextField).first, 'Test image');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      await tap(picker);
      expect(tester.testTextInput.isVisible, isFalse);
      await keyboard(0);
      await tester.dragUntilVisible(
        find.text('Group 23'),
        find.byType(SingleChildScrollView).last,
        const Offset(0, -210),
      );
      await tester.pumpAndSettle();
      await tap(find.text('Group 23'));
      final group = find.descendant(
        of: find.byType(PresetCategoryField),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(group).controller!.text, 'Group 23');
      await tap(picker);
      await tap(find.text('新建分类'));
      await keyboard(300);
      await tester.enterText(find.byType(TextField).last, 'My new category');
      await tester.pumpAndSettle();
      await tap(find.text('确定'));
      await keyboard(0);
      expect(
        tester.widget<TextField>(group).controller!.text,
        'My new category',
      );
      await tap(find.text('保存'));
      expect(
        c.filterPresets(category: 'My new category').single.name,
        'Test image',
      );
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
