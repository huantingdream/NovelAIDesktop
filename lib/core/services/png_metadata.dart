import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import '../models/gallery_models.dart';
import '../models/generation_fields.dart';
import '../models/generation_models.dart';

/// Pure-Dart PNG metadata reader supporting NovelAI V3 / V4 / V4.5 / V5
/// (`tEXt`, `iTXt`, and `zTXt` chunks).
abstract final class PngMetadataParser {
  static const List<int> _pngSig = [
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ];

  static bool isPng(Uint8List bytes) {
    if (bytes.length < _pngSig.length) return false;
    for (var i = 0; i < _pngSig.length; i++) {
      if (bytes[i] != _pngSig[i]) return false;
    }
    return true;
  }

  static ParsedPngMeta? tryParse(Uint8List bytes) {
    try {
      return parse(bytes);
    } catch (_) {
      return null;
    }
  }

  static ParsedPngMeta parse(Uint8List bytes) {
    if (!isPng(bytes)) {
      throw const FormatException('仅支持解析 PNG 原图');
    }
    final chunks = readTextChunks(bytes);
    final commentRaw = chunks['Comment'];
    Map<String, dynamic> comment = const {};
    if (commentRaw != null && commentRaw.isNotEmpty) {
      final parsed = jsonDecode(commentRaw);
      if (parsed is Map<String, dynamic>) {
        comment = parsed;
      }
    }

    final hasAny =
        commentRaw != null ||
        (chunks['Description']?.isNotEmpty ?? false) ||
        (chunks['Source']?.isNotEmpty ?? false);
    if (!hasAny) {
      throw const FormatException('未在图片中检测到 NovelAI 元数据（可能已被压缩或非原图）');
    }

    final parameters = _map(comment['parameters']);
    final data = parameters.isEmpty ? comment : {...comment, ...parameters};
    final params = GenerationFields(data);
    final source = chunks['Source'] ?? '';
    final modelId = params.text('model') ?? chunks['Model'] ?? '';
    final model = modelFromSource(modelId) ?? modelFromSource(source);
    final medium =
        '$modelId $source'.toLowerCase().contains('medium') ||
        const {'93F4BD30', '70AB5786'}.contains(_sourceCode(source));
    final v4Prompt = _map(data['v4_prompt']);
    final v4PosCap = _map(v4Prompt['caption']);
    final v4NegCap = _map(_map(data['v4_negative_prompt'])['caption']);
    final prompt =
        GenerationFields(v4PosCap).text('base_caption') ??
        params.text('prompt') ??
        params.text('input') ??
        chunks['Description'];
    final negative =
        GenerationFields(v4NegCap).text('base_caption') ??
        params.text('uc') ??
        params.text('negative_prompt');

    final posChars = _list(v4PosCap['char_captions']);
    final negChars = _list(v4NegCap['char_captions']);
    final legacy = _list(data['characterPrompts'] ?? data['character_prompts']);
    final hasCaptions = posChars != null || negChars != null;
    final posCount = posChars?.length ?? 0;
    final negCount = negChars?.length ?? 0;
    final roleCount = hasCaptions
        ? (posCount > negCount ? posCount : negCount)
        : (legacy?.length ?? 0);
    final characters = <CharacterPrompt>[];
    var hasCustomCoord = false;
    final limit = model?.maxCharacters ?? NaiModel.v5Full.maxCharacters;
    for (var i = 0; i < roleCount && characters.length < limit; i++) {
      final pc = _map(posChars?.elementAtOrNull(i));
      final nc = _map(negChars?.elementAtOrNull(i));
      final old = _map(legacy?.elementAtOrNull(i));
      if (!hasCaptions && old['enabled'] == false) continue;
      final center = _map(
        _list(pc['centers'])?.firstOrNull ??
            _list(nc['centers'])?.firstOrNull ??
            old['center'],
      );
      final x = _toCoordPercent(center['x']);
      final y = _toCoordPercent(center['y']);
      if (x != 50 || y != 50) hasCustomCoord = true;
      characters.add(
        CharacterPrompt(
          name: '角色 #${characters.length + 1}',
          prompt:
              GenerationFields(pc).text('char_caption') ??
              GenerationFields(old).text('prompt') ??
              '',
          negative:
              GenerationFields(nc).text('char_caption') ??
              GenerationFields(old).text('uc') ??
              '',
          x: x,
          y: y,
        ),
      );
    }

    final useCoords =
        GenerationFields(v4Prompt).useCoords ??
        params.useCoords ??
        hasCustomCoord;
    final v5Quality =
        params.v5Quality ??
        (model?.isV5 == true ? _qualitySuffix(prompt) : null);
    return ParsedPngMeta(
      title: chunks['Title'] ?? '',
      source: source,
      software: chunks['Software'] ?? '',
      generationTime: chunks['Generation time'] ?? '',
      prompt: prompt,
      negative: negative,
      modelLabel: model?.label ?? '',
      v5Effort: model == NaiModel.v5Full
          ? (medium ? V5Effort.medium : params.v5Effort ?? V5Effort.high)
          : model?.isV5 == true
          ? V5Effort.high
          : params.v5Effort,
      v5Quality: v5Quality,
      transparentBackground: params.transparentBackground,
      img2img: params.img2img,
      sampler: _mapSampler(params.text('sampler')),
      noiseSchedule: params.noiseSchedule,
      width: params.integer('width'),
      height: params.integer('height'),
      steps: params.integer('steps'),
      scale: params.number('scale') ?? params.number('guidance'),
      cfgRescale: params.cfgRescale,
      nSamples: params.nSamples,
      seed: params.integer('seed'),
      // Rendered captions may already contain generated tags. Numeric
      // tag_hint_* values are not the UI quality / UC preset identifiers.
      qualityToggle:
          params.qualityToggle ?? (prompt == null ? null : v5Quality != null),
      ucPreset: params.ucPreset ?? (negative == null ? null : 3),
      smea: params.smea,
      smeaDyn: params.smeaDyn,
      varietyPlus: params.varietyPlus,
      useCoords: useCoords,
      characters: hasCaptions || legacy != null ? characters : null,
      rawComment: comment,
    );
  }

