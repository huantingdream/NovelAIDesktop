import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/studio_page.dart';
import 'package:novel_ai_desktop/shared/widgets/split_image_compare.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

GeneratedImageResult _result(int seed) => GeneratedImageResult(
  bytes: base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  ),
  seed: seed,
  createdAt: DateTime.utc(2026, 1, seed),
  modelId: 'fixture',
  width: 1,
  height: 1,
  prompt: 'test',
  negativePrompt: '',
  savedPath: seed == 1 ? 'one.png' : null,
);

class _Controller extends AppController {
  _Controller() : super(storage: _Storage());
  @override
  final sessionResults = [_result(1), _result(2)];
  @override
  GeneratedImageResult get selectedResult => sessionResults.first;
  @override
  int get selectedResultIndex => 0;
  @override
  bool hasGeneratedCloudCopy(GeneratedImageResult image) => image.seed == 1;
  final deleted = <int>[];
  final saved = <int>[];
  @override
  Future<void> deleteGeneratedImage(GeneratedImageResult image) async {
    deleted.add(image.seed);
  }

  @override
  Future<String> ensureGeneratedImageSaved(GeneratedImageResult image) async {
    saved.add(image.seed);
    return image.savedPath ?? 'two.png';
  }
}

Future<_Controller> _show(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(360, 740)
      : const Size(1280, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller();
  addTearDown(c.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => StudioPage(controller: c),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _menu(WidgetTester tester, Offset at) async {
  if (DesktopPlatform.isMobile) {
    await tester.longPressAt(at);
  } else {
    await tester.tapAt(
      at,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
  }
  await tester.pumpAndSettle();
  expect(find.text('复制图片'), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  const platforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  });
  testWidgets(
    'Image actions let the user choose how to use a result before attaching it',
    (tester) async {
      final c = await _show(tester);
      if (!DesktopPlatform.isMobile) {
        c.toggleParamsPane();
        await tester.pumpAndSettle();
        expect(c.showParamsPane, isFalse);
      }
      await _menu(tester, tester.getCenter(find.byType(InteractiveViewer)));
      await _tap(tester, find.text('用于生图…'));
      expect(find.text('图生图底图'), findsOneWidget);
      expect(find.text('精准参考'), findsOneWidget);
      expect(find.text('风格迁移'), findsOneWidget);
      expect(c.studioImages.items, isEmpty);
      await _tap(tester, find.text('图生图底图'));
      for (var i = 0; i < 25 && c.studioImages.base == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(c.studioImages.base, isNotNull);
      if (DesktopPlatform.isMobile) {
        await _tap(tester, find.text('参数 (1)'));
      } else {
        expect(c.showParamsPane, isTrue);
        expect(find.text('正向提示词').hitTestable(), findsNothing);
      }
      expect(find.text('色彩校正'), findsOneWidget);
      expect(c.config.img2img?.strength, .7);
      expect(c.isGenerating, isFalse);
      expect(tester.takeException(), isNull);
    },
    variant: platforms,
  );
  testWidgets(
    'Canvas copy sends the PNG, deletion needs explicit confirmation on the captured result',
    (tester) async {
      final c = await _show(tester);
      final sent = <Object?>[];
      const channel = MethodChannel('novelai_desktop/window');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'copyPng') sent.add(call.arguments);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await _tap(tester, find.byTooltip('复制图片'));
      expect(sent.single, orderedEquals(c.selectedResult.bytes));
      await _menu(tester, tester.getCenter(find.byType(InteractiveViewer)));
      await _tap(tester, find.text('删除图片'));
      expect(find.textContaining('本地原图将被永久删除'), findsOneWidget);
      expect(find.textContaining('Google Drive'), findsOneWidget);
      await _tap(tester, find.text('取消'));
      expect(c.deleted, isEmpty);
      await _tap(tester, find.byTooltip('图片操作'));
      await _tap(tester, find.text('删除图片'));
      c.sessionResults.insert(0, _result(3));
      await _tap(tester, find.text('删除'));
      expect(c.deleted, [1]);
      expect(tester.takeException(), isNull);
    },
    variant: platforms,
  );

  testWidgets(
    'Filmstrip menus use the pressed thumbnail and ask before saving it to favorites',
    (tester) async {
      final c = await _show(tester);
      final last = find.byType(Image).last;
      await _menu(tester, tester.getCenter(last));
      await _tap(tester, find.text('加入收藏'));
      expect(c.saved, isEmpty);
      await _tap(tester, find.text('保存'));
      expect(c.saved, [2]);
      expect(c.isFavoriteImage('two.png'), isTrue);
      expect(c.selectedResult.seed, 1);
      await _tap(tester, find.byTooltip('图片操作'));
      await _tap(tester, find.text('加入分类'));
      expect(find.text('新建分类'), findsOneWidget);
      final album = c.upsertGalleryCollection(
        const GalleryCollection(id: '', name: 'Landscape'),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Landscape'));
      expect(
        c.collectionIdsForImageKey(c.galleryKeyForLocalPath('one.png')),
        contains(album.id),
      );
      await _tap(tester, find.text('完成'));
      expect(tester.takeException(), isNull);
    },
    variant: platforms,
  );

  testWidgets('Zoom menu closes only its preview after a confirmed deletion', (
    tester,
  ) async {
    final c = await _show(tester);
    await _tap(tester, find.byTooltip('全屏放大'));
    await _menu(tester, tester.getCenter(find.byType(InteractiveViewer).last));
    await _tap(tester, find.text('删除图片'));
    await _tap(tester, find.text('删除'));
    expect(c.deleted, [1]);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(StudioPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: platforms);

  testWidgets(
    'Context action targets the correct side of the comparison slider',
    (tester) async {
      final c = await _show(tester);
      await _tap(tester, find.byTooltip('对比'));
      final rect = tester.getRect(find.byType(SplitImageCompare));
      await _menu(tester, rect.center + Offset(rect.width / 4, 0));
      await _tap(tester, find.text('删除图片'));
      expect(find.textContaining('尚未保存'), findsOneWidget);
      await _tap(tester, find.text('删除'));
      expect(c.deleted, [2]);
    },
    variant: platforms,
  );
}
