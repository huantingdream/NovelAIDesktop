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

Future<AppController> _open(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(320, 740)
      : const Size(1024, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final c = AppController(storage: _Storage());
  addTearDown(c.dispose);
  for (final name in ['Alice', 'Bob']) {
    c.upsertSnippet(
      Snippet(
        id: name.toLowerCase(),
        name: name,
        category: '角色词',
        target: SnippetTarget.character,
        content: name == 'Alice' ? 'red hair' : 'blue hair',
      ),
    );
  }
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

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
  });
  const platforms = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  const alice = Snippet(
    id: 'a',
    name: 'Alice',
    category: '角色词',
    target: SnippetTarget.character,
    content: 'red hair',
  );
  final bob = alice.copyWith(id: 'b', name: 'Bob', content: 'blue hair');
  test(
    'Changing an outfit or a character keeps unrelated prompts and positions',
    () {
      final c = AppController(storage: _Storage());
      addTearDown(c.dispose);
      final hat = alice.copyWith(id: 'hat', parentId: 'a', content: 'hat');
      final negative = hat.copyWith(
        id: 'neg',
        target: SnippetTarget.characterNegative,
        content: 'freckles',
      );
      final pose = alice.copyWith(
        id: 'pose',
        category: '姿势',
        content: 'sitting',
      );
      c.addCharacter();
      c.updateCharacter(
        0,
        c.config.characters.single.copyWith(
          name: 'Lead',
          x: 20,
          negative: 'freckles',
        ),
      );
      c.applySnippetsToStudio(items: [alice, hat, negative], replace: false);
      c.applySnippetsToStudio(items: [pose], replace: false);
      c.applySnippetsToStudio(items: [alice, negative], replace: false);
      expect(c.config.characters.single.prompt, 'red hair,\nsitting');
      expect(c.config.characters.single.negative, 'freckles,\nfreckles');
      c.applySnippetsToStudio(
        items: [bob],
        replace: false,
        toggleCharacter: true,
      );
      final changed = c.config.characters.single;
      expect(changed.prompt, 'blue hair,\nsitting');
      expect(changed.negative, 'freckles');
      expect(changed.name, 'Lead');
      expect(changed.x, 20);
      c.undoStudioChange();
      expect(c.characterMasterId(0), 'a');
      c.applySnippetsToStudio(
        items: [alice, hat],
        replace: true,
        toggleCharacter: true,
      );
      expect(c.config.characters.single.prompt, 'sitting');
      expect(c.config.characters.single.negative, 'freckles');
    },
  );

  test('Explicit drops preserve non-character snippets and raw additions survive switching', () {
    final c = AppController(storage: _Storage());
    addTearDown(c.dispose);
    c.setUseBlocksMode(false);
    c.applySnippetsToStudio(items: [alice], replace: false);
    c.updateCharacter(
      0,
      c.config.characters.single.copyWith(prompt: 'glasses, red hair, cape'),
      syncBlocksFromRaw: true,
    );
    final light = c.upsertSnippet(
      alice.copyWith(
        id: 'light',
        target: SnippetTarget.positive,
        content: 'sunlight',
      ),
    );
    c.applySnippetsToStudio(
      items: [light.copyWith(target: SnippetTarget.character)],
      targetCharacterIndex: 0,
      replace: false,
    );
    expect(c.characterMasterId(0), 'a');
    c.applySnippetsToStudio(items: [bob], replace: false);
    expect(
      c.config.characters.single.prompt,
      'glasses,\nblue hair,\ncape,\nsunlight',
    );
    c.setUseBlocksMode(true);
    expect(c.characterMasterId(0), 'b');
  });

  test('Custom character categories share a slot and can opt out', () {
    final c = AppController(storage: _Storage());
    addTearDown(c.dispose);
    final custom = c.upsertSnippet(bob.copyWith(category: 'Cast'));
    c.setCategorySingleCharacter('Cast', true);
    c.applySnippetsToStudio(items: [alice], replace: false);
    c.applySnippetsToStudio(items: [custom], replace: false);
    expect(c.config.characters.single.prompt, 'blue hair');
    c.setCategorySingleCharacter('角色词', false);
    c.applySnippetsToStudio(items: [alice], replace: false);
    expect(c.config.characters.single.prompt, 'blue hair,\nred hair');
  });

  testWidgets(
    'A role card replaces or deselects only the active slot’s character',
    (tester) async {
      final c = await _open(tester);
      c.addCharacter();
      c.addCharacterPromptBlock(0, content: 'glasses');
      final manual = c.characterPromptBlocks(0).single;
      c.addCharacter();
      await tester.pumpAndSettle();
      await _tap(tester, '#1');
      await _tap(tester, 'Alice');
      expect(c.config.characters.first.prompt, contains('red hair'));
      final selectedAlice = find.byKey(
        const ValueKey('selected-character-alice'),
      );
      expect(selectedAlice, findsOneWidget);
      await _tap(tester, '#2');
      expect(selectedAlice, findsNothing);
      await _tap(tester, 'Alice');
      final second = c.characterPromptBlocks(1).single;
      expect(second.sourceSnippetId, 'alice');
      await _tap(tester, '#1');
      await _tap(tester, 'Bob');
      final replaced = c.characterPromptBlocks(0);
      expect(
        replaced.map((b) => b.sourceSnippetId),
        unorderedEquals([null, 'bob']),
      );
      expect(c.config.characters.first.prompt, isNot(contains('red hair')));
      await _tap(tester, 'Bob');
      expect(c.characterPromptBlocks(0), [manual]);
      expect(find.text('已选角色'), findsNothing);
      expect(c.config.characters.first.prompt, 'glasses');
      c.undoStudioChange();
      await tester.pumpAndSettle();
      expect(c.characterPromptBlocks(0), replaced);
      await _tap(tester, 'Bob');
      expect(c.characterPromptBlocks(0), [manual]);
      expect(c.characterPromptBlocks(1), [second]);
      expect(c.config.characters.last.prompt, 'red hair');
    },
    variant: platforms,
  );

  testWidgets(
    'Compose keeps only the last selected character before insertion',
    (tester) async {
      final c = await _open(tester);
      await _tap(tester, '单击直插');
      await _tap(tester, 'Alice');
      await _tap(tester, 'Bob');
      expect(c.config.characters, isEmpty);
      await _tap(tester, '填入提示词 (1)');
      expect(c.config.characters.single.prompt, 'blue hair');
      expect(c.characterPromptBlocks(0).single.sourceSnippetId, 'bob');
    },
    variant: platforms,
  );
}
