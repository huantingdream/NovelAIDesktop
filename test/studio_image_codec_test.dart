import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/png_metadata.dart';
import 'package:novel_ai_desktop/core/services/studio_image_codec.dart';
import 'package:novel_ai_desktop/core/services/vibe_cache.dart';
import 'package:path/path.dart' as p;

// Build an actual RGBA PNG with known alpha values and a private text chunk.
// The test exercises the engine decoder and encoder on every platform.
Uint8List _png(int width, int height, int Function(int x) rgba) {
  final out = BytesBuilder()..add(base64Decode('iVBORw0KGgo='));
  void word(int n) =>
      out.add((ByteData(4)..setUint32(0, n)).buffer.asUint8List());
  void chunk(String name, List<int> payload) {
    final data = [...ascii.encode(name), ...payload];
    word(payload.length);
    out.add(data);
    word(getCrc32(data));
  }

  final dims = ByteData(8)
    ..setUint32(0, width)
    ..setUint32(4, height);
  chunk('IHDR', [...dims.buffer.asUint8List(), 8, 6, 0, 0, 0]);
  chunk('tEXt', ascii.encode('Description\x00private test prompt'));
  final row = ByteData(1 + width * 4);
  for (var x = 0; x < width; x++) {
    row.setUint32(1 + x * 4, rgba(x));
  }
  final rows = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    rows.add(row.buffer.asUint8List());
  }
  chunk('IDAT', zlib.encode(rows.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}

Future<void> _inspect(
  Uint8List bytes,
  (int, int) dimensions,
  void Function(int Function(int x, int y) rgba) verify,
) async {
  expect(PngMetadataParser.isPng(bytes), isTrue);
  expect(
    PngMetadataParser.readTextChunks(bytes),
    isNot(contains('Description')),
  );
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      expect((image.width, image.height), dimensions);
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      verify((x, y) => pixels!.getUint32((y * image.width + x) * 4));
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StudioImageCodec', () {
    test(
      'V4.5 and V5 pick different reference dimensions for the same aspect',
      () {
        expect(StudioImageCodec.referenceSize(2, 3, v5: false), (1024, 1536));
        expect(StudioImageCodec.referenceSize(3, 2, v5: false), (1536, 1024));
        expect(StudioImageCodec.referenceSize(1, 1, v5: false), (1472, 1472));
        for (final size in [
          (256, 4096),
          (768, 1344),
          (832, 1216),
          (896, 1152),
          (1024, 1024),
        ]) {
          final (w, h) = size;
          expect(StudioImageCodec.referenceSize(w, h, v5: true), size);
          expect(StudioImageCodec.referenceSize(h, w, v5: true), (h, w));
        }
      },
    );

    test(
      'import strips text and edge alpha noise but keeps translucent pixels',
      () async {
        final png = _png(
          4,
          2,
          (x) => [0xff0000fe, 0xff000001, 0x00000080, 0x00ff00ff][x],
        );
        expect(
          PngMetadataParser.readTextChunks(png)['Description'],
          'private test prompt',
        );
        final clean = await StudioImageCodec.importImage(png);
        await _inspect(clean, (4, 2), (pixel) {
          expect(pixel(0, 0) & 255, 255);
          expect(pixel(1, 0), 0);
          expect(pixel(2, 1) & 255, 128);
          expect(pixel(3, 1), 0x00ff00ff);
        });
      },
    );

    test(
      'V4.5 contains and flattens a wide reference over opaque black',
      () async {
        final png = _png(40, 20, (x) => x < 20 ? 0xff0000ff : 0);
        final result = await StudioImageCodec.render(png, v5: false);
        await _inspect(result, (1536, 1024), (pixel) {
          expect(pixel(360, 40), 0x000000ff);
          expect(pixel(360, 512), 0xff0000ff);
          expect(pixel(1200, 512), 0x000000ff);
          expect(pixel(360, 980), 0x000000ff);
        });
      },
    );

    test(
      'V5 fills its bucket, preserving transparency without black bars',
      () async {
        final png = _png(40, 20, (x) => x < 20 ? 0xff0000ff : 0);
        final result = await StudioImageCodec.render(png, v5: true);
        await _inspect(result, (1408, 704), (pixel) {
          expect(pixel(300, 90), 0xff0000ff);
          expect(pixel(1120, 360), 0);
        });
      },
    );

    test(
      'image-to-image uses the requested centre crop and checks bounds',
      () async {
        final png = _png(
          60,
          20,
          (x) => x < 20 || x >= 40 ? 0xff0000ff : 0x00ff00ff,
        );
        final result = await StudioImageCodec.render(
          png,
          v5: false,
          outputSize: (64, 64),
        );
        await _inspect(result, (64, 64), (pixel) {
          expect(pixel(12, 12), 0x00ff00ff);
          expect(pixel(52, 52), 0x00ff00ff);
        });
        for (final size in [(0, 1), (4097, 64)]) {
          await expectLater(
            StudioImageCodec.render(png, v5: true, outputSize: size),
            throwsFormatException,
          );
        }
        await expectLater(
          StudioImageCodec.importImage(Uint8List(0)),
          throwsFormatException,
        );
      },
    );
  });

  group('VibeCache', () {
    const endpoint = 'https://example.invalid';
    const model = NaiModel.v45Full;
    late Directory root;
    late VibeCache cache;
    final vector = Uint8List.fromList([3, 9, 10, 42]);
    StudioImage source({double strength = 0.6, NaiModel? encodedFor}) =>
        StudioImage(
          bytes: Uint8List.fromList([11, 12, 13, 14]),
          name: '本机 private.png',
          purpose: ImagePurpose.vibe,
          strength: strength,
          information: 0.7,
          encodedFor: encodedFor,
        );

    setUp(() async {
      root = await Directory.systemTemp.createTemp('nai_vibe_');
      cache = VibeCache(directory: root);
    });
    tearDown(() => root.delete(recursive: true));

    test('same pixels share one in-flight encoding, including after strength changes', () async {
      final started = Completer<void>();
      final pending = Completer<Uint8List>();
      var calls = 0;
      Future<Uint8List> encode() {
        calls++;
        if (!started.isCompleted) started.complete();
        return pending.future;
      }

      final first = cache.resolve(source(), model, endpoint, encode);
      await started.future;
      final second = cache.resolve(
        source(strength: 0.4),
        model,
        endpoint,
        encode,
      );
      pending.complete(vector);
      expect(await Future.wait([first, second]), [vector, vector]);
      expect(await cache.resolve(source(), model, endpoint, encode), vector);
      expect(calls, 1);
      expect(cache.newEncodings, 1);
    });

    test(
      'a failed encode is removed from pending and can be retried',
      () async {
        await expectLater(
          cache.resolve(
            source(),
            model,
            endpoint,
            () async => throw StateError('offline'),
          ),
          throwsStateError,
        );
        expect(await cache.read(source(), model, endpoint), isNull);
        expect(cache.newEncodings, 0);
        expect(
          await cache.resolve(source(), model, endpoint, () async => vector),
          vector,
        );
        expect(cache.newEncodings, 1);
      },
    );

    test('restarts reuse only intact vectors for the same endpoint, model and information', () async {
      await cache.resolve(source(), model, endpoint, () async => vector);
      final restarted = VibeCache(directory: root);
      expect(
        await restarted.resolve(
          source(),
          model,
          endpoint,
          () => fail('unexpected re-encode'),
        ),
        vector,
      );
      expect(restarted.newEncodings, 0);
      expect(await restarted.read(source(), NaiModel.v4Full, endpoint), isNull);
      expect(
        await restarted.read(source(), model, 'https://other.invalid'),
        isNull,
      );
      expect(
        await restarted.read(
          source().copyWith(information: 0.6),
          model,
          endpoint,
        ),
        isNull,
      );
      final file = await root
          .list(recursive: true)
          .where((f) => f is File)
          .cast<File>()
          .single;
      expect(p.basename(file.path), isNot(contains('private')));
      final damaged = await file.readAsBytes();
      damaged.last ^= 1;
      await file.writeAsBytes(damaged);
      final next = VibeCache(directory: root);
      expect(await next.read(source(), model, endpoint), isNull);
      expect(
        await next.resolve(source(), model, endpoint, () async => vector),
        vector,
      );
      expect(next.newEncodings, 1);
    });

    test(
      'imported encodings bypass the encoder only for their own model',
      () async {
        final imported = source(encodedFor: model);
        Future<Uint8List> encode() =>
            fail('must not encode the contents of a vector');
        expect(
          await cache.resolve(imported, model, endpoint, encode),
          imported.bytes,
        );
        expect(
          await cache.read(imported, NaiModel.v4Curated, endpoint),
          isNull,
        );
        await expectLater(
          cache.resolve(imported, NaiModel.v4Curated, endpoint, encode),
          throwsFormatException,
        );
        expect(cache.newEncodings, 0);
        expect(await root.list().isEmpty, isTrue);
      },
    );
  });
}
