import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/features/studio/prompt_blocks_editor.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';

class _Memory extends StorageService {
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

  for (final size in [
    const Size(1440, 900),
    const Size(1024, 680),
    const Size(960, 640),
  ]) {
    testWidgets(
      'Desktop inspector keeps the edited block and routes snippets at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final c = AppController(storage: _Memory());
        addTearDown(c.dispose);
        c.addPromptBlock(title: 'Scene', content: 'sunrise');
        c.upsertSnippet(
          const Snippet(
            id: 'light',
            name: 'Light',
            category: '画风',
            target: SnippetTarget.positive,
            content: 'soft light',
          ),
        );
        c.upsertSnippet(
          const Snippet(
            id: 'blur',
            name: 'Focus',
            category: '负面词',
            target: SnippetTarget.negative,
            content: 'blurry',
          ),
        );
        await tester.pumpWidget(NovelAiDesktopApp(controller: c));
        await tester.pumpAndSettle();

        Future<void> tap(Finder target) async {
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        Finder snippet(String title) => find.descendant(
          of: find.byType(StudioLibraryPanel),
          matching: find.text(title),
        );
        final prompts = find.byKey(const ValueKey('studio-prompts-tab'));
        final parameters = find.byKey(const ValueKey('studio-parameters-tab'));
        final generate = find.byType(StudioGenerateButton).hitTestable();
        final model = find.byType(DropdownButtonFormField<NaiModel>);
        final fields = find.descendant(
          of: find.byType(PromptBlocksEditor),
          matching: find.byType(TextField),
        );
        final canvas = tester.getRect(
          find.byKey(const ValueKey('empty-stage')),
        );
        final footer = tester.getRect(generate);
        expect(tester.getCenter(prompts).dx, greaterThan(canvas.right));
        expect(footer.left, greaterThan(canvas.right));
        expect(canvas.bottom, greaterThan(footer.top));
        expect(footer.bottom, greaterThan(size.height - 60));
        expect(find.text('正向提示词').hitTestable(), findsOneWidget);
        expect(model.hitTestable(), findsNothing);
        await tap(find.text('Scene'));
        await tester.enterText(fields.last, 'sunset');
        await tester.pumpAndSettle();
        await tap(parameters);
        expect(model.hitTestable(), findsOneWidget);
        expect(fields.hitTestable(), findsNothing);
        expect(tester.getRect(generate), footer);
        await tap(prompts);
        expect(
          tester.widget<TextField>(fields.last).controller!.text,
          'sunset',
        );
        expect(tester.getRect(generate), footer);

        // The positive tab is already selected behind the parameter editor.
        await tap(parameters);
        await tap(snippet('Light'));
        expect(c.config.prompt, contains('sunset'));
        expect(c.config.prompt, contains('soft light'));
        expect(find.byType(PromptBlocksEditor), findsOneWidget);
        expect(model.hitTestable(), findsNothing);

        await tap(parameters);
        c.toggleParamsPane();
        await tester.pumpAndSettle();
        expect(prompts.hitTestable(), findsNothing);
        await tap(snippet('Focus'));
        expect(c.showParamsPane, isTrue);
        expect(c.config.negativePrompt, 'blurry');
        expect(
          find.widgetWithText(TextField, 'blurry').hitTestable(),
          findsOneWidget,
        );
        expect(tester.getRect(generate), footer);

        // Dropping onto the outer tab still respects the snippet's own target.
        await tap(parameters);
        final drag = await tester.startGesture(
          tester.getCenter(snippet('Light')),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(32, 0));
        await tester.pump();
        await drag.moveTo(tester.getCenter(prompts));
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
        expect(find.byType(PromptBlocksEditor).hitTestable(), findsOneWidget);
        expect(c.config.negativePrompt, 'blurry');
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );
  }
}
