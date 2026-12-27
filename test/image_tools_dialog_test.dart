import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/image_tools.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/inpaint_codec.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/image_tools_dialog.dart';
import 'package:novel_ai_desktop/features/studio/inpaint_editor.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';
import 'package:path/path.dart' as p;

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _Storage());
  bool signedIn = false;
  @override
  bool get isLoggedIn => signedIn;
  final requests = <ImageEditRequest>[];
  @override
  Future<List<GeneratedImageResult>> runImageTool(
    ImageEditRequest request,
  ) async {
    requests.add(request);
    return [
      GeneratedImageResult(
        bytes: request.bytes,
        seed: 0,
        createdAt: DateTime.now(),
        modelId: 'test',
        width: 1,
        height: 1,
        prompt: '',
        negativePrompt: '',
      ),
    ];
  }
}

const _platforms = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.android,
  TargetPlatform.iOS,
});

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  expect(ready(), isTrue);
  expect(tester.takeException(), isNull);
}

Future<void> _ready(WidgetTester tester) => _waitFor(
  tester,
  () =>
      tester
          .widget<InpaintEditor>(find.byType(InpaintEditor))
          .controller
          .requestSize !=
      null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });
  final png = File(
    p.join(
      'macos',
      'Runner',
      'Assets.xcassets',
      'AppIcon.appiconset',
      'app_icon_128.png',
    ),
  ).readAsBytesSync();

  Future<_Controller> open(WidgetTester tester, Size size) async {
    final zh = DesktopPlatform.isWindows || DesktopPlatform.isAndroid;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = _Controller();
    addTearDown(c.dispose);
    c.setLanguage(zh ? AppLanguage.zh : AppLanguage.en);
    c.updateConfig(
      const GenerationConfig(prompt: 'sky', model: NaiModel.v5Curated),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) => ImageToolsDialog(controller: c, bytes: png),
              ),
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pump();
    await _ready(tester);
    await tester.pump(const Duration(milliseconds: 300));
    return c;
  }

  testWidgets(
    'All tools preserve the Studio draft and only submit on explicit action',
    (tester) async {
      final mobile = DesktopPlatform.isMobile;
      final zh = DesktopPlatform.isWindows || DesktopPlatform.isAndroid;
      final c = await open(
        tester,
        mobile ? const Size(360, 640) : const Size(960, 640),
      );
      Future<void> choose(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pump();
        await tester.tap(finder);
        await tester.pump();
      }

      if (mobile) {
        await choose(find.text(zh ? '工具参数' : 'Settings'));
        expect(find.textContaining('V4.5 Curated'), findsWidgets);
        await choose(find.text(zh ? '画布预览' : 'Canvas'));
      } else {
        expect(find.textContaining('V4.5 Curated'), findsWidgets);
      }
      await choose(find.text(zh ? '扩图' : 'Outpaint'));
      await _ready(tester);
      expect(find.byKey(const ValueKey('expand-0')), findsOneWidget);
      await choose(find.text(zh ? '增强' : 'Enhance'));
      if (mobile) await choose(find.text(zh ? '工具参数' : 'Settings'));
      expect(find.text(zh ? '增强幅度' : 'Magnitude'), findsOneWidget);
      await choose(find.text(zh ? '超分放大' : 'Upscale'));
      expect(find.text(zh ? '预计输出尺寸' : 'Expected output'), findsOneWidget);
      await choose(find.text(zh ? '导演工具' : 'Director Tools'));
      await choose(find.text(zh ? '线稿' : 'Line Art'));
      expect(c.requests, isEmpty);
      await choose(find.byType(StudioGenerateButton));
      expect(
        find.textContaining(zh ? '登录 NovelAI' : 'Sign in to NovelAI'),
        findsOneWidget,
      );
      c.signedIn = true;
      if (mobile) {
        await choose(find.byType(StudioGenerateButton));
      } else {
        final key = DesktopPlatform.isMacOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(key);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(key);
      }
      await tester.pumpAndSettle();
      expect(c.requests.single.tool, ImageTool.director);
      expect(c.requests.single.options.director, DirectorTool.lineArt);
      expect(c.config.prompt, 'sky');
      expect(find.byType(ImageToolsDialog), findsNothing);
    },
    variant: _platforms,
  );

  for (final tool in [ImageTool.inpaint, ImageTool.outpaint]) {
    testWidgets(
      'Compact settings submit the original ${tool.name} edits after switching tools',
      (tester) async {
        final mobile = DesktopPlatform.isMobile;
        final c = await open(
          tester,
          mobile ? const Size(320, 640) : const Size(960, 470),
        );
        c.signedIn = true;
        final t = c.strings.t;
        final outpaint = tool == ImageTool.outpaint;
        Future<void> tap(Finder finder) async {
          await tester.tap(finder);
          await tester.pump();
        }

        final settings = find.text(t('工具参数', 'Settings'));
        final preview = find.text(t('画布预览', 'Canvas')).last;
        final inpaintTool = find.text(t('局部重绘', 'Inpaint'));
        final outpaintTool = find.text(t('扩图', 'Outpaint'));
        await tap(find.byKey(const ValueKey('inpaint-canvas')));
        await tap(outpaintTool);
        await _ready(tester);
        await tap(find.byKey(const ValueKey('expand-1')));
        await tap(find.byType(Slider).last);
        expect(find.text(t('上 +512', 'Top +512')), findsOneWidget);

        await tap(settings);
        await tester.enterText(find.byType(EditableText).first, 'blue sky');
        await tap(find.text(t('增强', 'Enhance')));
        await tap(inpaintTool);
        await tap(preview);
        expect(find.text('128 × 128'), findsNWidgets(2));
        await tap(find.byTooltip(t('撤销', 'Undo')));
        expect(
          find.text(t('涂抹或框选要重绘的区域', 'Paint or draw a rectangle')),
          findsOneWidget,
        );
        await tap(find.byTooltip(t('重做', 'Redo')));
        await tap(outpaintTool);
        expect(find.text(t('上 +512', 'Top +512')), findsOneWidget);
        if (!outpaint) await tap(inpaintTool);
        await tap(settings);
        if (mobile) {
          addTearDown(tester.view.resetViewInsets);
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await tester.pumpAndSettle();
          await tap(preview);
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          await tap(settings);
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await tester.pumpAndSettle();
        }
        expect(c.requests, isEmpty);
        await tap(find.byType(StudioGenerateButton));
        await _waitFor(tester, () => c.requests.isNotEmpty);
        await tester.pumpAndSettle();
        expect(find.byType(ImageToolsDialog), findsNothing);
        final request = c.requests.single;
        expect(request.tool, tool);
        expect(request.config.prompt, 'blue sky');
        expect(c.config.prompt, 'sky');
        final canvas = request.canvas!;
        expect((
          canvas.width,
          canvas.height,
        ), outpaint ? (256, 640) : (128, 128));
        await tester.runAsync(() async {
          final image = await InpaintCodec.decode(canvas.mask);
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            int pixel(int x, int y) =>
                data!.getUint32((y * image.width + x) * 4);
            expect(pixel(64, 64), 0xffffffff);
            expect(pixel(64, outpaint ? 576 : 8), 0x000000ff);
            if (outpaint) expect(pixel(192, 576), 0xffffffff);
          } finally {
            image.dispose();
          }
        });
      },
      variant: _platforms,
    );
  }
}