  static const int _maxDecompressedTextBytes = 4 * 1024 * 1024;

  static Uint8List _inflateBounded(Uint8List data) {
    final builder = BytesBuilder(copy: false);
    final sink = ByteConversionSink.withCallback((bytes) {
      if (builder.length + bytes.length > _maxDecompressedTextBytes) {
        throw const FormatException('PNG text chunk exceeds size limit');
      }
      builder.add(bytes);
    });
    final decoder = zlib.decoder.startChunkedConversion(sink);
    const step = 16384;
    for (var offset = 0; offset < data.length; offset += step) {
      final end = (offset + step < data.length) ? offset + step : data.length;
      decoder.add(Uint8List.sublistView(data, offset, end));
    }
    decoder.close();
    return builder.takeBytes();
  }

  static Map<String, String> readTextChunks(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    final out = <String, String>{};
    var i = 8;
    while (i + 12 <= bytes.length) {
      final len = view.getUint32(i, Endian.big);
      if (len > bytes.length - i - 12) break;
      final b0 = bytes[i + 4];
      final b1 = bytes[i + 5];
      final b2 = bytes[i + 6];
      final b3 = bytes[i + 7];

      // IEND -> stop scanning immediately.
      if (b0 == 0x49 && b1 == 0x45 && b2 == 0x4E && b3 == 0x44) {
        break;
      }

      // Skip IDAT and all non-text chunks without allocating or copying bytes!
      final isText = b0 == 0x74 && b1 == 0x45 && b2 == 0x58 && b3 == 0x74;
      final isITxt = b0 == 0x69 && b1 == 0x54 && b2 == 0x58 && b3 == 0x74;
      final isZTxt = b0 == 0x7A && b1 == 0x54 && b2 == 0x58 && b3 == 0x74;
      if ((!isText && !isITxt && !isZTxt) || len >= 4000000) {
        i += 12 + len;
        continue;
      }

      final data = Uint8List.sublistView(bytes, i + 8, i + 8 + len);
      if (isText) {
        final zero = data.indexOf(0);
        if (zero > 0) {
          final key = latin1.decode(Uint8List.sublistView(data, 0, zero));
          final val = utf8.decode(
            Uint8List.sublistView(data, zero + 1),
            allowMalformed: true,
          );
          out[key] = val;
        }
      } else if (isITxt) {
        final zero = data.indexOf(0);
        if (zero > 0 && zero + 3 < data.length) {
          final key = latin1.decode(Uint8List.sublistView(data, 0, zero));
          final compFlag = data[zero + 1];
          var cursor = zero + 3;
          final langEnd = data.indexOf(0, cursor);
          if (langEnd >= 0) {
            cursor = langEnd + 1;
            final transEnd = data.indexOf(0, cursor);
            if (transEnd >= 0) {
              cursor = transEnd + 1;
              final body = Uint8List.sublistView(data, cursor);
              try {
                final raw = compFlag == 1 ? _inflateBounded(body) : body;
                out[key] = utf8.decode(raw, allowMalformed: true);
              } catch (_) {}
            }
          }
        }
      } else if (isZTxt) {
        final zero = data.indexOf(0);
        if (zero > 0 && zero + 2 < data.length) {
          final key = latin1.decode(Uint8List.sublistView(data, 0, zero));
          try {
            final inflated = _inflateBounded(
              Uint8List.sublistView(data, zero + 2),
            );
            out[key] = utf8.decode(inflated, allowMalformed: true);
          } catch (_) {}
        }
      }

      i += 12 + len;
    }
    return out;
  }

