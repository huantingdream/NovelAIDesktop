import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/png_metadata.dart';
import 'package:novel_ai_desktop/core/services/prompt_tools.dart';
import 'package:novel_ai_desktop/core/services/snippet_dedup.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

ParsedPngMeta _metadata(Map<String, dynamic> comment, {String source = ''}) {
  final bytes = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  for (final entry in {
    'Source': source,
    'Comment': jsonEncode(comment),
  }.entries) {
    final chunk = utf8.encode('${entry.key}\x00${entry.value}');
    bytes
      ..add((ByteData(4)..setUint32(0, chunk.length)).buffer.asUint8List())
      ..add(ascii.encode('tEXt'))
      ..add(chunk)
      ..add([0, 0, 0, 0]);
  }
  return PngMetadataParser.parse(bytes.takeBytes());
}

void main() {
  late AppController c;
  setUp(() {
    c = AppController(storage: _Storage());
    addTearDown(c.dispose);
  });

  test('build IDs identify the exact V5 variant and clear stale effort', () {
    for (final code in ['93F4BD30', '70AB5786', 'Full Medium']) {
      c.importMetadataToStudio(
        _metadata({}, source: 'NovelAI Diffusion V5 $code'),
      );
      expect(c.config.resolvedApiModelId, 'nai-diffusion-5-full-medium');
    }
    for (final code in ['81E2A1BD', '657484A5', '0ADF9AB7']) {
      c.importMetadataToStudio(
        _metadata({}, source: 'NovelAI Diffusion V5 $code'),
      );
      expect(c.config.resolvedApiModelId, NaiModel.v5Full.id);
    }
    for (final code in ['AD5A716B', 'DB276663']) {
      c.importMetadataToStudio(
        _metadata({}, source: 'NovelAI Diffusion V5 $code'),
      );
      expect(c.config.model, NaiModel.v5Curated);
    }
    expect(
      _metadata({}, source: 'NovelAI Diffusion V4.5 C02D4F98').modelLabel,
      NaiModel.v45Curated.label,
    );
    expect(
      _metadata({}, source: 'Stable Diffusion XL 4BE8C60C').modelLabel,
      NaiModel.v3Furry.label,
    );
  });

  test('PNG, gallery preset and backup restore the same settings without image data', () {
    const prompt = 'sky,  masterpiece, watercolor,\n\n1.125::blue eyes::';
    final meta = _metadata({
      'model': 'nai-diffusion-5-curated',
      'prompt': 'skip this flattened prompt',
      'v4_prompt': {
        'use_coords': false,
        'caption': {
          'base_caption': prompt,
          'char_captions': [
            {'char_caption': '1.2::black hair::'},
          ],
        },
      },
      'v4_negative_prompt': {
        'caption': {
          'base_caption': '',
          'char_captions': [
            {
              'char_caption': 'hat',
              'centers': [
                {'x': 0.125, 'y': 0.75},
              ],
            },
          ],
        },
      },
      'uc': 'ignored',
      'ucPresetId': 'furry',
      'qualityPresetId': 'light',
      'tag_hint_transparent_background': true,
      'width': '1216',
      'height': 832,
      'steps': 23,
      'scale': '6.75',
      'seed': '0',
      'n_samples': 2,
      'sampler': 'k_euler',
      'noise_schedule': 'native',
      'cfg_rescale': '0.35',
      'skip_cfg_above_sigma': 19.0,
      'image': 'BINARY_SOURCE',
      'reference_image_multiple': ['BINARY_REFERENCE'],
      'director_reference_images': ['BINARY_REFERENCE'],
    });
    void verify() {
      final cfg = c.config;
      expect(cfg.model, NaiModel.v5Curated);
      expect(cfg.prompt, prompt);
      expect(PromptTools.compileBlocks(c.promptBlocks), prompt);
      expect(cfg.negativePrompt, '');
      expect(cfg.characters.single.prompt, '1.2::black hair::');
      expect(cfg.characters.single.negative, 'hat');
      expect(cfg.characters.single.x, 12.5);
      expect(cfg.characters.single.y, 75);
      expect(cfg.useCoords, isFalse);
      expect(cfg.qualityToggle, isTrue);
      expect(cfg.v5Quality, V5Quality.light);
      expect(cfg.transparentBackground, isTrue);
      expect(cfg.ucPreset, 4);
      expect(
        [cfg.width, cfg.height, cfg.steps, cfg.seed, cfg.nSamples],
        [1216, 832, 23, 0, 2],
      );
      expect(cfg.scale, 6.75);
      expect(cfg.cfgRescale, 0.35);
      expect(cfg.sampler, NaiSampler.euler);
      expect(cfg.noiseSchedule, NaiNoiseSchedule.native);
      expect(cfg.varietyPlus, isTrue);
    }

    const old = GenerationConfig(negativePrompt: 'replace', seed: 123);
    c.updateConfig(old);
    c.importMetadataToStudio(meta);
    verify();
    c.undoStudioChange();
    expect(c.config.negativePrompt, 'replace');
    final preset = c.createPresetFromPng(meta, fileName: 'sky.png');
    expect(preset.combinedPositive, prompt);
    final backup = c.exportBackupJson();
    expect(backup, isNot(contains('BINARY_')));
    final restored = _Storage().parseBackupJson(backup).presets.single;
    c.applyPresetToStudio(restored);
    verify();
    c.applyPresetToStudio(restored.copyWith(prompt: 'changed'));
    expect(c.config.prompt, contains('changed'));
  });

  test('full studio preset clears stale fields and preserves random seed and sampler settings', () {
    const draft = GenerationConfig(
      model: NaiModel.v5Full,
      v5Effort: V5Effort.medium,
      v5Quality: V5Quality.light,
      prompt: '1.125::rainy city::',
      qualityToggle: false,
      noiseSchedule: NaiNoiseSchedule.exponential,
      cfgRescale: 0.25,
      smea: true,
      smeaDyn: true,
      nSamples: 3,
      batchMode: BatchGenerationMode.native,
    );
    c.updateConfig(draft);
    final p = c.createPresetFromStudio(name: 'city');
    c.updateConfig(
      const GenerationConfig(
        negativePrompt: 'old',
        seed: 123,
        characters: [CharacterPrompt(prompt: 'old')],
        useCoords: true,
      ),
    );
    c.applyPresetToStudio(Preset.fromJson(p.toJson()));
    expect(c.config.resolvedApiModelId, 'nai-diffusion-5-full-medium');
    expect(c.config.v5Quality, V5Quality.light);
    expect(c.config.qualityToggle, isFalse);
    expect(c.config.negativePrompt, isEmpty);
    expect(c.config.characters, isEmpty);
    expect(c.config.useCoords, isFalse);
    expect(c.config.seed, isNull);
    expect(c.config.prompt, draft.prompt);
    expect(c.config.cfgRescale, 0.25);
    expect(c.config.noiseSchedule, NaiNoiseSchedule.exponential);
    expect(c.config.smea && c.config.smeaDyn, isTrue);
    expect(c.config.nSamples, 3);
    expect(c.config.batchMode, BatchGenerationMode.native);
  });

  test('partial imports distinguish explicit false, zero and null from missing values', () {
    const old = GenerationConfig(
      prompt: 'keep',
      negativePrompt: 'keep',
      sampler: NaiSampler.euler,
      noiseSchedule: NaiNoiseSchedule.native,
      seed: 42,
      varietyPlus: true,
      cfgRescale: 0.5,
      smea: true,
      smeaDyn: true,
      characters: [CharacterPrompt(prompt: 'keep')],
    );
    c.updateConfig(old, syncBlocksFromRaw: true);
    final meta = _metadata({
      'sm': false,
      'sm_dyn': false,
      'cfg_rescale': 0,
      'skip_cfg_above_sigma': null,
      'noise_schedule': 'unknown',
      'sampler': 'unknown',
      'scale': 'NaN',
      'n_samples': 999,
    }, source: 'unknown');
    c.applyPresetToStudio(
      Preset.fromJson(c.createPresetFromPng(meta, fileName: 'a.png').toJson()),
    );
    expect(c.config.prompt, 'keep');
    expect(c.config.negativePrompt, 'keep');
    expect(c.config.seed, 42);
    expect(c.config.sampler, NaiSampler.euler);
    expect(c.config.noiseSchedule, NaiNoiseSchedule.native);
    expect(c.config.nSamples, 1);
    expect(c.config.smea || c.config.smeaDyn || c.config.varietyPlus, isFalse);
    expect(c.config.cfgRescale, 0);
    c.importMetadataToStudio(
      _metadata({'prompt': '', 'uc': '', 'characterPrompts': [], 'seed': 111}),
      applyParams: false,
    );
    expect(c.config.prompt, isEmpty);
    expect(c.config.negativePrompt, isEmpty);
    expect(c.config.characters, isEmpty);
    expect(c.config.seed, 42);
  });

  test(
    'img2img settings survive PNG, preset and backup without a base image',
    () {
      final meta = _metadata({
        'action': 'img2img',
        'parameters': {
          'strength': '0.66',
          'noise': 0,
          'color_correct': false,
          'seed': 123,
          'extra_noise_seed': '0',
          'image': 'BINARY_SOURCE',
          'mask': 'BINARY_MASK',
        },
      });
      const expected = {
        'strength': 0.66,
        'noise': 0.0,
        'colorCorrect': false,
        'extraNoiseSeed': 0,
      };
      expect(meta.img2img?.toJson(), expected);
      c.importMetadataToStudio(meta, applyParams: false);
      expect(c.config.img2img, isNull);
      c.importMetadataToStudio(meta, applyPrompt: false);
      expect(c.config.img2img?.toJson(), expected);
      expect(c.studioImages.base, isNull);
      expect(c.config.seed, 123);
      final studioPreset = c.createPresetFromStudio(name: 'Studio');
      final pngPreset = c.createPresetFromPng(meta, fileName: 'Image.png');
      expect(studioPreset.img2img?.toJson(), expected);
      expect(pngPreset.img2img?.toJson(), expected);
      final backup = c.exportBackupJson();
      expect(backup, isNot(contains('BINARY_')));
      final presets = _Storage().parseBackupJson(backup).presets;
      expect(presets, hasLength(2));
      for (final preset in presets) {
        c.updateConfig(c.config.copyWith(clearImg2Img: true));
        expect(c.config.img2img, isNull);
        c.applyPresetToStudio(preset);
        expect(c.config.img2img?.toJson(), expected);
      }
    },
  );

  test('text-to-image noise seed alone never creates img2img settings', () {
    final textOnly = _metadata({'seed': 42, 'extra_noise_seed': 42});
    expect(textOnly.img2img, isNull);
    final textPreset = c.createPresetFromStudio(name: 'text');
    const old = Img2ImgSettings(noise: 0.2, extraNoiseSeed: 999);
    c.updateConfig(c.config.copyWith(img2img: old));
    c.importMetadataToStudio(textOnly);
    expect(c.config.img2img, same(old));
    c.applyPresetToStudio(textPreset);
    expect(c.config.img2img, isNull);
    final partial = _metadata({'strength': 'bad', 'noise': 0.15});
    expect(partial.img2img?.toJson(), {'noise': 0.15});
    expect(_metadata({'strength': 2, 'extra_noise_seed': 7}).img2img, isNull);
  });

  test('legacy preset JSON stays stable and differing advanced settings survive sync', () {
    const legacy = Preset(id: 'a', name: 'old', prompt: 'sky');
    final copy = Preset.fromJson(legacy.toJson());
    expect(copy.toJson(), legacy.toJson());
    expect(copy.extraValues, isEmpty);
    final advanced = copy.copyWith(id: 'b', cfgRescale: 0.2);
    expect(
      SyncDedupHelper.stableFallbackPresetId(advanced),
      isNot(SyncDedupHelper.stableFallbackPresetId(copy)),
    );
    final result = SyncDedupHelper.deduplicatePresets([copy, advanced]);
    expect(result.presets, hasLength(2));
  });
}
