import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart'
    show Archive, ArchiveFile, ZipEncoder, getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/models/image_tools.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/image_tool_options.dart';

// A 1x1 PNG with deliberately stale generation dimensions in its text chunk.
Uint8List _png([int seed = 123]) {
  final original = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );
  final text = utf8.encode(
    'tEXtComment\x00{"seed":$seed,"width":832,"height":1216}',
  );
  return (BytesBuilder()
        ..add(original.sublist(0, 33))
        ..add((ByteData(4)..setUint32(0, text.length - 4)).buffer.asUint8List())
        ..add(text)
        ..add((ByteData(4)..setUint32(0, getCrc32(text))).buffer.asUint8List())
        ..add(original.sublist(33)))
      .takeBytes();
}

Uint8List _zip(Map<String, Uint8List> files) {
  final pack = Archive();
  files.forEach(
    (name, bytes) => pack.addFile(ArchiveFile(name, bytes.length, bytes)),
  );
  return Uint8List.fromList(ZipEncoder().encode(pack));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final source = _png();
  const defaults = ImageToolOptions();

  test(
    'upscale sends only the image, curated model and declared blur',
    () async {
      final requests = <http.Request>[];
      final api = NovelAiImageService(
        imageBaseUrl: 'https://example.invalid/image/',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response.bytes(_zip({'image_0.png': _png(42)}), 200);
        }),
      );
      final results = await api.processImage(
        token: 'fixture',
        tool: ImageTool.upscale,
        bytes: source,
        zh: false,
        options: const ImageToolOptions(
          director: DirectorTool.emotion,
          prompt: 'do not send',
        ),
      );
      final request = requests.single;
      expect(request.url.path, '/image/ai/upscale');
      expect(request.method, 'POST');
      expect(request.headers['Authorization'], 'Bearer fixture');
      expect(request.headers['Accept'], 'application/zip');
      expect(jsonDecode(request.body), {
        'model': 'nai-diffusion-5-curated',
        'declared_blur_sigma': 0,
        'image': base64Encode(source),
      });
      final image = results.single;
      expect(image.modelId, 'upscale');
      expect(image.seed, 42);
      expect([image.width, image.height], [1, 1]);
      expect(image.bytes, _png(42));
    },
  );

  test('each director operation sends only its own inputs and the actual source size', () async {
    const cases = {
      DirectorTool.removeBackground: 'bg-removal',
      DirectorTool.lineArt: 'lineart',
      DirectorTool.sketch: 'sketch',
      DirectorTool.colorize: 'colorize',
      DirectorTool.emotion: 'emotion',
      DirectorTool.declutter: 'declutter',
    };
    final requests = <http.Request>[];
    final api = NovelAiImageService(
      client: MockClient((r) async {
        requests.add(r);
        return http.Response.bytes(source, 201);
      }),
    );
    for (final MapEntry(key: mode, value: id) in cases.entries) {
      final result = await api.processImage(
        token: 'fixture',
        tool: ImageTool.director,
        bytes: source,
        zh: true,
        options: ImageToolOptions(
          director: mode,
          defry: 4,
          emotion: DirectorEmotion.playful,
          prompt: ' blue eyes ',
        ),
      );
      expect(result.single.modelId, 'director-$id');
      expect(requests.last.url.path, '/ai/augment-image');
      expect(jsonDecode(requests.last.body), {
        'req_type': id,
        'image': base64Encode(source),
        'width': 1,
        'height': 1,
        if (mode == DirectorTool.colorize || mode == DirectorTool.emotion) ...{
          'defry': 4,
          'prompt': mode == DirectorTool.emotion
              ? 'playful;;blue eyes'
              : 'blue eyes',
        },
      });
    }
    await api.processImage(
      token: 'fixture',
      tool: ImageTool.director,
      bytes: source,
      zh: false,
      options: const ImageToolOptions(
        director: DirectorTool.declutter,
        keepBubbles: true,
      ),
    );
    expect(
      jsonDecode(requests.last.body)['req_type'],
      'declutter-keep-bubbles',
    );
    expect(requests.length, 7);
  });

  test(
    'background removal shows the blend first and preserves all PNG versions',
    () async {
      final response = _zip({
        'image_1.png': _png(1),
        'info.json': Uint8List(200),
        'image_0.png': _png(0),
        'image_2.png': _png(2),
      });
      final api = NovelAiImageService(
        client: MockClient((_) async => http.Response.bytes(response, 201)),
      );
      final images = await api.processImage(
        token: 'fixture',
        bytes: source,
        tool: ImageTool.director,
        options: defaults,
        zh: true,
      );
      expect(images.map((i) => i.modelId), [
        'director-bg-removal-blend',
        'director-bg-removal-generated',
        'director-bg-removal-masked',
      ]);
      expect(images.map((i) => i.bytes), [_png(2), _png(1), _png(0)]);
    },
  );

  test('optional upscale JSON carries base64 PNG and seed', () async {
    final api = NovelAiImageService(
      client: MockClient((_) async {
        return http.Response(
          jsonEncode({
            'images': [
              {'image': base64Encode(source), 'seed': 77, 'index': 0},
            ],
          }),
          200,
        );
      }),
    );
    final image = (await api.processImage(
      token: 'fixture',
      bytes: source,
      tool: ImageTool.upscale,
      options: defaults,
      zh: true,
    )).single;
    expect(image.seed, 77);
    expect(image.bytes, source);
  });

  test('invalid input stays local and HTTP or corrupt responses cannot echo request data', () async {
    int calls = 0;
    final api = NovelAiImageService(
      client: MockClient((r) async {
        calls++;
        return http.Response(
          'echo ${r.headers} ${r.body}',
          calls == 1 ? 402 : 200,
        );
      }),
    );
    Future<void> check(
      String token,
      Uint8List input,
      ImageToolOptions options,
      int? code,
    ) async {
      await expectLater(
        api.processImage(
          token: token,
          bytes: input,
          tool: ImageTool.director,
          options: options,
          zh: false,
        ),
        throwsA(
          isA<NovelAiApiException>()
              .having((e) => e.statusCode, 'status code', code)
              .having(
                (e) => e.toString(),
                'no token',
                isNot(contains('fixture')),
              )
              .having((e) => e.toString(), 'no PNG', isNot(contains('iVBOR'))),
        ),
      );
    }

    await check(' ', source, defaults, null);
    await check('fixture', Uint8List(0), defaults, null);
    await check(
      'fixture',
      source,
      const ImageToolOptions(director: DirectorTool.colorize, defry: 6),
      null,
    );
    expect(calls, 0);
    await check('fixture', source, defaults, 402);
    await check('fixture', source, defaults, 200);
    expect(calls, 2);
  });

  test('director estimates count removal surcharge, Opus eligibility and capped area', () {
    int? quote(DirectorTool director, int width, int height, bool opus) =>
        ImageToolOptions(director: director).estimatedAnlas(
          tool: ImageTool.director,
          width: width,
          height: height,
          isOpus: opus,
        );
    expect(quote(DirectorTool.removeBackground, 832, 1216, true), 65);
    expect(quote(DirectorTool.lineArt, 832, 1216, true), 0);
    expect(quote(DirectorTool.lineArt, 832, 1216, false), 20);
    expect(quote(DirectorTool.lineArt, 1024, 1536, true), 30);
    expect(quote(DirectorTool.removeBackground, 2048, 2048, false), 185);
    expect(
      defaults.estimatedAnlas(
        tool: ImageTool.upscale,
        width: 1000,
        height: 1000,
        isOpus: false,
      ),
      isNull,
    );
  });

  for (final zh in [true, false]) {
    testWidgets('director and upscale options fit narrow panels (zh=$zh)', (
      tester,
    ) async {
      var options = const ImageToolOptions();
      Widget panel(ImageTool tool) => MaterialApp(
        theme: AppTheme.build(
          zh ? AppThemePreset.porcelain : AppThemePreset.obsidian,
        ),
        home: Scaffold(
          body: SizedBox(
            width: zh ? 225 : 326,
            child: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => ImageToolOptionsPanel(
                  tool: tool,
                  value: options,
                  width: 832,
                  height: 1216,
                  zh: zh,
                  onChanged: (v) => setState(() => options = v),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(panel(ImageTool.director));
      for (final mode in DirectorTool.values) {
        final button = find.byKey(ValueKey('director-${mode.id}'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(options.director, mode);
        expect(
          find.byType(TextFormField),
          mode.usesPrompt ? findsOneWidget : findsNothing,
        );
        if (mode == DirectorTool.emotion) {
          await tester.enterText(find.byType(TextFormField), 'sparkle');
          expect(options.prompt, 'sparkle');
          expect(
            find.byKey(const ValueKey('director-emotion-choice')),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(panel(ImageTool.upscale));
      await tester.pumpAndSettle();
      expect(find.textContaining('1664 × 2432'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
