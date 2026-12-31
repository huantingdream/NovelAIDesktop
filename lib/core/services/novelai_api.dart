import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../models/account_models.dart';
import '../models/generation_models.dart';
import '../models/image_tools.dart';
import '../models/studio_images.dart';
import 'inpaint_codec.dart';
import 'png_metadata.dart';
import 'studio_image_codec.dart';
import 'v5_prompt.dart';
import 'vibe_cache.dart';

part 'image_edits.dart';
part 'image_tools_api.dart';

class NovelAiApiException implements Exception {
  const NovelAiApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

enum GenerationBillingKind {
  /// Opus on V4.5 / V4 / V3 within standard size & steps: unlimited free.
  opusUnlimitedFree,

  /// Opus on V5 within standard size & steps: consumes recharging free quota (falls back to Anlas if depleted).
  opusQuotaFree,

  /// Consumes Anlas directly (non-Opus, or exceeds standard size/steps/samples/SMEA).
  paidAnlas,
}

class GenerationBillingEstimate {
  const GenerationBillingEstimate({
    required this.kind,
    required this.anlasCost,
    required this.zhBadge,
    required this.enBadge,
    required this.zhNote,
    required this.enNote,
    this.usesClientQueueBatch = false,
  });

  final GenerationBillingKind kind;
  final int anlasCost;
  final String zhBadge;
  final String enBadge;
  final String zhNote;
  final String enNote;
  final bool usesClientQueueBatch;

  String badge(bool zh) => zh ? zhBadge : enBadge;
  String note(bool zh) => zh ? zhNote : enNote;
}

class NovelAiImageService {
  NovelAiImageService({
    http.Client? client,
    VibeCache? vibeCache,
    this.imageBaseUrl = defaultImageBaseUrl,
    this.zh = true,
  }) : _ownsClient = client == null,
       _client = client ?? http.Client(),
       vibeCache = vibeCache ?? VibeCache();

  static const String defaultImageBaseUrl = 'https://image.novelai.net';

  final bool _ownsClient;
  final http.Client _client;
  final VibeCache vibeCache;
  final String imageBaseUrl;
  final bool zh;

  void close() {
    if (_ownsClient) _client.close();
  }

  final Random _random = Random.secure();
  int _generationRequests = 0;

  /// Includes paid encodings and image tools, even if the response is lost.
  int get generationRequests => _generationRequests;

  Future<http.Response> _postGeneration(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
  }) {
    final pending = _client.post(uri, headers: headers, body: body);
    _generationRequests++;
    return pending;
  }