  static double _toCoordPercent(dynamic raw) {
    if (raw is! num || !raw.isFinite) return 50;
    final pct = raw >= 0 && raw <= 1 ? raw * 100 : raw.toDouble();
    return pct.clamp(0, 100).toDouble();
  }

  static Map<String, dynamic> _map(Object? raw) =>
      raw is Map<String, dynamic> ? raw : const {};

  static List<dynamic>? _list(Object? raw) => raw is List ? raw : null;

  static V5Quality? _qualitySuffix(String? prompt) {
    final text = prompt?.trim().toLowerCase();
    if (text == null) return null;
    for (final quality in V5Quality.values) {
      final suffix = GenerationConfig(
        model: NaiModel.v5Full,
        v5Quality: quality,
      ).qualitySuffix;
      if (text.endsWith(suffix)) return quality;
    }
    return null;
  }

  static String _sourceCode(String source) =>
      source.trim().split(' ').last.toUpperCase();

  static NaiModel? modelFromSource(String raw) {
    if (raw.isEmpty) return null;
    // The Source chunk often contains only the model family and a build ID.
    // https://github.com/LlmKira/novelai-python/pull/150/files
    return switch (_sourceCode(raw)) {
      'AD5A716B' || 'DB276663' => NaiModel.v5Curated,
      '81E2A1BD' ||
      '657484A5' ||
      '0ADF9AB7' ||
      '93F4BD30' ||
      '70AB5786' => NaiModel.v5Full,
      'C02D4F98' || '5AB81C7C' || 'B5A2A797' => NaiModel.v45Curated,
      '4BDE2A90' || '1229B44F' || 'B9F340FD' || 'F3D95188' => NaiModel.v45Full,
      '37442FCA' ||
      '4F49EC75' ||
      'CA4B7203' ||
      '79F47848' ||
      'F6302A9D' => NaiModel.v4Full,
      '7ABFFA2A' || 'C1CCBA86' || '770A9E12' => NaiModel.v4Curated,
      'B0BDF6C1' ||
      'C1E1DE52' ||
      '7BCCAA2C' ||
      '1120E6A9' ||
      '8BA2AF87' => NaiModel.v3Anime,
      '4BE8C60C' ||
      'C8704949' ||
      '37C2B166' ||
      'F306816B' ||
      '9CC2F394' => NaiModel.v3Furry,
      _ =>
        RegExp(r'\bv?[345]\b', caseSensitive: false).hasMatch(raw)
            ? NaiModel.fromIdOrLabel(raw)
            : null,
    };
  }

  static String _mapSampler(String? raw) {
    final lower = raw?.trim().toLowerCase();
    for (final sampler in NaiSampler.values) {
      if (sampler.id == lower || sampler.label.toLowerCase() == lower) {
        return sampler.label;
      }
    }
    return '';
  }
}
