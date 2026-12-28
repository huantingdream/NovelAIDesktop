import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/features/studio/character_prompts_panel.dart';
import 'package:novel_ai_desktop/features/studio/prompt_blocks_editor.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';
import 'package:novel_ai_desktop/shared/widgets/prompt_syntax_bar.dart';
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

  testWidgets(
    'A mixed bundle opens only its two destinations, even on a folded role header',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(storage: _Memory());
      addTearDown(c.dispose);
      c.setUseBlocksMode(false);
      c.upsertSnippet(
        const Snippet(
          id: 'sky',
          name: 'Sky',
          category: '画风',
          content: 'clear sky',
          target: SnippetTarget.positive,
        ),
      );
      c.upsertSnippet(
        const Snippet(
          id: 'clouds',
          parentId: 'sky',
          name: 'Clouds',
          category: '画风',
          content: 'clouds',
          target: SnippetTarget.negative,
          branchDefault: true,
        ),
      );
      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();
      Finder heading(String name) =>
          find.byKey(ValueKey('studio-$name-section'));
      Future<void> fold(String name) async {
        await tester.tap(heading(name));
        await tester.pumpAndSettle();
      }

      await fold('positive');
      await fold('negative');
      await fold('characters');
      final sky = find.descendant(
        of: find.byType(StudioLibraryPanel),
        matching: find.text('Sky'),
      );
      final drag = await tester.startGesture(
        tester.getCenter(sky),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(32, 0));
      await tester.pump();
      await drag.moveTo(tester.getCenter(heading('characters')));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.byType(CharacterPromptsPanel), findsNothing);
      expect(c.config.characters, isEmpty);
      expect(find.widgetWithText(TextField, 'clear sky'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'clouds'), findsOneWidget);
      await fold('positive');
      await fold('negative');
      await tester.tap(sky);
      await tester.pumpAndSettle();
      expect(find.byType(PromptSyntaxBar), findsNWidgets(2));
      expect(find.byType(CharacterPromptsPanel), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  for (final size in [
    const Size(1440, 900),
    const Size(1024, 680),
    const Size(960, 640),
  ]) {
    testWidgets(
      'Desktop prompt sections fold independently and reveal snippet targets at $size',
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
        c.upsertSnippet(
          const Snippet(
            id: 'alice',
            name: 'Alice',
            category: '角色词',
            target: SnippetTarget.character,
            content: 'red hair',
          ),
        );
        await tester.pumpWidget(NovelAiDesktopApp(controller: c));
        await tester.pumpAndSettle();

        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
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
        final positive = find.byKey(const ValueKey('studio-positive-section'));
        final negative = find.byKey(const ValueKey('studio-negative-section'));
        final characters = find.byKey(
          const ValueKey('studio-characters-section'),
        );
        final blocks = find.byType(PromptBlocksEditor);
        final negativeTools = find.byType(PromptSyntaxBar);
        final roles = find.byType(CharacterPromptsPanel);
        final generate = find.byType(StudioGenerateButton).hitTestable();
        final model = find.byType(DropdownButtonFormField<NaiModel>);
        final fields = find.descendant(
          of: blocks,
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
        expect(
          tester.getCenter(positive).dy,
          lessThan(tester.getCenter(negative).dy),
        );
        expect(
          tester.getCenter(negative).dy,
          lessThan(tester.getCenter(characters).dy),
        );
        expect(blocks, findsOneWidget);
        expect(negativeTools, findsOneWidget);
        expect(roles, findsOneWidget);
        expect(model.hitTestable(), findsNothing);
        await tap(find.text('Scene'));
        await tester.enterText(fields.last, 'sunset');
        await tester.pumpAndSettle();
        await tap(negative);
        expect(negativeTools, findsNothing);
        expect(roles, findsOneWidget);
        expect(fields, findsWidgets);
        await tap(positive);
        expect(blocks, findsNothing);
        expect(roles, findsOneWidget);
        await tap(characters);
        expect(roles, findsNothing);
        await tap(parameters);
        expect(model.hitTestable(), findsOneWidget);
        expect(fields.hitTestable(), findsNothing);
        expect(tester.getRect(generate), footer);
        await tap(prompts);
        expect(blocks, findsNothing);
        expect(negativeTools, findsNothing);
        expect(roles, findsNothing);
        await tap(positive);
        expect(
          tester.widget<TextField>(fields.last).controller!.text,
          'sunset',
        );
        expect(tester.getRect(generate), footer);

        // Inserting a block should leave the current editor and other sections alone.
        await tap(parameters);
        await tap(snippet('Light'));
        expect(c.config.prompt, contains('sunset'));
        expect(c.config.prompt, contains('soft light'));
        expect(positive.hitTestable(), findsOneWidget);
        expect(negativeTools, findsNothing);
        expect(roles, findsNothing);
        expect(
          tester.widget<TextField>(fields.last).controller!.text,
          'sunset',
        );
        expect(model.hitTestable(), findsNothing);

        // Force the other headers below the viewport, even in the wide window.
        for (var i = 0; i < 24; i++) {
          c.addPromptBlock(
            title: 'Background details number $i',
            content: 'detail $i',
          );
        }
        await tester.pumpAndSettle();
        expect(negative.hitTestable(), findsNothing);
        await tap(parameters);
        c.toggleParamsPane();
        await tester.pumpAndSettle();
        expect(prompts.hitTestable(), findsNothing);
        await tap(snippet('Focus'));
        expect(c.showParamsPane, isTrue);
        expect(c.config.negativePrompt, 'blurry');
        expect(blocks, findsOneWidget);
        expect(roles, findsNothing);
        expect(
          find.widgetWithText(TextField, 'blurry').hitTestable(),
          findsOneWidget,
        );
        expect(tester.getRect(generate), footer);

        await tester.ensureVisible(positive);
        await tester.pumpAndSettle();
        expect(characters.hitTestable(), findsNothing);
        await tap(snippet('Alice'));
        expect(
          find
              .descendant(of: roles, matching: find.text('Alice'))
              .hitTestable(),
          findsOneWidget,
        );
        expect(c.config.characters.single.prompt, 'red hair');
        expect(blocks, findsOneWidget);
        expect(negativeTools, findsOneWidget);

        // Dropping onto the outer tab still respects the snippet's own target.
        await tap(positive);
        expect(blocks, findsNothing);
        await tap(parameters);
        await tester.ensureVisible(snippet('Light'));
        await tester.pumpAndSettle();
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
        expect(positive.hitTestable(), findsOneWidget);
        expect(blocks, findsOneWidget);
        expect(negativeTools, findsOneWidget);
        expect(roles, findsOneWidget);
        expect(
          c.promptBlocks.where((b) => b.sourceSnippetId == 'light'),
          hasLength(2),
        );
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
