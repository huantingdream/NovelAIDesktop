import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/services/inpaint_codec.dart';
import 'package:novel_ai_desktop/core/services/png_metadata.dart';
import 'package:novel_ai_desktop/features/studio/inpaint_editor.dart';

Uint8List _solid(int w, int h, int rgba, String label) {
  final out = BytesBuilder()..add(base64Decode('iVBORw0KGgo='));
  void word(int value) =>
      out.add((ByteData(4)..setUint32(0, value)).buffer.asUint8List());
  void chunk(String type, List<int> payload) {
    final data = [...ascii.encode(type), ...payload];
    word(payload.length);
    out.add(data);
    word(getCrc32(data));
  }

  final header = ByteData(8)
    ..setUint32(0, w)
    ..setUint32(4, h);
  chunk('IHDR', [...header.buffer.asUint8List(), 8, 6, 0, 0, 0]);
  chunk('tEXt', ascii.encode('Description\x00$label'));
  final line = ByteData(1 + w * 4);
  for (var x = 0; x < w; x++) {
    line.setUint32(1 + x * 4, rgba);
  }
  final rows = BytesBuilder(copy: false);
  for (var y = 0; y < h; y++) {
    rows.add(line.buffer.asUint8List());
  }
  chunk('IDAT', zlib.encode(rows.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}

Future<int Function(int, int)> _pixel(Uint8List png, int w, int h) async {
  final image = await InpaintCodec.decode(png);
  try {
    expect((image.width, image.height), (w, h));
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return (x, y) => data!.getUint32((y * w + x) * 4);
  } finally {
    image.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const red = 0xff0000ff;
  const green = 0x00ff00ff;
  const white = 0xffffffff;
  const black = 0x000000ff;
  final source = _solid(128, 128, red, 'original');

  test(
    'on-grid full-size mask is binary; only selected cells are replaced',
    () async {
      final canvas = await InpaintCodec.prepare(
        bytes: source,
        layout: InpaintLayout(sourceWidth: 128, sourceHeight: 128),
        painted: Path()..addRect(const Rect.fromLTWH(24, 48, 16, 8)),
        zh: true,
      );
      final pixel = await _pixel(canvas.mask, 128, 128);
      final colors = <int, int>{};
      for (var y = 0; y < 128; y++) {
        for (var x = 0; x < 128; x++) {
          colors.update(pixel(x, y), (v) => v + 1, ifAbsent: () => 1);
        }
      }
      expect(colors, {white: 128, black: 128 * 128 - 128});
      expect(pixel(23, 48), black);
      expect(pixel(24, 48), white);
      expect(pixel(39, 55), white);
      expect(pixel(40, 55), black);
      expect(
        PngMetadataParser.readTextChunks(canvas.image),
        isNot(contains('Description')),
      );
      final result = await canvas.composite(
        _solid(128, 128, green, 'generated'),
      );
      final out = await _pixel(result, 128, 128);
      expect(out(0, 0), red);
      expect(out(23, 48), red);
      expect(out(24, 48), green);
      expect(out(40, 55), red);
      expect(
        PngMetadataParser.readTextChunks(result)['Description'],
        'generated',
      );
      await expectLater(
        canvas.composite(_solid(64, 64, red, 'wrong')),
        throwsFormatException,
      );
    },
  );

  test(
    'tiny selections survive downscaling between mask sample centers',
    () async {
      // 2176 → 1728 px. This cell lands between centers 105.5 and 106.5.
      final canvas = await InpaintCodec.prepare(
        bytes: source,
        layout: InpaintLayout(
          sourceWidth: 128,
          sourceHeight: 128,
          left: 1024,
          top: 1024,
          right: 1024,
          bottom: 1024,
        ),
        painted: Path()..addRect(const Rect.fromLTWH(40, 40, 8, 8)),
        zh: true,
      );
      final mask = await _pixel(canvas.mask, 1728, 1728);
      expect(mask(844, 844), white);
      expect(mask(852, 852), white);
      expect(mask(836, 836), black);
    },
  );

  test(
    'outpainting adds a white canvas and one selected seam cell on each edge',
    () async {
      final canvas = await InpaintCodec.prepare(
        bytes: source,
        painted: Path(),
        zh: false,
        layout: InpaintLayout(
          sourceWidth: 128,
          sourceHeight: 128,
          left: 64,
          top: 128,
          right: 128,
          bottom: 64,
        ),
      );
      final base = await _pixel(canvas.image, 320, 320);
      final mask = await _pixel(canvas.mask, 320, 320);
      expect(base(0, 0), white);
      expect(base(64, 128), red);
      expect(mask(71, 192), white);
      expect(mask(72, 192), black);
      expect(mask(120, 128), white);
      expect(mask(120, 136), black);
      expect(mask(120, 248), white);
      expect(mask(184, 190), white);
      expect(canvas.remap(const CharacterPrompt()).x, 40);
      final out = await _pixel(
        await canvas.composite(_solid(320, 320, green, 'new')),
        320,
        320,
      );
      expect(out(0, 0), green);
      expect(out(160, 160), red);
    },
  );

  test('focus remaps coordinates and pastes a high-resolution patch into the original', () async {
    final canvas = await InpaintCodec.prepare(
      bytes: source,
      painted: Path()..addRect(const Rect.fromLTWH(16, 16, 8, 8)),
      zh: true,
      layout: InpaintLayout(
        sourceWidth: 128,
        sourceHeight: 128,
        focus: const Rect.fromLTWH(0, 0, 64, 64),
      ),
    );
    expect((canvas.width, canvas.height), (1024, 1024));
    expect((canvas.outputWidth, canvas.outputHeight), (128, 128));
    final mapped = canvas.remap(const CharacterPrompt(x: 25, y: 90));
    expect((mapped.x, mapped.y), (50.0, 100.0));
    final mask = await _pixel(canvas.mask, 1024, 1024);
    expect(mask(256, 256), white);
    expect(mask(384, 384), black);
    final out = await _pixel(
      await canvas.composite(_solid(1024, 1024, green, 'patch')),
      128,
      128,
    );
    expect(out(18, 18), green);
    expect(out(24, 18), red);
    expect(out(100, 90), red);
  });

  test('odd and oversized canvases respect the request bounds without changing local output', () {
    for (final (w, h) in [
      (701, 513),
      (4096, 4096),
      (3000, 2400),
      (4096, 513),
    ]) {
      final plan = InpaintLayout(sourceWidth: w, sourceHeight: h, left: 256);
      expect((plan.outputWidth, plan.outputHeight), (w + 256, h));
      expect(plan.width % 64, 0);
      expect(plan.height % 64, 0);
      expect(plan.width, lessThanOrEqualTo(4096));
      expect(plan.width * plan.height, lessThanOrEqualTo(3145728));
    }
  });

  for (final mobile in [true, false]) {
    testWidgets(
      'paint, undo and control the canvas at ${mobile ? 310 : 820} px',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final controller = InpaintEditorController();
        addTearDown(controller.dispose);
        final surface = find.byKey(const ValueKey('inpaint-canvas'));
        Future<void> show(bool expand) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: mobile ? 310 : 820,
                    height: mobile ? 360 : 550,
                    child: InpaintEditor(
                      bytes: source,
                      zh: mobile,
                      outpaint: expand,
                      controller: controller,
                    ),
                  ),
                ),
              ),
            ),
          );
          for (var i = 0; i < 60 && controller.requestSize == null; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          expect(surface, findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        Future<void> tap(String zh, String en) async {
          await tester.tap(find.byTooltip(mobile ? zh : en));
          await tester.pump();
        }

        await show(false);
        await expectLater(
          controller.render(),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains(mobile ? '涂抹' : 'Paint'),
            ),
          ),
        );
        await tester.tap(surface);
        await tester.pump();
        await tap('撤销', 'Undo');
        await expectLater(controller.render(), throwsFormatException);
        await tap('重做', 'Redo');
        await tap('聚焦重绘', 'Focused inpainting');
        expect(controller.requestSize, (1024, 1024));
        await tap('放大', 'Zoom in');
        expect(find.text('125%'), findsOneWidget);
        await tap('清空选区', 'Clear mask');
        await expectLater(controller.render(), throwsFormatException);
        await show(true);
        expect(controller.requestSize, (256, 128));
        expect(find.byKey(const ValueKey('expand-0')), findsOneWidget);
        await tap('清空选区', 'Clear mask');
        expect(controller.requestSize, (128, 128));
        await tap('撤销', 'Undo');
        expect(controller.requestSize, (256, 128));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
