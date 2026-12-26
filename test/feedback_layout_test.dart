import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _Storage());

  int generated = 0;
  bool _queued = false;

  @override
  bool get isLoggedIn => true;
  @override
  bool get isGenerating => _queued;
  @override
  bool get isClientQueueBatchRunning => _queued;

  @override
  Future<List<GeneratedImageResult>> generateImages() async {
    generated++;
    return const [];
  }

  void startQueue() {
    _queued = true;
    notifyListeners();
  }

  @override
  void cancelBatchGeneration() {
    _queued = false;
    notifyListeners();
  }
}

Future<_Controller> _open(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller()
    ..upsertSnippet(
      const Snippet(
        id: 'a',
        name: 'Portrait',
        category: '画风',
        target: SnippetTarget.positive,
        content: 'portrait',
      ),
    )
    ..upsertPreset(const Preset(id: 'p', name: 'Ocean', prompt: 'ocean'));
  addTearDown(c.dispose);
  await tester.pumpWidget(NovelAiDesktopApp(controller: c));
  await tester.pumpAndSettle();
  return c;
}

// The SnackBar widget includes transparent padding. Check the painted surface
// separately from the real hit tests over that padding.
Rect _surface(WidgetTester tester) => tester.getRect(
  find
      .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
      .first,
);

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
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
  const desktop = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.windows,
  });

  testWidgets(
    'Snippet and preset feedback leave Generate clickable through a resize',
    (tester) async {
      final c = await _open(tester, const Size(1366, 820));
      final generate = find.byType(StudioGenerateButton);
      await _tap(tester, 'Portrait');
      expect(find.textContaining('已加入'), findsOneWidget);
      expect(_surface(tester).width, lessThanOrEqualTo(400));
      expect(_surface(tester).right, lessThan(tester.getRect(generate).left));
      await tester.tap(generate.hitTestable());
      expect(c.generated, 1);
      await _tap(tester, '预设');
      await _tap(tester, 'Ocean');
      expect(find.textContaining('已应用预设'), findsOneWidget);
      tester.view.physicalSize = const Size(960, 680);
      await tester.pumpAndSettle();
      expect(_surface(tester).bottom, lessThan(tester.getRect(generate).top));
      await tester.tap(generate.hitTestable());
      expect(c.generated, 2);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    },
    variant: desktop,
  );

  testWidgets('Narrow screens keep Generate, stop and feedback actions live', (
    tester,
  ) async {
    final c = await _open(tester, const Size(360, 800));
    await _tap(tester, '词库 · 预设');
    await _tap(tester, 'Portrait');
    expect(find.text('去创作台').hitTestable(), findsOneWidget);
    await _tap(tester, '创作台');
    final generate = find.byType(StudioGenerateButton);
    expect(_surface(tester).bottom, lessThan(tester.getRect(generate).top));
    await tester.tap(generate.hitTestable());
    expect(c.generated, 1);
    await _tap(tester, '参数设置');
    c.startQueue();
    await tester.pump();
    // Direct SnackBars share the same placement as showStudioFeedback.
    ScaffoldMessenger.of(tester.element(generate))
      ..removeCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Queue started')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final stop = find.textContaining('停止剩余队列');
    expect(_surface(tester).bottom, lessThan(tester.getRect(generate).top));
    expect(_surface(tester).bottom, lessThan(tester.getRect(stop).top));
    await tester.tap(stop.hitTestable());
    await tester.pumpAndSettle();
    expect(c.isClientQueueBatchRunning, isFalse);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Long English preset names leave the large-text action usable', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = await _open(tester, const Size(360, 820));
    await _tap(tester, '词库 · 预设');
    final name = 'Blue ocean, gentle waves, sunset ' * 8;
    c
      ..setLanguage(AppLanguage.en)
      ..setLibraryTabIndex(2)
      ..upsertPreset(Preset(id: 'p', name: name, prompt: 'ocean'));
    await tester.pumpAndSettle();
    await _tap(tester, name.trim());
    expect(_surface(tester).height, lessThan(180));
    await _tap(tester, 'Open Studio');
    expect(find.byType(StudioGenerateButton).hitTestable(), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Narrow feedback supports undo and expires automatically', (
    tester,
  ) async {
    final c = await _open(tester, const Size(320, 760));
    await _tap(tester, '词库 · 预设');
    Future<void> delete() async {
      await tester.tap(find.byTooltip('词块操作'));
      await tester.pumpAndSettle();
      await _tap(tester, '删除词块');
      expect(c.snippets, isEmpty);
      expect(_surface(tester).left, greaterThanOrEqualTo(10));
      expect(_surface(tester).right, lessThanOrEqualTo(310));
      expect(find.text('撤销').hitTestable(), findsOneWidget);
    }

    await delete();
    await _tap(tester, '撤销');
    expect(c.snippets.single.id, 'a');
    await delete();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
