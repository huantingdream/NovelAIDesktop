import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_defaults.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

class _Controller extends AppController {
  _Controller(StorageService storage) : super(storage: storage);

  Future<void>? lastDraftFlush;

  @override
  Future<void> flushStudioDraft() => lastDraftFlush = super.flushStudioDraft();

  @override
  Future<void> refreshSystemProxy() async {}

  @override
  Future<void> refreshSubscription({bool silent = false}) async {}
}

Future<StorageService> _storage() async {
  final dir = await Directory.systemTemp.createTemp('studio_draft_');
  addTearDown(() => dir.delete(recursive: true));
  final path = p.join(dir.path, 'state.json');
  await File(path).writeAsString('{}');
  return StorageService(customFilePath: path);
}

Future<_Controller> _start(StorageService storage) async {
  final c = _Controller(storage);
  addTearDown(c.dispose);
  await c.initialize();
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Recovered character bundles can be deselected without the original library', () async {
    final storage = await _storage();
    final c = await _start(storage);
    const master = Snippet(
      id: 'a',
      name: 'Alice',
      category: '角色词',
      target: SnippetTarget.character,
      content: 'red hair',
    );
    c.addCharacter();
    c.addCharacterPromptBlock(0, content: 'smile');
    c.applySnippetsToStudio(
      items: [
        master,
        master.copyWith(id: 'hat', parentId: master.id, content: 'hat'),
        master.copyWith(
          id: 'neg',
          parentId: master.id,
          content: 'freckles',
          target: SnippetTarget.characterNegative,
        ),
      ],
      replace: false,
    );
    await c.flushStudioDraft();
    final next = await _start(storage);
    await next.resolveStudioDraft(restore: true);
    expect(next.characterMasterId(0), master.id);
    next.applySnippetsToStudio(
      items: [master],
      replace: false,
      toggleCharacter: true,
    );
    expect(next.config.characters.single.prompt, 'smile');
    expect(next.config.characters.single.negative, isEmpty);
    expect(next.characterMasterId(0), isNull);
  });
  test(
    'recovery keeps muted blocks, role placement and V5 parameters local',
    () async {
      final storage = await _storage();
      await storage.save(
        AppPersistedState(
          novelAiToken: 'unused-test-credential',
          generationDefaults: GenerationDefaults.fromConfig(
            const GenerationConfig(steps: 18),
          ),
        ),
      );
      final c = await _start(storage);
      final file = await storage.studioDraftFile();
      expect(c.config.steps, 18);
      expect(await file.exists(), isFalse);
      c.updateConfig(
        c.config.copyWith(
          model: NaiModel.v5Full,
          v5Quality: V5Quality.light,
          steps: 35,
          negativePrompt: 'rain',
          useCoords: true,
          width: 1024,
          height: 1024,
          seed: 111,
          nSamples: 3,
          transparentBackground: true,
          batchMode: BatchGenerationMode.native,
        ),
      );
      c.addPromptBlock(
        title: '色彩',
        content: 'private sunset',
        weight: 1.4,
        sourceSnippetId: 's-1',
      );
      final block = c.promptBlocks.single;
      c.updatePromptBlock(
        block.id,
        block.copyWith(note: 'private note', muted: true, colorIndex: 3),
      );
      c.addPromptBlock(title: '场景', content: 'sea');
      c.addCharacter();
      c.addCharacter();
      c.updateCharacter(
        1,
        c.config.characters[1].copyWith(
          name: '第二位',
          negative: 'blue',
          x: 35,
          y: 81,
        ),
      );
      c.addCharacterPromptBlock(1, title: '配饰', content: 'hat', weight: 0.8);
      c.addCharacterPromptBlock(1, title: '服装', content: 'blue dress');
      c.updateStudioImages(
        StudioImages(
          items: [
            StudioImage(
              name: 'private-file.png',
              purpose: ImagePurpose.base,
              strength: 0.8,
              noise: 0.1,
              bytes: Uint8List.fromList(utf8.encode('private pixels')),
            ),
          ],
        ),
      );
      await c.flushStudioDraft();
      final raw = await file.readAsString();
      expect(raw, contains('private sunset'));
      for (final secret in [
        'unused-test-credential',
        'private-file.png',
        base64Encode(utf8.encode('private pixels')),
      ]) {
        expect(raw, isNot(contains(secret)));
      }
      expect(
        await File(storage.customFilePath!).readAsString(),
        isNot(contains('private sunset')),
      );
      final backup = storage.buildPortableBackupJson(await storage.load());
      expect(backup, isNot(contains('private sunset')));
      expect(backup, isNot(contains('draftRecovery')));
      final next = await _start(storage);
      expect(next.pendingStudioDraft!.hadImages, isTrue);
      expect(next.config.prompt, isEmpty);
      expect(next.config.steps, 18);
      await next.resolveStudioDraft(restore: true);
      expect(next.config.steps, 35);
      expect(next.generationDefaults.config.steps, 18);
      expect(next.config.seed, 111);
      expect(next.config.nSamples, 3);
      expect(next.config.batchMode, BatchGenerationMode.native);
      expect(next.config.model, NaiModel.v5Full);
      expect(next.config.v5Quality, V5Quality.light);
      expect(next.config.transparentBackground, isTrue);
      expect(next.config.negativePrompt, 'rain');
      expect(next.config.img2img!.strength, 0.8);
      expect(next.studioImages.items, isEmpty);
      expect(next.useBlocksMode, isTrue);
      expect(next.promptBlocks.first.id, block.id);
      expect(next.promptBlocks.first.muted, isTrue);
      expect(next.promptBlocks.first.note, 'private note');
      expect(next.promptBlocks.first.colorIndex, 3);
      expect(next.promptBlocks.first.weight, 1.4);
      expect(next.promptBlocks.first.sourceSnippetId, 's-1');
      expect(next.activeCharacterIndex, 1);
      expect(
        next.config.characters[1].toJson(),
        c.config.characters[1].toJson(),
      );
      expect(next.characterPromptBlocks(1).map((b) => b.title), ['配饰', '服装']);
      expect(next.characterPromptBlocks(1).first.weight, 0.8);
      expect(next.isGenerating, isFalse);
      await next.finishStudioSession();
      expect(await file.exists(), isFalse);
    },
  );

  test(
    'legacy settings, plain text, pending prompt, discard and corrupted file',
    () async {
      final storage = await _storage();
      final c = await _start(storage);
      final file = await storage.studioDraftFile();
      expect(c.draftRecoveryEnabled, isTrue);
      c.setUseBlocksMode(false);
      c.updateConfig(
        c.config.copyWith(prompt: '  sun,\nsea  '),
        syncBlocksFromRaw: true,
      );
      c.flushPendingPersist();
      await c.flushStudioDraft();
      final next = await _start(storage);
      expect(next.pendingStudioDraft!.useBlocks, isFalse);
      expect(next.pendingStudioDraft!.config.prompt, '  sun,\nsea  ');
      await next.finishStudioSession();
      expect(await file.exists(), isTrue);
      final again = await _start(storage);
      await again.resolveStudioDraft(restore: false);
      expect(await file.exists(), isFalse);
      expect(again.config.prompt, isEmpty);
      await file.writeAsString('{"version":1,');
      final clean = await _start(storage);
      expect(clean.pendingStudioDraft, isNull);
      expect(clean.draftRecoveryFailed, isFalse);
      expect(await file.exists(), isFalse);
    },
  );

  test(
    'opt-out, clear and clean exit win over queued and pending writes',
    () async {
      final storage = await _storage();
      final file = await storage.studioDraftFile();
      final c = await _start(storage);
      c.updateConfig(c.config.copyWith(prompt: 'old'));
      final saving = c.flushStudioDraft();
      await c.setDraftRecoveryEnabled(false);
      await saving;
      expect(await file.exists(), isFalse);
      expect((await storage.load()).draftRecoveryEnabled, isFalse);
      c.addCharacter();
      await c.flushStudioDraft();
      expect(await file.exists(), isFalse);
      await c.setDraftRecoveryEnabled(true);
      expect(await file.exists(), isTrue);
      c.updateConfig(const GenerationConfig(), syncBlocksFromRaw: true);
      await c.flushStudioDraft();
      expect(await file.exists(), isFalse);
      c.updateConfig(c.config.copyWith(steps: 37));
      await c.flushStudioDraft();
      expect(await file.exists(), isTrue);
      c.updateConfig(c.config.copyWith(prompt: 'pending'));
      await c.finishStudioSession();
      await c.flushStudioDraft();
      expect(await file.exists(), isFalse);
    },
  );

  testWidgets(
    'hiding preserves the draft, resuming accepts edits and exiting clears it',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late File file;
      final c = (await tester.runAsync(() async {
        final storage = await _storage();
        file = await storage.studioDraftFile();
        return _start(storage);
      }))!;
      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();
      expect(c.closeToTray, isTrue);
      await tester.runAsync(() async {
        final lifecycle = tester.binding.handleAppLifecycleStateChanged;
        lifecycle(AppLifecycleState.resumed);
        c.addPromptBlock(content: 'before hiding');
        lifecycle(AppLifecycleState.inactive);
        lifecycle(AppLifecycleState.hidden);
        try {
          expect(c.lastDraftFlush, isNotNull);
          await c.lastDraftFlush;
          expect(await file.readAsString(), contains('before hiding'));
        } finally {
          lifecycle(AppLifecycleState.inactive);
          lifecycle(AppLifecycleState.resumed);
        }
        c.addPromptBlock(content: 'after resuming');
        await c.flushStudioDraft();
        expect(await file.readAsString(), contains('after resuming'));
        c.addPromptBlock(content: 'pending on exit');
        final reply = await tester.binding.handleRequestAppExit();
        expect(reply.name, 'exit');
        expect(await file.exists(), isFalse);
        expect(await File('${file.path}.tmp').exists(), isFalse);
      });
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'startup asks before replacing defaults and never leaks the prompt',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = (await tester.runAsync(() async {
        final storage = await _storage();
        await storage.save(const AppPersistedState(language: AppLanguage.en));
        final first = await _start(storage);
        first.addPromptBlock(
          title: 'private title',
          content: 'private request',
        );
        await first.flushStudioDraft();
        return _start(storage);
      }))!;
      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();
      expect(find.text('Restore the last image draft?'), findsOneWidget);
      expect(find.text('private request'), findsNothing);
      await tester.tap(find.text('Restore draft'));
      await tester.pumpAndSettle();
      expect(c.pendingStudioDraft, isNull);
      expect(c.promptBlocks.single.content, 'private request');
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
