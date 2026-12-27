import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/vibe_files.dart';

const _model = NaiModel.v45Full;
const _vectorId =
    'b70035bb783a47bf61ac3ff70b005308e167ee984365690e638c1481b8ca2936';
const _imageId =
    '929e08d597feae564ce98003c4a47ff5239a5b93681d186eda3a9871e5b62644';
const _halfInfoKey =
    'f3bbf4437fab11af7e11de2cba74f564b039906a7cddbea10dcda4f34d65841a';

Map<String, dynamic> _file() => {
  'identifier': 'novelai-vibe-transfer',
  'version': 1,
  'type': 'encoding',
  'id': _vectorId,
  'encodings': {
    'v4-5full': {
      'unknown': {'encoding': 'AQID'},
    },
  },
};

Uint8List _data(Object doc) => utf8.encode(jsonEncode(doc));

// As with the PNG metadata tests, supply only the chunks the reader needs.
Uint8List _png(Map<String, String> chunks) {
  final bytes = BytesBuilder()..add(base64Decode('iVBORw0KGgo='));
  for (final entry in chunks.entries) {
    final data = [
      ...ascii.encode(entry.key),
      0,
      0,
      0,
      0,
      0,
      ...utf8.encode(entry.value),
    ];
    bytes
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(ascii.encode('iTXt'))
      ..add(data)
      ..add(Uint8List(4));
  }
  return bytes.takeBytes();
}

void main() {
  test('encoding-only files use the model cache key and hash the text', () {
    final item = VibeFiles.read(_data(_file()), _model).single;
    expect(item.bytes, [1, 2, 3]);
    expect(item.encodedFor, _model);
    expect(item.purpose, ImagePurpose.vibe);
    expect(item.strength, 0.6);
    expect(item.information, 0.7);
    final output = jsonDecode(VibeFiles.write([item], _model));
    expect(output['identifier'], 'novelai-vibe-transfer');
    expect(output['type'], 'encoding');
    expect(output['id'], _vectorId);
    expect(output['encodings']['v4-5full']['unknown']['encoding'], 'AQID');
    expect(output['importInfo']['model'], 'nai-diffusion-4-5-full');
  });

  test('image files use the requested model and cached extraction level', () {
    final source = {
      ..._file(),
      'type': 'image',
      'image': 'iVBORw0KGgo=',
      'id': _imageId,
      'name': 'private-local-filename.png',
      'importInfo': {'information_extracted': 0.5, 'strength': 0.25},
      'encodings': {
        'v4curated': {
          'unknown': {'encoding': 'BwgJ'},
        },
        'v4-5full': {
          'another': {'encoding': 'AQID'},
          _halfInfoKey: {'encoding': 'BAUG'},
        },
      },
    };
    final item = VibeFiles.read(_data(source), _model).single;
    expect(item.bytes, [4, 5, 6]);
    expect(item.strength, 0.25);
    expect(item.information, 0.5);
    expect(VibeFiles.read(_data(source), NaiModel.v4Curated).single.bytes, [
      7,
      8,
      9,
    ]);
    final output = VibeFiles.write([item], _model);
    expect(output, isNot(contains('iVBORw0KGgo=')));
    expect(output, isNot(contains('private-local-filename')));
    expect(output, isNot(contains('BwgJ')));
    expect(VibeFiles.read(utf8.encode(output), _model).single.bytes, [4, 5, 6]);
  });

  test('all four model keys and a bundle in naidata round-trip in order', () {
    const keys = {
      NaiModel.v4Full: 'v4full',
      NaiModel.v4Curated: 'v4curated',
      NaiModel.v45Full: 'v4-5full',
      NaiModel.v45Curated: 'v4-5curated',
    };
    for (final entry in keys.entries) {
      final items = [
        for (final n in [1, 2])
          StudioImage(
            bytes: Uint8List.fromList([n, 42]),
            name: 'Vibe $n',
            purpose: ImagePurpose.vibe,
            strength: n / 4,
            information: n / 2,
            encodedFor: entry.key,
          ),
      ];
      final text = VibeFiles.write(items, entry.key);
      final doc = jsonDecode(text);
      expect(doc['identifier'], 'novelai-vibe-transfer-bundle');
      expect(doc['vibes'][0]['encodings'][entry.value], isNotNull);
      final json = utf8.encode(text);
      final png = _png({'naidata': base64Encode(json)});
      for (final input in [json, png]) {
        final result = VibeFiles.read(input, entry.key);
        expect(result.map((item) => item.strength), [0.25, 0.5]);
        expect(result.map((item) => item.information), [0.5, 1]);
        expect(result.map((item) => item.bytes.first), [1, 2]);
      }
    }
  });

  test('generated PNG settings require matching model identity', () {
    final comment = jsonEncode({
      'reference_image_multiple': ['AQID', 'BAUG'],
      'reference_strength_multiple': [0.8, 0.2],
      'reference_information_extracted_multiple': [0.6, 0.9],
    });
    final png = _png({
      'Source': 'NovelAI Diffusion V4.5 5AB81C7C',
      'Comment': comment,
    });
    final items = VibeFiles.read(png, NaiModel.v45Curated);
    expect(items.first.strength, 0.8);
    expect(items.last.information, 0.9);
    expect(items.last.bytes, [4, 5, 6]);
    expect(() => VibeFiles.read(png, _model), throwsFormatException);
    expect(
      () => VibeFiles.read(_png({'Comment': comment}), _model),
      throwsFormatException,
    );
  });

  test(
    'never imports regular images, a corrupted entry, or a partial bundle',
    () {
      final valid = _file();
      final bad = {...valid, 'id': _imageId};
      final invalid = [
        _png({'Description': 'ordinary image'}),
        _png({
          'Comment': jsonEncode({
            'model': _model.id,
            'reference_image_multiple': ['iVBORw0KGgo='],
          }),
        }),
        _data({...valid, 'version': 2}),
        _data({...valid, 'identifier': 'not-a-vibe'}),
        _data({
          ...valid,
          'importInfo': {'strength': 'high'},
        }),
        _data({
          ...valid,
          'encodings': {'v4-5full': 1},
        }),
        _data(bad),
        _data({
          'identifier': 'novelai-vibe-transfer-bundle',
          'version': 1,
          'vibes': [valid, bad],
        }),
        _data({
          'identifier': 'novelai-vibe-transfer-bundle',
          'version': 1,
          'vibes': List.filled(17, valid),
        }),
        utf8.encode('invalid'),
      ];
      for (final bytes in invalid) {
        expect(() => VibeFiles.read(bytes, _model), throwsFormatException);
      }
    },
  );

  test('incompatible or unencoded items are never relabelled on export', () {
    final bytes = _data(_file());
    final item = VibeFiles.read(bytes, _model).single;
    for (final other in [
      NaiModel.v45Curated,
      NaiModel.v3Anime,
      NaiModel.v5Full,
    ]) {
      expect(() => VibeFiles.read(bytes, other), throwsFormatException);
      expect(() => VibeFiles.write([item], other), throwsFormatException);
    }
    final plain = StudioImage(
      bytes: item.bytes,
      name: 'plain',
      purpose: ImagePurpose.vibe,
      strength: 0.5,
    );
    expect(() => VibeFiles.write([plain], _model), throwsFormatException);
    expect(
      () => VibeFiles.write([item.copyWith(strength: double.nan)], _model),
      throwsFormatException,
    );
  });
}
