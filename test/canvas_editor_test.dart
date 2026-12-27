import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/canvas_document.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/studio_image_codec.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/canvas_editor_dialog.dart';

class _Local extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

Future<CanvasDocument> _document({Uint8List? bytes}) async {
  final doc = await CanvasDocument.open(
    width: 64,
    height: 64,
    name: 'white',
    bytes: bytes,
  );
  addTearDown(doc.dispose);
  return doc;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const red = Color(0xffff0000);
  const blue = Color(0xff0000ff);
  const center = Offset(32, 32);

  test(
    'draw, sample, contiguous fill, HSV and erase honor layer boundaries',
    () async {
      final doc = await _document();
      final line = CanvasStroke(tool: CanvasTool.draw, color: red, size: 6)
        ..samples.addAll([
          (const Offset(0, 32), 1.0),
          (const Offset(64, 32), 1.0),
        ]);
      await doc.commit(line.draw);
      expect(await doc.pick(center), red);
      await doc.editPixels(fill: const Offset(16, 16), color: blue);
      expect(await doc.pick(const Offset(16, 16)), blue);
      expect(await doc.pick(const Offset(16, 48)), Colors.white);
      await doc.editPixels(
        hue: 120,
        selection: Path()..addRect(const Rect.fromLTWH(0, 0, 32, 24)),
      );
      expect(await doc.pick(const Offset(16, 16)), red);
      expect(await doc.pick(const Offset(48, 16)), blue);
      final erase = CanvasStroke(tool: CanvasTool.erase, color: blue, size: 16)
        ..samples.add((center, 1));
      await doc.commit(erase.draw);
      expect((await doc.pick(center)).a, 0);
      doc.undo();
      expect(await doc.pick(center), red);
      doc.redo();
      expect((await doc.pick(center)).a, 0);
      final png = await doc.png();
      expect(StudioImageCodec.pngSize(png), (64, 64));
      final restored = await _document(bytes: png);
      expect((await restored.pick(center)).a, 0);
    },
  );

  test(
    'layer visibility, opacity, ordering, merging, import and resize undo',
    () async {
      final doc = await _document();
      doc.add('color');
      await doc.editPixels(fill: center, color: red);
      doc.update(doc.active.copyWith(visible: false));
      expect(await doc.pick(center), Colors.white);
      doc.update(
        doc.active.copyWith(
          visible: true,
          opacity: .5,
          mode: BlendMode.multiply,
        ),
      );
      final blended = await doc.pick(center);
      expect(blended.r, closeTo(1, .01));
      expect(blended.g, closeTo(.5, .01));
      doc.reorder(-1);
      expect(await doc.pick(center), Colors.white);
      doc.undo();
      await doc.mergeDown();
      expect(doc.layers.length, 1);
      expect(await doc.pick(center), blended);
      final png = await doc.png();
      await doc.importLayer(png, 'duplicate');
      doc.add('other', duplicate: true);
      expect(doc.layers.length, 3);
      doc.delete();
      await doc.resize(128, 64, const Offset(64, 0));
      expect((await doc.pick(center)).a, 0);
      expect(await doc.pick(const Offset(96, 32)), blended);
      doc.undo();
      expect(doc.width, 64);
      expect(doc.layers.length, 2);
      expect(CanvasDocument.canFit(10000, 10000, 10), isFalse);
    },
  );

  test(
    'selection transform moves only selected pixels, clone samples the source',
    () async {
      final doc = await _document();
      doc.add('draw');
      await doc.commit(
        (canvas, _) => canvas.drawRect(
          const Rect.fromLTWH(8, 8, 16, 16),
          Paint()..color = red,
        ),
      );
      final tx =
          CanvasTransform(Path()..addRect(const Rect.fromLTWH(8, 8, 16, 16)))
            ..translation = const Offset(32, 0)
            ..scaleX = .5;
      await doc.commit(tx.draw);
      expect(await doc.pick(const Offset(16, 16)), Colors.white);
      expect(await doc.pick(const Offset(48, 16)), red);
      expect(await doc.pick(const Offset(41, 16)), Colors.white);
      final clone = CanvasStroke(
        tool: CanvasTool.clone,
        color: blue,
        size: 10,
        source: const Offset(48, 16),
      )..samples.add((center, 1));
      await doc.commit(clone.draw);
      expect(await doc.pick(center), red);
      final blur = CanvasStroke(tool: CanvasTool.blur, color: blue, size: 32)
        ..samples.add((center, 1));
      await doc.commit(blur.draw);
      expect((await doc.pick(const Offset(38, 32))).g, lessThan(1));
      expect(await doc.pick(const Offset(0, 0)), Colors.white);
    },
  );

  testWidgets(
    'layered editor supports tool changes and attaches a local PNG only',
    (tester) async {
      final compact =
          ThemeData().platform == TargetPlatform.android ||
          ThemeData().platform == TargetPlatform.iOS;
      tester.view.physicalSize = compact
          ? const Size(320, 600)
          : const Size(1100, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(storage: _Local())
        ..updateConfig(
          const GenerationConfig(width: 128, height: 128, prompt: 'keep'),
        );
      if (!compact) c.setLanguage(AppLanguage.en);
      addTearDown(c.dispose);
      final ref = StudioImage(
        bytes: Uint8List.fromList([1]),
        name: 'reference',
        purpose: ImagePurpose.precise,
        strength: 1,
      );
      c.updateStudioImages(c.studioImages.add(ref));
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showCanvasEditor(context, c);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      final paper = find.byKey(const ValueKey('canvas-paper'));
      Future<void> waitFor(bool Function() ready) async {
        for (var i = 0; i < 150 && !ready(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 6)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(ready(), isTrue);
        expect(tester.takeException(), isNull);
      }

      await tester.tap(find.text('open'));
      await tester.pump();
      await waitFor(() => paper.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('canvas-panel'));
      if (compact) {
        await tester.tap(panel);
        await tester.pumpAndSettle();
      }
      final add = find.byKey(const ValueKey('canvas-add-layer'));
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      if (compact) {
        await tester.tap(panel);
        await tester.pumpAndSettle();
      }
      await tester.tap(paper);
      await tester.pump();
      await waitFor(
        () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('paint-select')));
      await tester.pump();
      await tester.dragFrom(
        tester.getCenter(paper) - const Offset(20, 20),
        const Offset(40, 40),
      );
      await tester.pump();
      await tester.tap(
        find.byTooltip(compact ? '变形选区' : 'Transform selection'),
      );
      await tester.pump();
      await tester.drag(paper, const Offset(18, 10));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('canvas-apply')));
      await tester.pump();
      await waitFor(() => result != null);
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(StudioImageCodec.pngSize(c.studioImages.base!.bytes), (128, 128));
      expect(c.studioImages.precise.single, same(ref));
      expect(c.config.prompt, 'keep');
      expect(c.isGenerating, isFalse);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
