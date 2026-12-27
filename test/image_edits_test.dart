import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/image_tools.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/inpaint_codec.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/studio_image_codec.dart';

class _Memory extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Auth extends NovelAiAuthService {
  @override
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) async => AccountSubscription(
    tier: SubscriptionTier.tablet,
    active: true,
    fixedAnlas: 10,
    purchasedAnlas: 0,
    checkedAt: DateTime.now(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Uint8List png;
  late InpaintCanvas canvas;
  late NovelAiImageService service;
  final sent = <Map<String, dynamic>>[];
  setUpAll(() async {
    png = await StudioImageCodec.render(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      ),
      v5: false,
      outputSize: (128, 128),
    );
    canvas = InpaintCanvas(image: png, mask: png, width: 128, height: 128);
    service = NovelAiImageService(
      client: MockClient((r) async {
        expect(r.url.path, '/ai/generate-image');
        sent.add(jsonDecode(r.body) as Map<String, dynamic>);
        return http.Response.bytes(png, 200);
      }),
    );
  });
  setUp(sent.clear);
  const draft = GenerationConfig(
    prompt: 'sky Text: Hello',
    seed: 55,
    nSamples: 4,
  );
  Future<List<GeneratedImageResult>> run(ImageEditRequest request) =>
      service.editImage(token: 'mock', request: request, zh: false);

  test(
    'Infill selects the corresponding model and never submits the Studio batch',
    () async {
      for (final (model, effort, id) in [
        (
          NaiModel.v5Full,
          V5Effort.medium,
          'nai-diffusion-5-full-medium-inpainting',
        ),
        (NaiModel.v5Full, V5Effort.high, 'nai-diffusion-5-full-inpainting'),
        (
          NaiModel.v5Curated,
          V5Effort.high,
          'nai-diffusion-4-5-curated-inpainting',
        ),
        (
          NaiModel.v4Curated,
          V5Effort.high,
          'nai-diffusion-4-curated-inpainting',
        ),
        (NaiModel.v45Full, V5Effort.high, 'nai-diffusion-4-5-full-inpainting'),
      ]) {
        final result = await run(
          ImageEditRequest(
            tool: ImageTool.inpaint,
            bytes: png,
            config: draft.copyWith(model: model, v5Effort: effort),
            canvas: canvas,
            strength: .75,
          ),
        );
        final body = sent.last;
        expect(body['model'], id);
        expect(body['action'], 'infill');
        final params = body['parameters'];
        expect(params['mask'], base64Encode(png));
        expect(params['image'], base64Encode(png));
        expect(params['n_samples'], 1);
        expect(params['add_original_image'], isFalse);
        expect(params['img2img']['strength'], .75);
        expect(result.single.modelId, id);
        expect(result.single.width, 128);
      }
    },
  );

  test(
    'Unsafe combinations and mismatched masks stop before any upload',
    () async {
      for (final purpose in [ImagePurpose.precise, ImagePurpose.vibe]) {
        final references = StudioImages(
          items: [
            StudioImage(bytes: png, name: 'ref', purpose: purpose, strength: 1),
          ],
        );
        final request = ImageEditRequest(
          tool: ImageTool.outpaint,
          bytes: png,
          config: draft.copyWith(model: NaiModel.v5Full),
          canvas: canvas,
          references: references,
        );
        await expectLater(run(request), throwsA(isA<NovelAiApiException>()));
      }
      final invalid = InpaintCanvas(
        image: png,
        mask: png,
        width: 64,
        height: 128,
      );
      await expectLater(
        run(
          ImageEditRequest(
            tool: ImageTool.outpaint,
            bytes: png,
            config: draft,
            canvas: invalid,
          ),
        ),
        throwsA(isA<NovelAiApiException>()),
      );
      expect(sent, isEmpty);
    },
  );

  test(
    'Enhance resizes locally, keeps Text last, and Max lets the server resize',
    () async {
      final request = ImageEditRequest(
        tool: ImageTool.enhance,
        bytes: png,
        config: draft,
        scale: EnhanceScale.doubleSize,
        strength: .4,
        noise: .1,
      );
      expect(request.effective.seed, isNull);
      await run(request);
      final body = sent.last;
      expect(body['action'], 'img2img');
      final params = body['parameters'];
      expect(body['input'], endsWith('-2::upscaled, blurry:: Text: Hello'));
      expect(params['v4_prompt']['caption']['base_caption'], body['input']);
      expect(params['strength'], .4);
      expect(params['noise'], .1);
      expect(StudioImageCodec.pngSize(base64Decode(params['image'])), (
        256,
        256,
      ));
      await run(
        ImageEditRequest(
          tool: ImageTool.enhance,
          bytes: png,
          config: draft.copyWith(model: NaiModel.v5Full),
          scale: EnhanceScale.maximum,
        ),
      );
      expect(sent.last['parameters']['upscaled_enhance'], isTrue);
      expect(sent.last['parameters']['width'], 128);
      expect(sent.last['input'], isNot(contains('upscaled, blurry')));
    },
  );

  test('Tool runs once and archives to the Studio session without changing the draft', () async {
    final c = AppController(
      storage: _Memory(),
      authService: _Auth(),
      imageService: service,
    );
    addTearDown(c.dispose);
    c.updateArchiveConfig(c.archive.copyWith(autoSave: false));
    await c.loginWithToken('fixture');
    c.updateConfig(draft);
    final results = await c.runImageTool(
      ImageEditRequest(
        tool: ImageTool.outpaint,
        bytes: png,
        config: draft.copyWith(prompt: 'new sky'),
        canvas: canvas,
      ),
    );
    expect(sent, hasLength(1));
    expect(c.sessionResults.single, results.single);
    expect(c.usageEvents.single.count, 1);
    expect(c.usageEvents.single.modelId, endsWith('-inpainting'));
    expect(c.config.prompt, draft.prompt);
    expect(c.config.seed, 55);
    expect(c.config.nSamples, 4);
    expect(c.isGenerating, isFalse);
  });
}
