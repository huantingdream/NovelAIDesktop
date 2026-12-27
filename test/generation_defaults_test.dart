import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_defaults.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/generation_defaults_card.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:path/path.dart' as p;

class _Memory extends StorageService {
  AppPersistedState state = const AppPersistedState();

  @override
  Future<void> save(AppPersistedState state) async => this.state = state;

  @override
  Future<AppPersistedState> load() async => state;
}

class _Controller extends AppController {
  _Controller(StorageService storage) : super(storage: storage);

  @override
  Future<void> refreshSystemProxy() async {}
}

const _studio = GenerationConfig(
  model: NaiModel.v5Full,
  v5Effort: V5Effort.medium,
  v5Quality: V5Quality.light,
  width: 1216,
  height: 832,
  steps: 34,
  scale: 7.2,
  cfgRescale: 0.35,
  noiseSchedule: NaiNoiseSchedule.polyexponential,
  sampler: NaiSampler.dpmpp2mSde,
  transparentBackground: true,
  nSamples: 2,
  batchMode: BatchGenerationMode.native,
  varietyPlus: true,
  ucPreset: 4,
  prompt: 'private prompt',
  negativePrompt: 'private negative',
  seed: 55,
  useCoords: true,
  characters: [CharacterPrompt(name: 'private name', prompt: 'private role')],
  img2img: Img2ImgSettings(strength: 0.7, extraNoiseSeed: 13),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('startup preferences whitelist parameters on capture and import', () {
    final defaults = GenerationDefaults.fromConfig(_studio, updatedAt: 120);
    final encoded = defaults.toJson();
    expect(encoded.keys.toSet(), {
      'updatedAt',
      'model',
      'v5Effort',
      'v5Quality',
      'transparentBackground',
      'width',
      'height',
      'steps',
      'scale',
      'cfgRescale',
      'sampler',
      'noiseSchedule',
      'nSamples',
      'batchMode',
      'qualityToggle',
      'ucPreset',
      'smea',
      'smeaDyn',
      'varietyPlus',
    });
    expect(jsonEncode(encoded), isNot(contains('private')));
    final restored = GenerationDefaults.fromJson({
      ...encoded,
      'prompt': 'private prompt',
      'negativePrompt': 'private negative',
      'seed': 42,
      'characters': [_studio.characters.single.toJson()],
      'useCoords': true,
      'img2img': _studio.img2img!.toJson(),
      'image': 'private bytes',
      'token': 'private',
    });
    expect(restored.toJson(), encoded);
    for (final cfg in [defaults.config, restored.config]) {
      expect(cfg.prompt, isEmpty);
      expect(cfg.negativePrompt, isEmpty);
      expect(cfg.seed, isNull);
      expect(cfg.characters, isEmpty);
      expect(cfg.useCoords, isFalse);
      expect(cfg.img2img, isNull);
      expect(cfg.model, NaiModel.v5Full);
      expect(cfg.effectiveSteps, 14);
      expect(cfg.steps, 34);
      expect(cfg.sampler, _studio.sampler);
      expect(cfg.v5Quality, V5Quality.light);
      expect(cfg.noiseSchedule, _studio.noiseSchedule);
      expect(cfg.batchMode, BatchGenerationMode.native);
      expect(cfg.nSamples, 2);
      expect(cfg.ucPreset, 4);
    }
    expect(restored.withUpdatedAt(300).updatedAt, 300);
    expect(restored.updatedAt, 120);
  });

  test('legacy and invalid preferences fall back to safe built-ins', () {
    final expected = const GenerationDefaults().toJson();
    expect(GenerationDefaults.fromJson({}).toJson(), expected);
    expect(
      GenerationDefaults.fromJson({
        'model': 'unknown',
        'steps': 999,
        'scale': 'NaN',
        'cfgRescale': -1,
        'sampler': 'unknown',
        'noiseSchedule': 'unknown',
        'width': 64,
        'height': 333,
        'ucPreset': -1,
        'nSamples': 300,
        'updatedAt': -5,
      }).toJson(),
      expected,
    );
    expect(GenerationDefaults.isValidSize(2048, 2048), isFalse);
    expect(GenerationDefaults.isValidSize(2048, 1536), isTrue);
    for (final preset in kResolutionPresets) {
      expect(
        GenerationDefaults.isValidSize(preset.width, preset.height),
        isTrue,
      );
    }
  });

  test('local storage keeps sanitized defaults across launches', () async {
    final dir = await Directory.systemTemp.createTemp('nai_image_defaults_');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'settings.json');
    final storage = StorageService(customFilePath: path);
    await File(path).writeAsString('{}');
    expect((await storage.load()).generationDefaults.updatedAt, 0);
    final prefs = GenerationDefaults.fromConfig(_studio, updatedAt: 11);
    await storage.save(AppPersistedState(generationDefaults: prefs));
    final raw = jsonDecode(await File(path).readAsString()) as Map;
    expect(raw['generationDefaults'], prefs.toJson());
    final c = _Controller(storage);
    addTearDown(c.dispose);
    await c.initialize();
    expect(c.generationDefaults.updatedAt, 11);
    expect(c.config.resolvedApiModelId, 'nai-diffusion-5-full-medium');
    expect((c.config.width, c.config.height), (1216, 832));
    expect(c.config.prompt, isEmpty);
    expect(c.config.img2img, isNull);
    expect(c.config.seed, isNull);
  });

  test(
    'changing and restoring defaults leave the draft intact until apply',
    () async {
      final storage = _Memory();
      final c = _Controller(storage);
      addTearDown(c.dispose);
      c.updateConfig(_studio);
      c.setGenerationDefaults(
        const GenerationConfig(
          model: NaiModel.v3Anime,
          width: 1024,
          height: 1024,
          smea: true,
        ),
      );
      expect(c.config, same(_studio));
      final stamp = c.generationDefaults.updatedAt;
      expect(stamp, greaterThan(0));
      expect(storage.state.generationDefaults.config.model, NaiModel.v3Anime);
      await c.initialize();
      expect(c.config, same(_studio));
      c.applyGenerationDefaults();
      expect(c.config.model, NaiModel.v3Anime);
      expect(c.config.smea, isTrue);
      expect(c.config.prompt, _studio.prompt);
      expect(c.config.negativePrompt, _studio.negativePrompt);
      expect(c.config.seed, _studio.seed);
      expect(c.config.characters, same(_studio.characters));
      expect(c.config.useCoords, isTrue);
      expect(c.config.img2img, same(_studio.img2img));
      c.undoStudioChange();
      expect(c.config, same(_studio));
      c.resetGenerationDefaults();
      expect(c.config, same(_studio));
      expect(storage.state.generationDefaults.updatedAt, greaterThan(stamp));
      final next = _Controller(storage);
      addTearDown(next.dispose);
      await next.initialize();
      expect(next.config.model, NaiModel.v45Full);
      expect((next.config.width, next.config.height), (832, 1216));
    },
  );

  testWidgets(
    'desktop Settings captures defaults without moving private Studio fields',
    (tester) async {
      final storage = _Memory();
      final c = _Controller(storage)..updateConfig(_studio);
      addTearDown(c.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.porcelain),
          home: ListenableBuilder(
            listenable: c,
            builder: (_, _) => Scaffold(body: SettingsPage(controller: c)),
          ),
        ),
      );
      await tester.tap(find.text('操作与快捷键'));
      await tester.pumpAndSettle();
      expect(find.text('生图启动默认项'), findsOneWidget);
      final capture = find.text('使用当前创作参数');
      await tester.ensureVisible(capture);
      await tester.pumpAndSettle();
      await tester.tap(capture);
      await tester.pumpAndSettle();
      final saved = storage.state.generationDefaults;
      expect(saved.config.isV5Medium, isTrue);
      expect(saved.config.prompt, isEmpty);
      expect(saved.config.img2img, isNull);
      expect(saved.config.seed, isNull);
      expect(c.config, same(_studio));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('narrow card edits size and model and switches language', (
    tester,
  ) async {
    final c = _Controller(_Memory());
    addTearDown(c.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(340, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c,
              builder: (_, _) => GenerationDefaultsCard(controller: c),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byType(DropdownButtonFormField<NaiModel>));
    await tap(find.text('V5 Full').last);
    expect(c.generationDefaults.config.model, NaiModel.v5Full);
    expect(c.config.model, NaiModel.v45Full);
    await tap(find.byTooltip('交换宽高'));
    expect(c.generationDefaults.config.width, 1216);
    await tap(find.byTooltip('自定义启动尺寸'));
    final dimensions = find.byType(TextFormField);
    for (final invalid in ['333', '64.0', '-512', '2112']) {
      await tester.enterText(dimensions.first, invalid);
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNull,
      );
    }
    await tester.enterText(dimensions.first, '1152');
    await tester.pump();
    await tap(find.text('保存'));
    expect(c.generationDefaults.config.width, 1152);
    await tap(find.text('更多生成参数'));
    expect(find.text('CFG 重缩放'), findsOneWidget);
    expect(tester.takeException(), isNull);
    c.setLanguage(AppLanguage.en);
    await tester.pumpAndSettle();
    expect(find.text('Image generation defaults'), findsOneWidget);
    await tap(find.text('Apply to Studio'));
    expect(c.config.model, NaiModel.v5Full);
    expect(c.config.width, 1152);
    await tap(find.text('Undo'));
    expect(c.config.model, NaiModel.v45Full);
    await tap(find.text('Restore original defaults'));
    expect(c.generationDefaults.config.width, 832);
    expect(tester.takeException(), isNull);
  });
}