  /// Builds the NovelAI `/ai/generate-image` JSON payload, supporting V3, V4,
  /// V4.5, and V5 models along with multi-character coordinates.
  Map<String, dynamic> buildPayload(
    GenerationConfig config, {
    required int resolvedSeed,
  }) {
    final model = config.model;
    final cleanPrompt = model.isV5
        ? V5Prompt.positive(config)
        : config.prompt.trim();
    final cleanNegative = model.isV5
        ? V5Prompt.negative(config)
        : config.negativePrompt.trim();
    if (config.characters.length > model.maxCharacters) {
      throw NovelAiApiException(
        '${model.shortLabel} 最多支持 ${model.maxCharacters} 个角色，请调整角色或切换模型。',
      );
    }

    final params = <String, dynamic>{
      'params_version': model.paramsVersion,
      'width': config.width,
      'height': config.height,
      'scale': double.parse(config.scale.toStringAsFixed(2)),
      'sampler': config.effectiveSampler.id,
      'steps': config.effectiveSteps,
      'n_samples': config.nSamples,
      if (model.isV5) ...{
        'ucPresetId': config.v5UcPresetId,
        'qualityPresetId': config.qualityToggle
            ? config.v5Quality.name
            : 'none',
        'tag_hint_qt': 1,
        'tag_hint_uc_preset': 2,
        'tag_hint_transparent_background': config.transparentBackground,
        'straight_alpha': true,
      } else ...{
        'ucPreset': config.effectiveUcPreset,
        'qualityToggle': config.qualityToggle,
      },
      'seed': resolvedSeed,
      'extra_noise_seed': resolvedSeed,
      'dynamic_thresholding': false,
      'controlnet_strength': 1.0,
      'legacy': false,
      'add_original_image': true,
      'cfg_rescale': config.isV5Medium
          ? 0.0
          : double.parse(config.cfgRescale.toStringAsFixed(2)),
      'noise_schedule': config.noiseSchedule.id,
      'negative_prompt': cleanNegative,
    };

    if (model.isV4Family) {
      final activeRoles = config.characters
          .where(
            (c) =>
                c.prompt.trim().isNotEmpty ||
                (!config.isV5Medium && c.negative.trim().isNotEmpty),
          )
          .toList();

      final posCharCaptions = activeRoles
          .map(
            (c) => {
              'char_caption': c.prompt.trim(),
              'centers': [
                {
                  'x': double.parse((c.x / 100.0).toStringAsFixed(2)),
                  'y': double.parse((c.y / 100.0).toStringAsFixed(2)),
                },
              ],
            },
          )
          .toList();

      final negCharCaptions = activeRoles
          .map(
            (c) => {
              'char_caption': config.isV5Medium ? '' : c.negative.trim(),
              'centers': [
                {
                  'x': double.parse((c.x / 100.0).toStringAsFixed(2)),
                  'y': double.parse((c.y / 100.0).toStringAsFixed(2)),
                },
              ],
            },
          )
          .toList();

      params['legacy_v3_extend'] = false;
      params['legacy_uc'] = false;
      params['use_coords'] = config.useCoords;
      params['prefer_brownian'] = true;
      params['deliberate_euler_ancestral_bug'] = false;
      params['skip_cfg_above_sigma'] = config.varietyPlus ? 19.0 : null;
      params['characterPrompts'] = activeRoles
          .map(
            (c) => {
              'prompt': c.prompt.trim(),
              'uc': config.isV5Medium ? '' : c.negative.trim(),
              'center': {
                'x': double.parse((c.x / 100.0).toStringAsFixed(2)),
                'y': double.parse((c.y / 100.0).toStringAsFixed(2)),
              },
              'enabled': true,
            },
          )
          .toList();
      params['v4_prompt'] = {
        'caption': {
          'base_caption': cleanPrompt,
          'char_captions': posCharCaptions,
        },
        'use_coords': config.useCoords,
        'use_order': true,
      };
      params['v4_negative_prompt'] = {
        'caption': {
          'base_caption': cleanNegative,
          'char_captions': negCharCaptions,
        },
        'legacy_uc': false,
      };
    } else {
      params['sm'] = config.smea;
      params['sm_dyn'] = config.smea && config.smeaDyn;
    }

    return {
      'input': cleanPrompt,
      'model': config.resolvedApiModelId,
      'action': 'generate',
      'parameters': params,
    };
  }

