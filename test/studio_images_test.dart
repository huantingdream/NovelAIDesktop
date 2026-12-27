import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/vibe_cache.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/studio_images_panel.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

Uint8List _pixel() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

StudioImage _image(ImagePurpose purpose) => StudioImage(
  bytes: _pixel(),
  name: 'sample.png',
  purpose: purpose,
  strength: .65,
  information: .7,
  noise: .2,
  fidelity: .75,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const standard = GenerationConfig(prompt: 'forest', seed: 42);
  final base = _image(ImagePurpose.base);
  final ref = _image(ImagePurpose.precise);
  final vibe = _image(ImagePurpose.vibe);

  test('Curated sends all 22 characters, advanced settings and a deduplicated prompt', () {
    final api = NovelAiImageService();
    final config = standard.copyWith(
      model: NaiModel.v5Curated,
      transparentBackground: true,
      ucPreset: 4,
      prompt: 'forest, masterpiece, Text: abc',
      useCoords: true,
      characters: List.generate(
        22,
        (n) => CharacterPrompt(prompt: 'role$n', x: n * 4.0, y: 31),
      ),
    );
    final data = api.buildPayload(config, resolvedSeed: 42);
    final params = data['parameters'] as Map;
    expect(data['model'], 'nai-diffusion-5-curated');
    expect(
      data['input'],
      'forest, masterpiece, transparent background, very aesthetic, no text Text: abc',
    );
    expect(params['qualityPresetId'], 'standard');
    expect(params['ucPresetId'], 'furry');
    expect(params['straight_alpha'], true);
    expect(params['tag_hint_transparent_background'], true);
    expect(params.containsKey('ucPreset'), false);
    final captions = params['v4_prompt']['caption']['char_captions'] as List;
    expect(captions, hasLength(22));
    expect(captions.last['centers'].single['x'], .84);
    expect(
      () => api.buildPayload(
        config.copyWith(model: NaiModel.v45Full),
        resolvedSeed: 42,
      ),
      throwsA(isA<NovelAiApiException>()),
    );
  });

  test(
    'Medium excludes saved negative prompts, keeps heavy UC and fixes sampling',
    () {
      final config = standard.copyWith(
        model: NaiModel.v5Full,
        v5Effort: V5Effort.medium,
        sampler: NaiSampler.euler,
        steps: 33,
        cfgRescale: .5,
        ucPreset: 4,
        negativePrompt: 'custom_avoid',
        characters: [
          const CharacterPrompt(prompt: 'dancer', negative: 'role_avoid'),
        ],
      );
      final data = NovelAiImageService().buildPayload(config, resolvedSeed: 42);
      final params = data['parameters'] as Map;
      expect(data['model'], 'nai-diffusion-5-full-medium');
      expect(params['steps'], 14);
      expect(params['sampler'], 'k_euler_ancestral');
      expect(params['cfg_rescale'], 0);
      expect(params['ucPresetId'], 'heavy');
      expect(jsonEncode(data), isNot(contains('_avoid')));
    },
  );

  test(
    'Image2Image and Precise Reference send matching arrays and real PNGs',
    () async {
      for (final model in [NaiModel.v45Full, NaiModel.v5Full]) {
        final api = NovelAiImageService(
          client: MockClient((r) async {
            expect(r.url.path, '/ai/generate-image');
            final body = jsonDecode(r.body);
            final p = body['parameters'];
            expect(body['action'], 'img2img');
            final dims = ByteData.sublistView(base64Decode(p['image']));
            expect([dims.getUint32(16), dims.getUint32(20)], [832, 1216]);
            expect(p['strength'], model.isV5 ? .3 : .65);
            expect(p['noise'], model.isV5 ? 0 : .2);
            expect(p['color_correct'], !model.isV5);
            expect(p['extra_noise_seed'], model.isV5 ? 12 : 42);
            expect(p['director_reference_strength_values'], [.65, .65]);
            expect(
              p['director_reference_secondary_strength_values'],
              model.isV5 ? [0, 0] : [.25, .25],
            );
            expect(p['director_reference_information_extracted'], [1, 1]);
            expect(p['director_reference_images'], hasLength(2));
            final captions = p['director_reference_descriptions'];
            expect(
              captions[0]['caption']['base_caption'],
              model.isV5 ? 'character_mainoutfit' : 'character',
            );
            expect(
              captions[1]['caption']['base_caption'],
              model.isV5 ? 'costume' : 'style',
            );
            return http.Response.bytes(_pixel(), 200);
          }),
        );
        final images = StudioImages(
          items: [
            base,
            ref.copyWith(sameOutfit: true),
            ref.copyWith(
              type: model.isV5 ? ReferenceType.outfit : ReferenceType.style,
            ),
            vibe.copyWith(enabled: false),
          ],
        );
        final result = await api.generate(
          token: 'fixture',
          config: standard.copyWith(
            model: model,
            img2img: model.isV5
                ? const Img2ImgSettings(
                    strength: .3,
                    noise: 0,
                    colorCorrect: false,
                    extraNoiseSeed: 12,
                  )
                : null,
          ),
          images: images,
        );
        expect(result.single.seed, 42);
      }
    },
  );

  test('V4 encodes once per extraction level, V3 sends raw pixels', () async {
    final directory = await Directory.systemTemp.createTemp('studio_vectors');
    addTearDown(() => directory.delete(recursive: true));
    final calls = <String>[];
    final api = NovelAiImageService(
      vibeCache: VibeCache(directory: directory),
      client: MockClient((r) async {
        calls.add(r.url.path);
        final body = jsonDecode(r.body);
        if (r.url.path == '/ai/encode-vibe') {
          expect(body['model'], standard.model.id);
          expect(body['information_extracted'], .7);
          expect(body['image'], base64Encode(_pixel()));
          return http.Response.bytes([1, 2, 3], 201);
        }
        final p = body['parameters'];
        expect(body['action'], 'generate');
        if (body['model'] == NaiModel.v3Anime.id) {
          expect(p['reference_information_extracted_multiple'], [.7, .7]);
          expect(p['reference_image_multiple'].first, base64Encode(_pixel()));
          expect(p['reference_strength_multiple'], [.65, .65]);
        } else {
          expect(p['reference_image_multiple'], ['AQID', 'AQID']);
          expect(p['reference_strength_multiple'], [.5, .5]);
          expect(
            p.containsKey('reference_information_extracted_multiple'),
            false,
          );
        }
        return http.Response.bytes(_pixel(), 200);
      }),
    );
    final images = StudioImages(items: [vibe, _image(ImagePurpose.vibe)]);
    for (final model in [standard.model, standard.model, NaiModel.v3Anime]) {
      await api.generate(
        token: 'fixture',
        config: standard.copyWith(model: model),
        images: images,
      );
    }
    expect(calls, ['/ai/encode-vibe', ...List.filled(3, '/ai/generate-image')]);
  });

  test(
    'Invalid combinations fail before billing or any network request',
    () async {
      var sent = false;
      final api = NovelAiImageService(
        client: MockClient((r) async {
          sent = true;
          return http.Response('', 400);
        }),
      );
      for (final (cfg, images) in [
        (standard, [ref, vibe]),
        (standard, [ref.copyWith(type: ReferenceType.outfit)]),
        (standard.copyWith(model: NaiModel.v5Curated), [vibe]),
        (
          standard.copyWith(model: NaiModel.v5Full, v5Effort: V5Effort.medium),
          [ref],
        ),
        (standard, List.filled(17, vibe)),
      ]) {
        await expectLater(
          api.generate(
            token: 'fixture',
            config: cfg,
            images: StudioImages(items: images),
          ),
          throwsA(isA<NovelAiApiException>()),
        );
      }
      expect(sent, false);
      expect(
        NovelAiImageService.estimateBilling(
          standard,
          isOpus: true,
          images: StudioImages(items: [ref]),
        ).anlasCost,
        5,
      );
      expect(
        NovelAiImageService.estimateBilling(
          standard,
          isOpus: true,
          images: StudioImages(items: [vibe]),
          pendingEncodings: 0,
        ).anlasCost,
        0,
      );
      expect(
        NovelAiImageService.estimateBilling(
          standard,
          isOpus: true,
          images: StudioImages(items: [vibe]),
        ).anlasCost,
        2,
      );
      expect(
        NovelAiImageService.estimateBilling(
          standard.copyWith(nSamples: 2),
          isOpus: true,
          images: StudioImages(items: [ref]),
        ).usesClientQueueBatch,
        false,
      );
    },
  );

  testWidgets(
    'Narrow inspector follows the model, keeps disabled images and changes language',
    (tester) async {
      final c = AppController(storage: _Storage());
      addTearDown(c.dispose);
      c.updateConfig(
        standard.copyWith(model: NaiModel.v5Full, v5Effort: V5Effort.medium),
      );
      c.updateStudioImages(StudioImages(items: [base, ref]));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: SizedBox(
              width: 196,
              child: SingleChildScrollView(
                child: ListenableBuilder(
                  listenable: c,
                  builder: (_, _) => StudioImagesPanel(controller: c),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('优先相同服装'), findsOneWidget);
      await tester.tap(find.text('切换至 High'));
      await tester.pumpAndSettle();
      expect(c.config.isV5Medium, false);
      c.setLanguage(AppLanguage.en);
      c.updateConfig(c.config.copyWith(model: NaiModel.v45Full));
      await tester.pumpAndSettle();
      expect(find.text('Fidelity'), findsOneWidget);
      expect(find.byKey(const ValueKey('add-vibe')), findsOneWidget);
      c.updateStudioImages(c.studioImages.add(vibe));
      await tester.pumpAndSettle();
      expect(find.textContaining('Disable either'), findsOneWidget);
      c.updateStudioImages(
        c.studioImages.replace(ref, ref.copyWith(enabled: false)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Disable either'), findsNothing);
      expect(find.text('Information extracted'), findsOneWidget);
      expect(c.studioImages.items, hasLength(3));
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
