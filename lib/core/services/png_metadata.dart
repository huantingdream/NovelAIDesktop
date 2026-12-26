import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../models/gallery_models.dart';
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

    final v4Prompt = comment['v4_prompt'] as Map<String, dynamic>?;
    final v4PosCap = v4Prompt?['caption'] as Map<String, dynamic>?;
    final v4Neg = comment['v4_negative_prompt'] as Map<String, dynamic>?;
    final v4NegCap = v4Neg?['caption'] as Map<String, dynamic>?;

    final prompt =
        (v4PosCap?['base_caption'] as String?) ??
        (comment['prompt'] as String?) ??
        chunks['Description'] ??
        '';
    final negative =
        (v4NegCap?['base_caption'] as String?) ??
        (comment['uc'] as String?) ??
        (comment['negative_prompt'] as String?) ??
        '';

    final posChars = (v4PosCap?['char_captions'] as List<dynamic>?) ?? const [];
    final negChars = (v4NegCap?['char_captions'] as List<dynamic>?) ?? const [];
    final roleCount = posChars.length > negChars.length
        ? posChars.length
        : negChars.length;

    final characters = <CharacterPrompt>[];
    var hasCustomCoord = false;
    for (var i = 0; i < roleCount && i < 22; i++) {
      final pc = i < posChars.length && posChars[i] is Map<String, dynamic>
          ? posChars[i] as Map<String, dynamic>
          : const <String, dynamic>{};
      final nc = i < negChars.length && negChars[i] is Map<String, dynamic>
          ? negChars[i] as Map<String, dynamic>
          : const <String, dynamic>{};
      final centers = pc['centers'] as List<dynamic>?;
      final firstCenter =
          centers != null && centers.isNotEmpty && centers.first is Map
          ? centers.first as Map
          : null;
      final x = _toCoordPercent(firstCenter?['x']);
      final y = _toCoordPercent(firstCenter?['y']);
      if (firstCenter != null && (x != 50 || y != 50)) {
        hasCustomCoord = true;
      }
      characters.add(
        CharacterPrompt(
          name: '角色 #${i + 1}',
          prompt: (pc['char_caption'] ?? '').toString(),
          negative: (nc['char_caption'] ?? '').toString(),
          x: x,
          y: y,
        ),
      );
    }

    final useCoords = v4Prompt?['use_coords'] is bool
        ? v4Prompt!['use_coords'] as bool
        : hasCustomCoord;

    return ParsedPngMeta(
      title: chunks['Title'] ?? '',
      source: chunks['Source'] ?? '',
      software: chunks['Software'] ?? '',
      generationTime: chunks['Generation time'] ?? '',
      prompt: prompt,
      negative: negative,
      modelLabel: _mapModelLabel(chunks['Source'] ?? ''),
      sampler: _mapSampler(comment['sampler']),
      width: (comment['width'] as num?)?.toInt(),
      height: (comment['height'] as num?)?.toInt(),
      steps: (comment['steps'] as num?)?.toInt(),
      scale: (comment['scale'] as num?)?.toDouble(),
      seed: (comment['seed'] as num?)?.toInt(),
      useCoords: useCoords,
      characters: characters,
      rawComment: comment,
    );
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
                final raw = compFlag == 1
                    ? const ZLibDecoder().decodeBytes(body)
                    : body;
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
            final inflated = const ZLibDecoder().decodeBytes(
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
    return pct.roundToDouble().clamp(0, 100);
  }

  static String _mapModelLabel(String source) {
    final s = source.trim();
    if (s.isEmpty) return '';
    final lower = s.toLowerCase();
    if (lower.contains('4.5') && lower.contains('curated')) {
      return NaiModel.v45Curated.label;
    }
    if (lower.contains('4.5') || lower.contains('4-5')) {
      return NaiModel.v45Full.label;
    }
    if (RegExp(r'(?:\bv?5\b|diffusion-5)').hasMatch(lower)) {
      return NaiModel.v5Full.label;
    }
    if (lower.contains('4') && lower.contains('curated')) {
      return NaiModel.v4Curated.label;
    }
    if (lower.contains('4')) return NaiModel.v4Full.label;
    if (lower.contains('furry')) return NaiModel.v3Furry.label;
    if (lower.contains('3')) return NaiModel.v3Anime.label;
    return s;
  }

  static String _mapSampler(dynamic raw) {
    if (raw is! String || raw.trim().isEmpty) return '';
    return NaiSampler.fromIdOrLabel(raw).label;
  }
}