  /// Calls NovelAI `/ai/generate-image` and unpacks all returned PNG images.
  Future<List<GeneratedImageResult>> generate({
    required String token,
    required GenerationConfig config,
    StudioImages images = const StudioImages(),
  }) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw NovelAiApiException(
        zh
            ? '请先在「账号与用量」页面登录或配置 Persistent API Token'
            : 'Sign in or configure a Persistent API Token in Account first.',
      );
    }
    if (config.prompt.trim().isEmpty) {
      throw NovelAiApiException(
        zh ? '正向提示词不能为空' : 'Positive prompt cannot be empty.',
      );
    }

    final seed = config.seed ?? _random.nextInt(4294967295);
    final payload = buildPayload(config, resolvedSeed: seed);
    if (images.active.isNotEmpty) {
      await _attachImages(payload, config, images, cleanToken);
    }
    return _submitGeneration(
      cleanToken,
      config,
      payload,
      seed,
      hasInput: images.active.isNotEmpty,
      zh: zh,
    );
  }

  Future<List<GeneratedImageResult>> _submitGeneration(
    String cleanToken,
    GenerationConfig config,
    Map<String, dynamic> payload,
    int seed, {
    required bool hasInput,
    bool zh = true,
  }) async {
    final base = imageBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/ai/generate-image');

    final http.Response response;
    try {
      response = await _postGeneration(
        uri,
        headers: {
          'Authorization': 'Bearer $cleanToken',
          'Content-Type': 'application/json',
          'Accept': '*/*',
        },
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 120));
    } on TimeoutException {
      throw NovelAiApiException(
        zh
            ? '生图请求超时。请先核对用量，避免重复扣费。'
            : 'Generation timed out. Check your balance before retrying.',
      );
    } on http.ClientException {
      throw NovelAiApiException(
        zh ? '无法连接生图服务，请检查网络或接口地址。' : 'Cannot reach the image service. Check the connection and endpoint.',
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw NovelAiApiException(
        zh
            ? '认证失败 (${response.statusCode})，请检查账号登录或 Token 权限'
            : 'Access denied. Check your login and token permissions.',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode == 402) {
      throw NovelAiApiException(
        zh
            ? 'Anlas 余额不足或订阅状态不支持当前参数 (402)'
            : 'Insufficient Anlas or subscription access (402).',
        statusCode: 402,
      );
    }
    if (response.statusCode == 429) {
      throw NovelAiApiException(
        zh
            ? '请求过于频繁或并发受限 (429)，请稍后再试'
            : 'Too many requests. Try again later (429).',
        statusCode: 429,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      throw NovelAiApiException(
        hasInput
            ? (zh
                  ? '生图请求失败 (HTTP ${response.statusCode})，请检查模型、图片与参数。'
                  : 'Generation failed (HTTP ${response.statusCode}). Check the model, image and settings.')
            : (zh
                  ? '生图请求失败 (HTTP ${response.statusCode}): ${_extractError(body)}'
                  : 'Generation failed (HTTP ${response.statusCode}): ${_extractError(body)}'),
        statusCode: response.statusCode,
      );
    }

    final rawImages = unpackImageResponse(response.bodyBytes);
    if (rawImages.isEmpty) {
      throw NovelAiApiException(
        zh ? '接口未返回有效的图片数据' : 'No valid images received.',
      );
    }

    final now = DateTime.now();
    return rawImages.map((bytes) {
      final parsed = PngMetadataParser.tryParse(bytes);
      final size = StudioImageCodec.pngSize(bytes);
      return GeneratedImageResult(
        bytes: bytes,
        seed: parsed?.seed ?? seed,
        createdAt: now,
        modelId: payload['model'] as String,
        width: size?.$1 ?? parsed?.width ?? config.width,
        height: size?.$2 ?? parsed?.height ?? config.height,
        prompt: config.prompt.trim(),
        negativePrompt: config.isV5Medium ? '' : config.negativePrompt.trim(),
      );
    }).toList();
  }

  Future<Uint8List> _encodeVibe(
    StudioImage item,
    NaiModel model,
    String token,
  ) async {
    final base = imageBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final http.Response response;
    try {
      response = await _postGeneration(
        Uri.parse('$base/ai/encode-vibe'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          'Accept': 'application/binary',
        },
        body: jsonEncode({
          'model': model.id,
          'image': base64Encode(item.bytes),
          'information_extracted': item.information,
        }),
      ).timeout(const Duration(seconds: 120));
    } on TimeoutException {
      throw const NovelAiApiException('风格编码请求超时，请先核对 Anlas 用量后再重试。');
    } on http.ClientException {
      throw const NovelAiApiException('无法连接风格编码服务，请检查网络或接口地址。');
    }
    final type = response.headers['content-type'] ?? '';
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        response.bodyBytes.isEmpty ||
        type.contains('json') ||
        type.startsWith('text/')) {
      throw NovelAiApiException(
        '风格编码失败 (HTTP ${response.statusCode})，请检查图片、模型和 Anlas 余额。',
        statusCode: response.statusCode,
      );
    }
    return response.bodyBytes;
  }

  Future<void> _attachImages(
    Map<String, dynamic> payload,
    GenerationConfig config,
    StudioImages images,
    String token,
  ) async {
    final issue = images.problem(config, true);
    if (issue != null) throw NovelAiApiException(issue);
    final params = payload['parameters'] as Map<String, dynamic>;
    final model = config.model;
    final base = images.base;
    if (base != null) {
      final pixels = await StudioImageCodec.render(
        base.bytes,
        v5: model.isV5,
        outputSize: (config.width, config.height),
      );
      payload['action'] = 'img2img';
      params.addAll({
        'image': base64Encode(pixels),
        'strength': config.img2img?.strength ?? base.strength,
        'noise': config.img2img?.noise ?? base.noise,
        'color_correct': config.img2img?.colorCorrect ?? base.colorCorrect,
        'extra_noise_seed': ?config.img2img?.extraNoiseSeed,
      });
    }
    final refs = images.precise;
    if (refs.isNotEmpty) {
      final pictures = <String>[];
      // Process large references one at a time to bound decoded pixel memory.
      for (final ref in refs) {
        final png = await StudioImageCodec.render(ref.bytes, v5: model.isV5);
        pictures.add(base64Encode(png));
      }
      params.addAll({
        'director_reference_images': pictures,
        'director_reference_descriptions': [
          for (final ref in refs)
            {
              'caption': {
                'base_caption': ref.type.caption(
                  v5: model.isV5,
                  sameOutfit: ref.sameOutfit,
                ),
                'char_captions': <Object>[],
              },
            },
        ],
        'director_reference_strength_values': [
          for (final ref in refs) ref.strength,
        ],
        'director_reference_secondary_strength_values': [
          for (final ref in refs) model.isV5 ? 0.0 : 1.0 - ref.fidelity,
        ],
        'director_reference_information_extracted': List.filled(
          refs.length,
          1.0,
        ),
      });
    }
    final vibes = images.vibes;
    if (vibes.isEmpty) return;
    final vectors = <String>[];
    for (final vibe in vibes) {
      final bytes = model.isV4Family
          ? await vibeCache.resolve(
              vibe,
              model,
              imageBaseUrl,
              () => _encodeVibe(vibe, model, token),
            )
          : vibe.bytes;
      vectors.add(base64Encode(bytes));
    }
    params.addAll({
      'reference_image_multiple': vectors,
      'reference_strength_multiple': images.vibeWeights(model),
      if (!model.isV4Family)
        'reference_information_extracted_multiple': [
          for (final v in vibes) v.information,
        ],
    });
  }

  /// Extracts PNG image buffers from a NovelAI ZIP archive or raw PNG response.
  static List<Uint8List> unpackImageResponse(Uint8List bytes) {
    if (bytes.length < 8) return const [];

    // Direct PNG signature: 89 50 4E 47 0D 0A 1A 0A
    if (PngMetadataParser.isPng(bytes)) {
      return [bytes];
    }

    // ZIP signature: 50 4B 03 04
    if (bytes[0] == 0x50 && bytes[1] == 0x4B) {
      final archive = ZipDecoder().decodeBytes(bytes);
      final images = <Uint8List>[];
      for (final file in archive) {
        if (!file.isFile) continue;
        final content = file.content;
        if (PngMetadataParser.isPng(content)) {
          images.add(Uint8List.fromList(content));
        }
      }
      return images;
    }

    return const [];
  }

  /// Shared single-image Anlas estimator aligned with NovelAI's linear step
  /// pricing, V5 multipliers, and optional enhance strength scaling.
  static int estimateSingleImageAnlas({
    required int width,
    required int height,
    required int steps,
    required NaiModel model,
    required bool isV5Medium,
    double strengthMultiplier = 1.0,
  }) {
    final base =
        (width * height * (2.951823174884865e-6 + steps * 5.753298233447344e-7))
            .ceil();
    final weight = (model.isV5 ? 1.5 : 1.0) * (isV5Medium ? 0.58 : 1.0);
    return max(2, (base * weight * strengthMultiplier).ceil());
  }

  /// Estimates Anlas cost and model-specific Opus free policy for UI preview.
  static GenerationBillingEstimate estimateBilling(
    GenerationConfig config, {
    required bool isOpus,
    OpusUsage? usage,
    StudioImages images = const StudioImages(),
    int? pendingEncodings,
  }) {
    if (images.active.isNotEmpty) {
      final base = estimateBilling(
        config.copyWith(batchMode: BatchGenerationMode.native),
        isOpus: isOpus,
        usage: usage,
      );
      final perImage = images.extraPerImage(config.model);
      final encodings =
          pendingEncodings ??
          (config.model.isV4Family
              ? images.vibes.where((e) => e.encodedFor == null).length
              : 0);
      final extra = perImage * config.nSamples + encodings * 2;
      if (extra == 0) return base;
      final total = base.anlasCost + extra;
      final mayEncode = encodings > 0;
      return GenerationBillingEstimate(
        kind: GenerationBillingKind.paidAnlas,
        anlasCost: total,
        zhBadge: '~$total Anlas',
        enBadge: '~$total Anlas',
        zhNote: mayEncode
            ? '含风格编码最多 ${encodings * 2} Anlas，已缓存的编码不重复计费'
            : '含参考图附加费 ${perImage * config.nSamples} Anlas，实际以服务端为准',
        enNote: mayEncode
            ? 'Includes up to ${encodings * 2} Anlas for uncached vibes'
            : 'Includes ${perImage * config.nSamples} Anlas in reference fees',
      );
    }
    final pixels = config.width * config.height;
    final baseSteps = config.effectiveSteps;
    final perImage = estimateSingleImageAnlas(
      width: config.width,
      height: config.height,
      steps: baseSteps,
      model: config.model,
      isV5Medium: config.isV5Medium,
    );
    final rawAnlas = perImage * config.nSamples;

    final smeaBlocking =
        !config.model.isV4Family && (config.smea || config.smeaDyn);

    // 1. Multi-image client queue batch (Opus unlimited-free models only!)
    if (config.usesClientQueueBatch(isOpus: isOpus)) {
      return GenerationBillingEstimate(
        kind: GenerationBillingKind.opusUnlimitedFree,
        anlasCost: 0,
        usesClientQueueBatch: true,
        zhBadge: 'Opus 免费连出 ×${config.nSamples}',
        enBadge: 'Opus Free ×${config.nSamples}',
        zhNote: '客户端逐张连出 ${config.nSamples} 张（每张单发），全程 Opus 无限免费（0 Anlas）',
        enNote:
            'Client sequential queue (${config.nSamples}×1): unlimited free on Opus (0 Anlas)',
      );
    }

    // 2. Single-image Opus standard generation
    if (isOpus &&
        config.nSamples == 1 &&
        config.isSingleImageOpusStandardEligible) {
      if (config.model.opusFreePolicy == OpusFreePolicy.rechargingQuota) {
        // The API rounds the displayed percent. Only isNegative says that
        // quota cannot be used, including when extra usage is present.
        if (usage?.isNegative == true) {
          return GenerationBillingEstimate(
            kind: GenerationBillingKind.paidAnlas,
            anlasCost: rawAnlas,
            zhBadge: '~$rawAnlas Anlas',
            enBadge: '~$rawAnlas Anlas',
            zhNote: 'V5 额度暂不可用，预计消耗约 $rawAnlas Anlas，实际以服务端结算为准',
            enNote: 'V5 quota unavailable. Estimated cost: ~$rawAnlas Anlas.',
          );
        }
        if (usage != null) {
          final extra = usage.purchasedPercent;
          return GenerationBillingEstimate(
            kind: GenerationBillingKind.opusQuotaFree,
            anlasCost: 0,
            zhBadge: 'V5 余 ${usage.percent}%',
            enBadge: 'V5 ${usage.percent}%',
            zhNote:
                'V5 常规剩余 ${usage.percent}%${extra > 0 ? '，额外 $extra%' : ''}。额度不足时会扣 Anlas',
            enNote:
                'V5 ${usage.percent}% left${extra > 0 ? ', $extra% extra' : ''}. Anlas apply if depleted.',
          );
        }
        return GenerationBillingEstimate(
          kind: GenerationBillingKind.opusQuotaFree,
          anlasCost: 0,
          zhBadge: config.isV5Medium ? 'V5 Medium 额度' : 'V5 免费额度',
          enBadge: config.isV5Medium ? 'V5 Med Quota' : 'V5 Quota',
          zhNote: config.isV5Medium
              ? 'V5 Medium（14 步蒸馏）优先消耗 Opus 自动恢复额度（约省 42%），用尽后扣 Anlas'
              : 'V5 High 标准图优先消耗 Opus 自动恢复免费额度，用尽后按 Anlas 计费',
          enNote: config.isV5Medium
              ? 'V5 Medium (14 steps) uses ~42% less Opus recharging quota; Anlas if depleted'
              : 'Uses Opus recharging V5 free quota first; Anlas if depleted',
        );
      }
      return const GenerationBillingEstimate(
        kind: GenerationBillingKind.opusUnlimitedFree,
        anlasCost: 0,
        zhBadge: 'Opus 无限免费',
        enBadge: 'Opus Unlimited',
        zhNote: '当前模型在 ≤1024² · ≤28 步单张下享 Opus 无限免费',
        enNote: 'Unlimited free on Opus (<=1024x1024, <=28 steps, 1 image)',
      );
    }

    // 3. Paid Anlas (including automatic native batch fallback)
    final isBatch = config.nSamples > 1;
    final reasonsZh = <String>[];
    final reasonsEn = <String>[];
    if (isOpus) {
      if (isBatch &&
          config.model.opusFreePolicy == OpusFreePolicy.rechargingQuota) {
        reasonsZh.add('V5 需消耗额度/积分');
        reasonsEn.add('V5 uses quota/Anlas');
      }
      if (pixels > 1024 * 1024) {
        reasonsZh.add('分辨率超 1024²');
        reasonsEn.add('>1024²');
      }
      if (baseSteps > 28) {
        reasonsZh.add('步数 >28');
        reasonsEn.add('>28 steps');
      }
      if (smeaBlocking) {
        reasonsZh.add('开启 SMEA');
        reasonsEn.add('SMEA on');
      }
      if (isBatch &&
          config.batchMode == BatchGenerationMode.native &&
          reasonsZh.isEmpty) {
        reasonsZh.add('已选原生批量');
        reasonsEn.add('native batch');
      }
    }

    final zhBadge = isBatch ? '原生批量 · ~$rawAnlas Anlas' : '~$rawAnlas Anlas';
    final enBadge = isBatch ? 'Native · ~$rawAnlas Anlas' : '~$rawAnlas Anlas';
    final String zhNote;
    final String enNote;
    if (isBatch) {
      if (!isOpus) {
        zhNote = '当前订阅批量生图自动使用原生并发，预计消耗约 $rawAnlas Anlas';
        enNote = 'Native batch (~$rawAnlas Anlas on current subscription)';
      } else if (config.batchMode == BatchGenerationMode.native &&
          config.isSingleImageOpusUnlimitedEligible) {
        zhNote = '已切换原生并发批量（速度更快），预计消耗约 $rawAnlas Anlas';
        enNote = 'Native parallel batch selected (~$rawAnlas Anlas)';
      } else {
        zhNote = '因${reasonsZh.join(" / ")}，批量已自动调用原生并发（约 $rawAnlas Anlas）';
        enNote =
            'Auto native batch (${reasonsEn.join(", ")}) · ~$rawAnlas Anlas';
      }
    } else {
      zhNote = isOpus && reasonsZh.isNotEmpty
          ? '因${reasonsZh.join(" / ")}，本次将消耗约 $rawAnlas Anlas'
          : '预计消耗约 $rawAnlas Anlas（实际以 NovelAI 结算为准）';
      enNote = isOpus && reasonsEn.isNotEmpty
          ? 'Charges ~$rawAnlas Anlas (${reasonsEn.join(", ")})'
          : 'Estimated ~$rawAnlas Anlas';
    }

    return GenerationBillingEstimate(
      kind: GenerationBillingKind.paidAnlas,
      anlasCost: rawAnlas,
      zhBadge: zhBadge,
      enBadge: enBadge,
      zhNote: zhNote,
      enNote: enNote,
    );
  }

  /// A stale or absent V5 reading cannot confirm a zero-cost generation.
  static int? estimateAnlasCost(
    GenerationConfig config, {
    required bool isOpus,
    OpusUsage? usage,
    StudioImages images = const StudioImages(),
    int? newEncodings,
  }) {
    final estimate = estimateBilling(
      config,
      isOpus: isOpus,
      usage: usage,
      images: images,
      pendingEncodings: newEncodings,
    );
    if (usage == null && estimate.kind == GenerationBillingKind.opusQuotaFree) {
      return null;
    }
    return estimate.anlasCost;
  }

  static String _extractError(String body) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map) {
        final msg = parsed['message'] ?? parsed['error'] ?? parsed['detail'];
        if (msg != null) return msg.toString();
      }
    } catch (_) {}
    final trimmed = body.trim();
    return trimmed.length > 200 ? '${trimmed.substring(0, 200)}...' : trimmed;
  }
}
