part of 'novelai_api.dart';

extension ImageEditMode on ImageTool {
  bool get paints => this == ImageTool.inpaint || this == ImageTool.outpaint;
  bool get usesGenerator => paints || this == ImageTool.enhance;

  NaiModel effectiveModel(NaiModel model) =>
      paints && model == NaiModel.v5Curated ? NaiModel.v45Curated : model;
}

/// Enhance uses an image-to-image pass. Ordinary sizes are resampled locally.
/// V5 Max sends the source-sized input and asks the server for the larger pass.
enum EnhanceScale {
  original('1×', 1),
  halfMore('1.5×', 1.5),
  doubleSize('2×', 2),
  maximum('Max', 0);

  const EnhanceScale(this.label, this.factor);
  final String label;
  final double factor;

  static const maxPixels = 3 * 1024 * 1024;

  (int, int) size(int width, int height) {
    int snap(double n) => max(64, (n / 64).round() * 64);
    if (this == maximum) {
      final s = min(
        4096 / max(width, height),
        sqrt(maxPixels / (width * height)),
      );
      return (
        max(64, (width * s / 64).floor() * 64),
        max(64, (height * s / 64).floor() * 64),
      );
    }
    return (snap(width * factor), snap(height * factor));
  }

  bool available(int width, int height, NaiModel model) {
    if (width <= 0 || height <= 0) return false;
    if (this == maximum && (!model.isV5 || width * height >= maxPixels * .8)) {
      return false;
    }
    final (w, h) = size(width, height);
    return w <= 4096 &&
        h <= 4096 &&
        w * h <= maxPixels &&
        (this == original || w * h > width * height);
  }
}

/// A one-shot tool operation never changes the Studio draft, its seed,
/// active preset, base image, role coordinates or batch preferences.
class ImageEditRequest {
  const ImageEditRequest({
    required this.tool,
    required this.bytes,
    required this.config,
    this.options = const ImageToolOptions(),
    this.references = const StudioImages(),
    this.canvas,
    this.strength = 1,
    this.noise = 0,
    this.scale = EnhanceScale.original,
  });

  final ImageTool tool;
  final Uint8List bytes;
  final GenerationConfig config;
  final ImageToolOptions options;
  final StudioImages references;
  final InpaintCanvas? canvas;
  final double strength;
  final double noise;
  final EnhanceScale scale;

  StudioImages get inputs => tool.usesGenerator
      ? references.withItems(
          references.active.where((e) => e.purpose != ImagePurpose.base),
        )
      : const StudioImages();

  GenerationConfig get effective {
    final model = tool.effectiveModel(config.model);
    final source = StudioImageCodec.pngSize(bytes);
    final size = tool == ImageTool.enhance && source != null
        ? (scale == EnhanceScale.maximum ? EnhanceScale.original : scale).size(
            source.$1,
            source.$2,
          )
        : null;
    return config.copyWith(
      model: model,
      nSamples: 1,
      clearImg2Img: true,
      clearSeed: tool == ImageTool.enhance,
      width: canvas?.width ?? size?.$1,
      height: canvas?.height ?? size?.$2,
      characters: canvas == null
          ? null
          : config.characters.map(canvas!.remap).toList(),
    );
  }

  int? estimate({
    required bool isOpus,
    required OpusUsage? usage,
    required int newEncodings,
    (int, int)? maskSize,
  }) {
    final src = StudioImageCodec.pngSize(bytes);
    if (src == null) return null;
    if (!tool.usesGenerator) {
      return options.estimatedAnlas(
        tool: tool,
        width: src.$1,
        height: src.$2,
        isOpus: isOpus,
      );
    }
    final maxPass = tool == ImageTool.enhance && scale == EnhanceScale.maximum;
    final size = maxPass ? scale.size(src.$1, src.$2) : maskSize;
    final cfg = effective.copyWith(width: size?.$1, height: size?.$2);
    if (tool.paints && canvas == null && maskSize == null) return null;
    final standard =
        isOpus && cfg.isSingleImageOpusStandardEligible && !maxPass;
    if (standard && cfg.model.isV5 && usage == null) return null;
    final waived = standard && (!cfg.model.isV5 || usage?.isNegative == false);
    final additional = inputs.extraPerImage(cfg.model) + newEncodings * 2;
    if (waived) return additional;
    // Same snapped dimensions as the request. Actual prices are set by NovelAI.
    final base =
        (cfg.width *
                cfg.height *
                (2.951823174884865e-6 +
                    cfg.effectiveSteps * 5.753298233447344e-7))
            .ceil();
    final weight = (cfg.model.isV5 ? 1.5 : 1.0) * (cfg.isV5Medium ? .58 : 1.0);
    return max(
          2,
          (base * weight * (tool == ImageTool.enhance ? strength : 1)).ceil(),
        ) +
        additional;
  }

