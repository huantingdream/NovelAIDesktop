import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../models/generation_models.dart';
import 'png_metadata.dart';

class NovelAiApiException implements Exception {
  const NovelAiApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class NovelAiImageService {
  NovelAiImageService({
    http.Client? client,
    this.imageBaseUrl = defaultImageBaseUrl,
  }) : _client = client ?? http.Client();

  static const String defaultImageBaseUrl = 'https://image.novelai.net';

  final http.Client _client;
  final String imageBaseUrl;
  final Random _random = Random.secure();

  /// Builds the NovelAI `/ai/generate-image` JSON payload, supporting V3, V4,
  /// V4.5, and V5 models along with multi-character coordinates.
  Map<String, dynamic> buildPayload(
    GenerationConfig config, {
    required int resolvedSeed,
  }) {
    final model = config.model;
    final cleanPrompt = config.prompt.trim();
    final cleanNegative = config.negativePrompt.trim();

    final params = <String, dynamic>{
      'params_version': model.paramsVersion,
      'width': config.width,
      'height': config.height,
      'scale': double.parse(config.scale.toStringAsFixed(2)),
      'sampler': config.sampler.id,
      'steps': config.steps,
      'n_samples': config.nSamples,
      'ucPreset': config.ucPreset,
      'qualityToggle': config.qualityToggle,
      'seed': resolvedSeed,
      'extra_noise_seed': resolvedSeed,
      'dynamic_thresholding': false,
      'controlnet_strength': 1.0,
      'legacy': false,
      'add_original_image': true,
      'cfg_rescale': double.parse(config.cfgRescale.toStringAsFixed(2)),
      'noise_schedule': config.noiseSchedule.id,
      'negative_prompt': cleanNegative,
    };

    if (model.isV4Family) {
      final activeRoles = config.characters
          .where(
            (c) => c.prompt.trim().isNotEmpty || c.negative.trim().isNotEmpty,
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
              'char_caption': c.negative.trim(),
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
              'uc': c.negative.trim(),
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
      'model': model.id,
      'action': 'generate',
      'parameters': params,
    };
  }

  /// Calls NovelAI `/ai/generate-image` and unpacks all returned PNG images.
  Future<List<GeneratedImageResult>> generate({
    required String token,
    required GenerationConfig config,
  }) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw const NovelAiApiException('请先在「账号与用量」页面登录或配置 Persistent API Token');
    }
    if (config.prompt.trim().isEmpty) {
      throw const NovelAiApiException('正向提示词不能为空');
    }

    final seed = config.seed ?? _random.nextInt(4294967295);
    final payload = buildPayload(config, resolvedSeed: seed);
    final base = imageBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/ai/generate-image');

    final response = await _client
        .post(
          uri,
          headers: {
            'Authorization': 'Bearer $cleanToken',
            'Content-Type': 'application/json',
            'Accept': '*/*',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 120));

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw NovelAiApiException(
        '认证失败 (${response.statusCode})，请检查账号登录或 Token 权限',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode == 402) {
      throw const NovelAiApiException(
        'Anlas 余额不足或订阅状态不支持当前参数 (402)',
        statusCode: 402,
      );
    }
    if (response.statusCode == 429) {
      throw const NovelAiApiException(
        '请求过于频繁或并发受限 (429)，请稍后再试',
        statusCode: 429,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw NovelAiApiException(
        '生图请求失败 (HTTP ${response.statusCode}): ${_extractError(response.body)}',
        statusCode: response.statusCode,
      );
    }

    final rawImages = unpackImageResponse(response.bodyBytes);
    if (rawImages.isEmpty) {
      throw const NovelAiApiException('接口未返回有效的图片数据');
    }

    final now = DateTime.now();
    return rawImages.map((bytes) {
      final parsed = PngMetadataParser.tryParse(bytes);
      return GeneratedImageResult(
        bytes: bytes,
        seed: parsed?.seed ?? seed,
        createdAt: now,
        modelId: config.model.id,
        width: parsed?.width ?? config.width,
        height: parsed?.height ?? config.height,
        prompt: config.prompt.trim(),
        negativePrompt: config.negativePrompt.trim(),
      );
    }).toList();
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
        if (content.isNotEmpty) {
          images.add(Uint8List.fromList(content));
        }
      }
      return images;
    }

    return const [];
  }

  /// Estimates Anlas cost for UI preview (exact billing is decided by NovelAI).
  static int estimateAnlasCost(
    GenerationConfig config, {
    required bool isOpus,
  }) {
    if (isOpus &&
        config.isOpusFreeEligible &&
        !config.smea &&
        !config.smeaDyn) {
      return 0;
    }
    final pixels = config.width * config.height;
    final perImage = max(
      2,
      ((pixels / (832 * 1216)) * (config.steps / 28.0) * 17).round(),
    );
    return perImage * config.nSamples;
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
