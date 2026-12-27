import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/generation_models.dart';
import '../models/studio_images.dart';
import 'png_metadata.dart';

/// NovelAI v1 .naiv4vibe and .naiv4vibeBundle documents. Importing is
/// offline, including when an image file lacks the requested encoding.
abstract final class VibeFiles {
  static const _single = 'novelai-vibe-transfer';
  static const _bundle = 'novelai-vibe-transfer-bundle';
  static const _keys = {
    NaiModel.v4Full: 'v4full',
    NaiModel.v4Curated: 'v4curated',
    NaiModel.v45Full: 'v4-5full',
    NaiModel.v45Curated: 'v4-5curated',
  };

  static String _key(NaiModel model) =>
      _keys[model] ??
      (throw const FormatException('已编码的 Vibe 文件仅支持 V4 和 V4.5。'));

  static String _digest(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  static Never _invalid() => throw const FormatException('Vibe 文件格式或编码无效。');

  static Map<String, dynamic> _map(Object? value) =>
      value is Map<String, dynamic> ? value : _invalid();

  static double _unit(Object? value) {
    if (value is! num || !value.isFinite || value < 0 || value > 1) _invalid();
    return value.toDouble();
  }

  static void _checkVector(Uint8List bytes) {
    // An opaque encoding has no published magic number. Never accept raw
    // source pixels (including V3's base64 reference images) as a V4 vibe.
    if (bytes.isEmpty ||
        PngMetadataParser.isPng(bytes) ||
        (bytes.length >= 3 &&
            bytes[0] == 0xff &&
            bytes[1] == 0xd8 &&
            bytes[2] == 0xff) ||
        (bytes.length >= 6 &&
            const {
              'GIF87a',
              'GIF89a',
            }.contains(String.fromCharCodes(bytes, 0, 6))) ||
        (bytes.length >= 12 &&
            String.fromCharCodes(bytes, 0, 4) == 'RIFF' &&
            String.fromCharCodes(bytes, 8, 12) == 'WEBP')) {
      _invalid();
    }
  }

  static Uint8List _base64(Object? value) {
    if (value is! String || value.isEmpty) _invalid();
    final compact = value.replaceAll(RegExp(r'\s+'), '');
    try {
      final bytes = base64Decode(compact);
      if (bytes.isEmpty || base64Encode(bytes) != compact) _invalid();
      return bytes;
    } on FormatException {
      // Never surface Dart's input excerpt (it can include user image data).
      _invalid();
    }
  }

  static Map<String, dynamic> _json(List<int> bytes) {
    try {
      return _map(jsonDecode(utf8.decode(bytes)));
    } on FormatException {
      _invalid();
    }
  }

  static List<StudioImage> read(Uint8List bytes, NaiModel model) {
    _key(model);
    if (bytes.isEmpty || bytes.length > 64 * 1024 * 1024) _invalid();
    if (!PngMetadataParser.isPng(bytes)) return _document(_json(bytes), model);
    final chunks = PngMetadataParser.readTextChunks(bytes);
    final embedded = chunks['naidata'] ?? chunks['naiv4vibe'];
    if (embedded != null) {
      final data = embedded.trimLeft().startsWith('{')
          ? utf8.encode(embedded)
          : _base64(embedded);
      return _document(_json(data), model);
    }
    return _generated(chunks, model);
  }

  static List<StudioImage> _document(Map<String, dynamic> doc, NaiModel model) {
    if (doc['version'] != 1) _invalid();
    final entries = doc['identifier'] == _bundle ? doc['vibes'] : [doc];
    if (entries is! List || entries.isEmpty || entries.length > 16) _invalid();
    return [
      for (var i = 0; i < entries.length; i++)
        _entry(_map(entries[i]), model, i),
    ];
  }

  static StudioImage _entry(
    Map<String, dynamic> entry,
    NaiModel model,
    int index,
  ) {
    if (entry['identifier'] != _single || entry['version'] != 1) _invalid();
    final groups = _map(entry['encodings']);
    String? first;
    for (final group in groups.values) {
      for (final value in _map(group).values) {
        final record = _map(value);
        final encoding = record['encoding'];
        if (encoding is! String || encoding.isEmpty) _invalid();
        if (record['params'] != null) _map(record['params']);
        first ??= encoding;
      }
    }
    // The web client hashes the exact base64 text, before decoding it.
    final identity = switch (entry['type']) {
      'image' => entry['image'],
      'encoding' => first,
      _ => _invalid(),
    };
    if (identity is! String ||
        identity.isEmpty ||
        entry['id'] != _digest(identity)) {
      _invalid();
    }
    final group = groups[_key(model)];
    if (group == null || _map(group).isEmpty) {
      throw FormatException('文件内没有适用于 ${model.shortLabel} 的 Vibe 编码。');
    }
    final variants = _map(group);
    final info = _map(entry['importInfo'] ?? const <String, dynamic>{});
    final amount = _unit(info['information_extracted'] ?? _defaultInfo(model));
    final mask = info['mask'];
    if (mask != null && mask is! String) _invalid();
    final decimal = amount == amount.toInt() ? amount.toInt() : amount;
    final cacheKey = _digest(
      'information_extracted:$decimal${mask == null ? '' : ',mask:$mask'}',
    );
    final chosen =
        variants[cacheKey] ??
        variants['unknown'] ??
        variants.values.firstWhere((v) {
          final params = _map(v)['params'];
          return params != null &&
              params['information_extracted'] == amount &&
              params['mask'] == mask;
        }, orElse: () => variants.values.first);
    final record = _map(chosen);
    final params = record['params'];
    final name = entry['name'];
    return _image(
      model,
      index,
      record['encoding'],
      name: name is String ? name.trim() : null,
      strength: info['strength'],
      information: params?['information_extracted'] ?? amount,
    );
  }

  static double _defaultInfo(NaiModel model) =>
      model == NaiModel.v45Full ? 0.7 : 1;

  static StudioImage _image(
    NaiModel model,
    int index,
    Object? encoded, {
    String? name,
    Object? strength,
    Object? information,
  }) {
    final vector = _base64(encoded);
    _checkVector(vector);
    return StudioImage(
      bytes: vector,
      name: name == null || name.isEmpty ? 'Vibe ${index + 1}' : name,
      purpose: ImagePurpose.vibe,
      strength: _unit(strength ?? 0.6),
      information: _unit(information ?? _defaultInfo(model)),
      encodedFor: model,
    );
  }

  // Generated PNGs carry vectors in Comment, without an enclosing file ID.
  // Bind them only to a known model, never to the current selection alone.
  static List<StudioImage> _generated(
    Map<String, String> chunks,
    NaiModel model,
  ) {
    final raw = chunks['Comment'];
    final comment = raw == null
        ? const <String, dynamic>{}
        : _json(utf8.encode(raw));
    final single = chunks['NovelAI_Vibe_Encoding_Base64'];
    final vectors =
        comment['reference_image_multiple'] ??
        (single == null ? null : [single]);
    if (vectors is! List || vectors.isEmpty || vectors.length > 16) {
      throw const FormatException('PNG 中没有可导入的 Vibe 编码。');
    }
    final declared = comment['model'] ?? chunks['Model'];
    final source = PngMetadataParser.modelFromSource(chunks['Source'] ?? '');
    if ((declared != null &&
            (declared is! String ||
                PngMetadataParser.modelFromSource(declared) != model)) ||
        (source != null && source != model) ||
        (declared == null && source == null)) {
      throw FormatException('无法确认 PNG 中的 Vibe 适用于 ${model.shortLabel}。');
    }
    Object? setting(String key, int i) {
      final values = comment[key];
      if (values == null || values is List && values.isEmpty) return null;
      if (values is! List || values.length != vectors.length) _invalid();
      return values[i];
    }

    return [
      for (var i = 0; i < vectors.length; i++)
        _image(
          model,
          i,
          vectors[i],
          strength: setting('reference_strength_multiple', i),
          information: setting('reference_information_extracted_multiple', i),
        ),
    ];
  }

  static String write(List<StudioImage> encoded, NaiModel model) {
    final key = _key(model);
    if (encoded.isEmpty || encoded.length > 16) _invalid();
    final entries = encoded.map((item) {
      if (item.purpose != ImagePurpose.vibe || item.encodedFor != model) {
        _invalid();
      }
      _checkVector(item.bytes);
      final text = base64Encode(item.bytes);
      final information = _unit(item.information);
      return {
        'identifier': _single,
        'version': 1,
        'type': 'encoding',
        'id': _digest(text),
        'encodings': {
          key: {
            'unknown': {
              'encoding': text,
              'params': {'information_extracted': information},
            },
          },
        },
        'importInfo': {
          'model': model.id,
          'information_extracted': information,
          'strength': _unit(item.strength),
        },
      };
    }).toList();
    return jsonEncode(
      entries.length == 1
          ? entries.single
          : {'identifier': _bundle, 'version': 1, 'vibes': entries},
    );
  }
}
