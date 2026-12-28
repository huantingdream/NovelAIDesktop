import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/ai_prompt_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/character_prompts_panel.dart';
import 'package:novel_ai_desktop/features/studio/studio_page.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

AppController _studio(NaiModel model) {
  final c = AppController(storage: _Storage());
  addTearDown(c.dispose);
  c.updateConfig(GenerationConfig(model: model));
  return c;
}

const _role = Snippet(
  id: 'a',
  name: 'Sample',
  category: '角色',
  target: SnippetTarget.character,
  content: 'glasses',
);

AiConvertResult _convertRoles(int count) => AiPromptService.parseResponse(
  jsonEncode({
    'positive': 'park',
    'roles': List.generate(count, (i) => {'prompt': 'role $i'}),
  }),
  model: 'test',
  elapsedMs: 0,
  sourceInput: 'test',
);

void main() {
  test('V5 Curated retains its model ID, quality and UC on a model switch', () {
    const cfg = GenerationConfig(
      model: NaiModel.v5Curated,
      v5Effort: V5Effort.medium,
      ucPreset: 4,
      transparentBackground: true,
      v5Quality: V5Quality.light,
    );
    expect(cfg.isV5Medium, isFalse);
    expect(cfg.resolvedApiModelId, 'nai-diffusion-5-curated');
    expect(cfg.model.opusFreePolicy, OpusFreePolicy.rechargingQuota);
    expect(cfg.model.paramsVersion, 4);
    for (final name in [
      cfg.model.label,
      cfg.model.id,
      cfg.model.shortLabel,
      'NovelAI Diffusion V5 Curated',
    ]) {
      expect(NaiModel.fromIdOrLabel(name), cfg.model);
    }
    expect(cfg.qualitySuffix, contains('amazing quality'));
    expect(cfg.v5UcPresetId, 'furry');
    expect(cfg.copyWith(qualityToggle: false).qualitySuffix, isEmpty);
    final older = cfg.copyWith(model: NaiModel.v45Full);
    expect(older.effectiveUcPreset, 0);
    expect(older.qualitySuffix, isEmpty);
    final restored = older.copyWith(model: NaiModel.v5Curated);
    expect(restored.qualitySuffix, cfg.qualitySuffix);
    expect(restored.transparentBackground, isTrue);
    expect(restored.v5UcPresetId, 'furry');
  });

  for (final model in NaiModel.values) {
    test(
      '${model.shortLabel} respects its role limit and preserves excess roles across switches',
      () {
        final c = _studio(model);
        final limit = switch (model) {
          NaiModel.v5Full || NaiModel.v5Curated => 22,
          NaiModel.v3Anime || NaiModel.v3Furry => 0,
          _ => 6,
        };
        for (var i = 0; i < 23; i++) {
          c.addCharacter();
        }
        final before = c.config;
        expect(before.characters, hasLength(limit));
        expect(
          before.characters.map((r) => (r.x, r.y)).toSet(),
          hasLength(limit),
        );
        expect(
          c.applySnippetsToStudio(
            items: [_role],
            createNewCharacter: true,
            replace: true,
          ),
          -1,
        );
        expect(c.config, same(before));
        c.updateConfig(before.copyWith(model: NaiModel.v4Full));
        expect(c.config.characters, same(before.characters));
        c.updateConfig(c.config.copyWith(model: model));
        expect(c.config.characters, same(before.characters));
      },
    );
  }

  test('Role snippets and AI results use the entire V5 range without truncating or retargeting', () {
    final c = _studio(NaiModel.v5Curated);
    expect(
      c.applySnippetsToStudio(
        items: [_role],
        targetCharacterIndex: 21,
        replace: false,
      ),
      21,
    );
    expect(c.config.characters.last.prompt, 'glasses');
    final before = c.config;
    expect(
      c.applySnippetsToStudio(
        items: [_role],
        targetCharacterIndex: 22,
        replace: false,
      ),
      -1,
    );
    expect(c.config, same(before));
    final result = _convertRoles(22);
    expect(result.roles, hasLength(22));
    expect(
      c.applyAiResultToStudio(result, replace: false),
      c.characterLimitNotice,
    );
    expect(c.config, same(before));
    expect(c.applyAiResultToStudio(result, replace: true), isNull);
    expect(c.config.characters.last.prompt, 'role 21');
    c.undoStudioChange();
    expect(c.config, same(before));
    c.updateConfig(c.config.copyWith(model: NaiModel.v45Full));
    expect(
      c.applyAiResultToStudio(result, replace: true),
      c.characterLimitNotice,
    );
    expect(c.config.characters.last.prompt, 'glasses');
  });

  test(
    'Medium preserves text and blocks negative edits through snippets and AI',
    () {
      final c = _studio(NaiModel.v5Full);
      c.updateConfig(
        c.config.copyWith(
          negativePrompt: 'noise',
          ucPreset: 2,
          characters: [const CharacterPrompt(negative: 'blurry')],
        ),
      );
      c.updateConfig(c.config.copyWith(v5Effort: V5Effort.medium));
      final paused = c.config;
      expect(paused.v5UcPresetId, 'heavy');
      for (final target in [
        SnippetTarget.negative,
        SnippetTarget.characterNegative,
      ]) {
        String? notice;
        expect(
          c.applySnippetsToStudio(
            items: [
              _role,
              _role.copyWith(target: target),
            ],
            replace: true,
            onRejected: (value) => notice = value,
          ),
          -1,
        );
        expect(notice, c.mediumNegativeNotice);
        expect(c.config, same(paused));
      }
      expect(
        c.applyAiResultToStudio(_convertRoles(1), replace: true),
        c.mediumNegativeNotice,
      );
      expect(c.canUndoStudio, isFalse);
      c.updateConfig(
        c.config.copyWith(negativePrompt: 'overwrite', ucPreset: 1),
      );
      c.updateCharacter(
        0,
        const CharacterPrompt(prompt: 'smile', negative: 'overwrite'),
      );
      c.updateConfig(c.config.copyWith(v5Effort: V5Effort.high));
      expect(c.config.v5UcPresetId, 'human');
      expect(c.config.negativePrompt, 'noise');
      expect(c.config.characters.single.negative, 'blurry');
      expect(c.config.characters.single.prompt, 'smile');
    },
  );

  testWidgets(
    'Switching from V5 preserves a seventh role and shows the lower limit',
    (tester) async {
      final c = _studio(NaiModel.v5Full);
      for (var i = 0; i < 6; i++) {
        c.addCharacter();
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (_, _) => CharacterPromptsPanel(controller: c),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('添加角色'));
      await tester.pumpAndSettle();
      expect(find.textContaining('(7/22)'), findsOneWidget);
      c.updateConfig(c.config.copyWith(model: NaiModel.v45Curated));
      await tester.pumpAndSettle();
      expect(find.text(c.characterLimitNotice), findsOneWidget);
      expect(find.textContaining('(7/6)'), findsOneWidget);
      final addButton = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('添加角色'),
          matching: find.byWidgetPredicate((w) => w is OutlinedButton),
        ),
      );
      expect(addButton.onPressed, isNull);
      expect(c.config.characters, hasLength(7));
      c.updateConfig(
        c.config.copyWith(model: NaiModel.v5Full, v5Effort: V5Effort.medium),
      );
      await tester.pumpAndSettle();
      final negativeFields = tester.widgetList<TextField>(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == '角色专属负面词（可选）',
        ),
      );
      expect(negativeFields, hasLength(7));
      expect(negativeFields.every((field) => field.enabled == false), isTrue);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'Desktop V5 controls pause custom negatives and restore them on High',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = _studio(NaiModel.v5Full);
      c.updateConfig(c.config.copyWith(negativePrompt: 'noise'));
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
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final prompts = find.byKey(const ValueKey('studio-prompts-tab'));
      final parameters = find.byKey(const ValueKey('studio-parameters-tab'));
      final negative = find.byKey(const ValueKey('studio-negative-section'));
      final characters = find.byKey(
        const ValueKey('studio-characters-section'),
      );
      await tap(characters);
      expect(find.byType(CharacterPromptsPanel), findsNothing);
      expect(find.text('noise'), findsOneWidget);
      await tap(parameters);
      await tap(find.text('Medium'));
      expect(find.text('自动负面预设 (UC Preset)'), findsNothing);
      expect(find.text('透明背景'), findsOneWidget);
      await tap(find.text('轻量'));
      expect(c.config.v5Quality, V5Quality.light);
      await tap(prompts);
      expect(find.text('noise'), findsNothing);
      expect(find.text(c.mediumNegativeNotice), findsOneWidget);
      await tap(negative);
      expect(find.text(c.mediumNegativeNotice), findsNothing);
      expect(c.config.negativePrompt, 'noise');
      c.setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.text(c.mediumNegativeNotice), findsNothing);
      await tap(negative);
      expect(find.text(c.mediumNegativeNotice), findsOneWidget);
      await tap(parameters);
      await tap(find.text('High'));
      expect(find.text('Undesired Content Preset'), findsOneWidget);
      await tap(prompts);
      expect(find.text(c.mediumNegativeNotice), findsNothing);
      expect(find.byType(CharacterPromptsPanel), findsNothing);
      expect(find.text('noise'), findsOneWidget);
      await tap(parameters);
      c.updateConfig(c.config.copyWith(model: NaiModel.v5Curated));
      await tester.pumpAndSettle();
      expect(find.text('V5 Effort'), findsNothing);
      expect(find.text('Transparent background'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );
}