  String? problem(bool zh) {
    final source = StudioImageCodec.pngSize(bytes);
    if (source == null) return zh ? '无法读取原图尺寸。' : 'Invalid source image.';
    if (!tool.usesGenerator) return null;
    if (tool == ImageTool.enhance &&
        !scale.available(source.$1, source.$2, config.model)) {
      return zh
          ? '增强后的尺寸超出模型限制，请缩小图片或选择其他倍率。'
          : 'Choose a smaller image or another enhancement scale.';
    }
    if (tool.paints && canvas == null) {
      return zh ? '请先选择重绘区域。' : 'Select an area to repaint first.';
    }
    if (!strength.isFinite ||
        strength < 0 ||
        strength > 1 ||
        !noise.isFinite ||
        noise < 0 ||
        noise > 1) {
      return zh ? '请检查强度与噪声。' : 'Check strength and noise.';
    }
    final cfg = effective;
    if (cfg.prompt.trim().isEmpty) return zh ? '请填写正向提示词。' : 'Enter a prompt.';
    if (cfg.characters.length > cfg.model.maxCharacters) {
      return zh
          ? '当前模型最多支持 ${cfg.model.maxCharacters} 个角色，请调整角色或更换模型。'
          : 'This model supports up to ${cfg.model.maxCharacters} characters. Change the model or remove roles.';
    }
    if (tool.paints && inputs.vibes.isNotEmpty) {
      return zh
          ? '重绘与扩图不能使用风格迁移，请停用参考图后继续。'
          : 'Disable Vibe Transfer for inpainting and outpainting.';
    }
    if (tool.paints && cfg.model.isV5 && inputs.precise.isNotEmpty) {
      return zh
          ? 'V5 重绘不支持精准参考，请停用参考图或改用 V4.5。'
          : 'Disable references or use V4.5 for inpainting with precise references.';
    }
    return inputs.problem(cfg, zh);
  }
}

extension ImageEditsApi on NovelAiImageService {
  Future<List<GeneratedImageResult>> editImage({
    required String token,
    required ImageEditRequest request,
    required bool zh,
  }) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw NovelAiApiException(
        zh ? '请先在「用量」页登录 NovelAI。' : 'Sign in to NovelAI in Account first.',
      );
    }
    final issue = request.problem(zh);
    if (issue != null) throw NovelAiApiException(issue);
    final tool = request.tool;
    if (!tool.usesGenerator) {
      return processImage(
        token: cleanToken,
        bytes: request.bytes,
        tool: tool,
        options: request.options,
        zh: zh,
      );
    }
    final cfg = request.effective;
    final randomSeed = cfg.seed ?? _random.nextInt(4294967295);
    final payload = buildPayload(cfg, resolvedSeed: randomSeed);
    final params = payload['parameters'] as Map<String, dynamic>;
    final canvas = request.canvas;

    if (tool.paints && canvas != null) {
      final expected = (canvas.width, canvas.height);
      if (StudioImageCodec.pngSize(canvas.image) != expected ||
          StudioImageCodec.pngSize(canvas.mask) != expected ||
          canvas.width % 64 != 0 ||
          canvas.height % 64 != 0 ||
          canvas.width > 4096 ||
          canvas.height > 4096 ||
          canvas.width * canvas.height > EnhanceScale.maxPixels) {
        throw NovelAiApiException(
          zh ? '底图与蒙版尺寸不符合重绘要求。' : 'Invalid image or mask size for inpainting.',
        );
      }
      final id = cfg.model == NaiModel.v4Curated
          ? 'nai-diffusion-4-curated'
          : cfg.resolvedApiModelId;
      payload['model'] = '$id-inpainting';
      payload['action'] = 'infill';
      params.addAll({
        'image': base64Encode(canvas.image),
        'mask': base64Encode(canvas.mask),
        'add_original_image': false,
        if (cfg.model.isV4Family) ...{
          'inpaintImg2ImgStrength': request.strength,
          'noise': 0.0,
          if (request.strength < 1)
            'img2img': {'strength': request.strength, 'color_correct': true},
        },
      });
    } else {
      final maxMode = request.scale == EnhanceScale.maximum;
      if (maxMode) {
        params['upscaled_enhance'] = true;
      } else if (StudioImages.allowsPrecise(cfg.model)) {
        // Keep any Text: suffix last and update both prompt representations.
        const correction = '-2::upscaled, blurry::';
        final prompt = payload['input'] as String;
        if (!prompt.contains(correction)) {
          final index =
              RegExp(
                r'(?:^|\s)text:',
                caseSensitive: false,
              ).firstMatch(prompt)?.start ??
              prompt.length;
          final before = prompt.substring(0, index).trimRight();
          final after = prompt.substring(index).trimLeft();
          final amended = [
            [if (before.isNotEmpty) before, correction].join(', '),
            if (after.isNotEmpty) after,
          ].join(' ');
          payload['input'] = amended;
          params['v4_prompt']['caption']['base_caption'] = amended;
        }
      }
      payload['action'] = 'img2img';
      final base = await StudioImageCodec.render(
        request.bytes,
        v5: cfg.model.isV5,
        outputSize: (cfg.width, cfg.height),
      );
      params.addAll({
        'image': base64Encode(base),
        'strength': request.strength,
        'noise': request.noise,
        'color_correct': true,
      });
    }

    if (request.inputs.active.isNotEmpty) {
      await _attachImages(payload, cfg, request.inputs, cleanToken);
    }
    final results = await _submitGeneration(
      cleanToken,
      cfg,
      payload,
      randomSeed,
      hasInput: true,
      zh: zh,
    );
    if (canvas == null || !tool.paints) return results;
    return [
      for (final result in results)
        GeneratedImageResult(
          bytes: await canvas.composite(result.bytes),
          seed: result.seed,
          createdAt: result.createdAt,
          modelId: result.modelId,
          width: canvas.outputWidth,
          height: canvas.outputHeight,
          prompt: result.prompt,
          negativePrompt: result.negativePrompt,
        ),
    ];
  }
}
