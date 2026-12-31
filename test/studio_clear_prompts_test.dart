import 'dart:io';

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/workflow_preferences.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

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

  test(
    'Clearing negatives remembers only the selection on this device',
    () async {
      final dir = await Directory.systemTemp.createTemp('clear-prompts-');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'state.json');
      final storage = StorageService(customFilePath: path);
      final c = AppController(storage: storage);
      addTearDown(c.dispose);
      c.addPromptBlock(content: 'sunset');
      c.addCharacter();
      c.updateConfig(c.config.copyWith(negativePrompt: 'noise', ucPreset: 2));
      final before = c.config;
      const targets = {PromptClearTarget.negative};
      c.clearStudioPrompts(targets);
      expect(c.config.negativePrompt, isEmpty);
      expect(c.config.ucPreset, 2);
      expect(c.config.prompt, before.prompt);
      expect(c.config.characters, same(before.characters));
      expect(
        (await storage.load()).localPreferences.promptClearTargets,
        targets,
      );
      expect(c.exportBackupJson(), isNot(contains('promptClearTargets')));

      final next = AppController(storage: StorageService(customFilePath: path));
      addTearDown(next.dispose);
      await next.initialize();
      expect(next.localPreferences.promptClearTargets, targets);
    },
  );

  test('Clearing roles preserves muted blocks and paused V5 negatives', () {
    final c = AppController(storage: _Storage());
    addTearDown(c.dispose);
    c.updateConfig(
      const GenerationConfig(
        model: NaiModel.v5Full,
        v5Effort: V5Effort.medium,
        negativePrompt: 'noise',
      ),
    );
    c.addPromptBlock(content: 'sunset');
    final block = c.promptBlocks.single;
    c.updatePromptBlock(block.id, block.copyWith(muted: true));
    c.addCharacter();
    c.clearStudioPrompts({PromptClearTarget.characters});
    expect(c.config.characters, isEmpty);
    expect(c.config.prompt, isEmpty);
    expect(c.promptBlocks.single.muted, isTrue);
    c.clearStudioPrompts({...PromptClearTarget.values});
    expect(c.promptBlocks, isEmpty);
    expect(c.config.negativePrompt, 'noise');
    c.clearStudioPrompts({PromptClearTarget.negative});
    c.undoStudioChange();
    expect(c.promptBlocks.single.muted, isTrue);
    expect(c.config.characters, isEmpty);
  });

  testWidgets(
    'Clear prompts remembers confirmed choices and undoes all selected fields together',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = DesktopPlatform.isMobile
          ? const Size(320, 740)
          : const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final c = AppController(storage: _Storage());
      addTearDown(c.dispose);
      c.updateConfig(c.config.copyWith(negativePrompt: 'blur', seed: 123));
      c.addPromptBlock(content: 'sunset');
      c.addCharacter();
      c.addCharacterPromptBlock(0, content: 'hat');
      c.addCharacter();
      c.addCharacterPromptBlock(1, content: 'scarf');
      final original = c.config;
      final blocks = c.promptBlocks;
      final firstRole = c.characterPromptBlocks(0);
      final secondRole = c.characterPromptBlocks(1);
      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();

      final clear = find.byTooltip('清空提示词');
      final confirm = find.text('确认清空');
      Finder option(String label) =>
          find.widgetWithText(CheckboxListTile, label);
      Set<String> checked() => {
        for (final label in ['正向提示词', '负面词', '角色'])
          if (tester.widget<CheckboxListTile>(option(label)).value!) label,
      };
      bool canConfirm() => tester
          .widget<ButtonStyleButton>(
            find.ancestor(
              of: confirm,
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ),
          )
          .enabled;
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(clear);
      expect(checked(), {'正向提示词', '负面词', '角色'});
      await tap(option('负面词'));
      await tap(option('角色'));
      await tap(option('正向提示词'));
      expect(canConfirm(), isFalse);
      await tap(option('正向提示词'));
      expect(c.config, same(original));
      await tap(confirm);
      expect(c.config.prompt, isEmpty);
      expect(c.promptBlocks, isEmpty);
      expect(c.config.negativePrompt, 'blur');
      expect(c.config.characters, original.characters);
      expect(c.characterPromptBlocks(0), firstRole);
      expect(c.characterPromptBlocks(1), secondRole);

      await tap(clear);
      expect(checked(), {'正向提示词'});
      expect(canConfirm(), isFalse);
      await tap(option('角色'));
      expect(canConfirm(), isTrue);
      await tap(find.text('取消'));
      expect(c.config.characters, original.characters);
      await tap(find.byTooltip('撤回：清空提示词'));
      expect(c.promptBlocks, blocks);

      c.setUseBlocksMode(false);
      await tester.pumpAndSettle();
      expect(find.text('sunset'), findsOneWidget);
      await tap(clear);
      expect(checked(), {'正向提示词'});
      await tap(option('负面词'));
      await tap(option('角色'));
      await tap(confirm);
      expect(find.text('sunset'), findsNothing);
      expect(c.config.prompt, isEmpty);
      expect(c.promptBlocks, isEmpty);
      expect(c.config.negativePrompt, isEmpty);
      expect(c.config.characters, isEmpty);
      expect(c.characterPromptBlocks(0), isEmpty);
      expect(c.characterPromptBlocks(1), isEmpty);
      expect(c.config.seed, 123);
      await tap(find.byTooltip('撤回：清空提示词'));
      expect(find.text('sunset'), findsOneWidget);
      expect(c.config.negativePrompt, 'blur');
      expect(c.characterPromptBlocks(0), firstRole);
      expect(c.characterPromptBlocks(1), secondRole);
      expect(c.activeCharacterIndex, 1);
      expect(c.canUndoStudio, isFalse);
      c.setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Clear prompts'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
