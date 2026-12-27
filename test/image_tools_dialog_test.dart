import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/image_tools.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/image_tools_dialog.dart';
import 'package:novel_ai_desktop/features/studio/inpaint_editor.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );
  testWidgets(
    'All tools preserve the Studio draft and only submit on explicit action',
    (tester) async {
      final mobile = DesktopPlatform.isMobile;
      final zh = DesktopPlatform.isWindows || DesktopPlatform.isAndroid;
      tester.view.physicalSize = mobile
          ? const Size(360, 640)
          : const Size(960, 640);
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
      Future<void> ready() async {
        for (var i = 0; i < 60; i++) {
          if (tester
                  .widget<InpaintEditor>(find.byType(InpaintEditor))
                  .controller
                  .requestSize !=
              null) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      }

      await ready();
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
      await ready();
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
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
