import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _Storage());

  final requested = <String>[];
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  @override
  Future<Uint8List?> loadCloudImageBytesById(String id) async {
    requested.add(id);
    return png;
  }
}

const _platforms = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.android,
  TargetPlatform.iOS,
});

Future<_Controller> _open(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(390, 844)
      : const Size(1440, 900);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller();
  addTearDown(c.dispose);
  final starters = c.stories;
  c.importStoryText(title: 'Alpha', content: 'Opening scene');
  for (final story in starters) {
    c.deleteStory(story.id);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: ListenableBuilder(
        listenable: c,
        builder: (_, _) => Scaffold(body: StoryStudioPage(controller: c)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester, Finder target) async {
  if (DesktopPlatform.isMobile) {
    await tester.longPress(target.hitTestable());
  } else {
    await tester.tap(
      target.hitTestable(),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
  }
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String label) =>
    _tap(tester, find.widgetWithText(PopupMenuItem<String>, label));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });

  testWidgets('Story menu targets the original row without selecting it', (
    tester,
  ) async {
    final c = await _open(tester);
    final alpha = c.activeStory.id;
    final beta = c.createBlankStory(title: 'Beta').id;
    await tester.pumpAndSettle();
    if (DesktopPlatform.isMobile) {
      await _tap(tester, find.byTooltip('故事书架'));
    }
    await _menu(tester, find.text('Alpha'));
    expect(c.activeStory.id, beta);
    c.toggleStoryPin(alpha);
    await tester.pumpAndSettle();
    await _choose(tester, '复制故事');
    expect(c.activeStory.title, 'Alpha (副本)');
    await _tap(tester, find.text('Beta'));
    expect(c.activeStory.id, beta);
  }, variant: _platforms);

  testWidgets('Lore actions follow the entry ID but never cross stories', (
    tester,
  ) async {
    final c = await _open(tester);
    for (final name in ['Iris', 'Leo']) {
      c.upsertLorebookEntry(
        LorebookEntry(
          id: name,
          name: name,
          keys: [name],
          content: 'Pilot: $name',
        ),
      );
    }
    await tester.pumpAndSettle();
    if (DesktopPlatform.isMobile) {
      await _tap(tester, find.byTooltip('记忆、设定集与模型'));
    }
    await _tap(tester, find.text('设定集 (2)'));
    await _menu(tester, find.text('Leo'));
    c.deleteLorebookEntry('Iris');
    await tester.pumpAndSettle();
    await _choose(tester, '存为词块');
    expect(
      c.snippets.singleWhere((e) => e.name == 'Leo').content,
      'Pilot: Leo',
    );
    await _menu(tester, find.text('Leo'));
    c.duplicateStory(c.activeStory.id);
    await tester.pumpAndSettle();
    await _choose(tester, '删除词条');
    expect(c.stories.every((s) => s.lorebook.single.id == 'Leo'), isTrue);
    await _menu(tester, find.text('Leo'));
    await _choose(tester, '去生图画立绘');
    expect(c.pendingStoryIllustration?.excerpt, contains('Pilot: Leo'));
    expect(find.byType(BottomSheet), findsNothing);
  }, variant: _platforms);

  testWidgets(
    'Dragging across story art scrolls the strip without opening any menu',
    (tester) async {
      final c = await _open(tester);
      for (var index = 0; index < 20; index++) {
        c.attachImageToStory(
          storyId: c.activeStory.id,
          cloudFileId: 'illustration-$index',
          alsoAddToStoryCollection: false,
        );
      }
      await tester.pumpAndSettle();
      final first = find.byKey(ValueKey(c.activeStory.illustrations.first.id));
      final list = find
          .ancestor(of: first, matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(list).position;
      expect(position.pixels, 0);
      await tester.drag(first.hitTestable(), const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(PopupMenuItem<String>), findsNothing);
    },
    variant: _platforms,
  );

  testWidgets(
    'Cloud illustrations copy their original PNG and still open on tap',
    (tester) async {
      final c = await _open(tester);
      final image = c.attachImageToStory(
        storyId: c.activeStory.id,
        cloudFileId: 'first',
        caption: 'Cloud illustration',
      )!;
      await tester.pumpAndSettle();
      const channel = MethodChannel('novelai_desktop/window');
      final messenger = tester.binding.defaultBinaryMessenger;
      final copies = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'copyPng') return null;
        copies.add(call.arguments);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final tile = find.byKey(ValueKey(image.id));
      await _menu(tester, tile);
      expect(find.byType(AlertDialog), findsNothing);
      c.attachImageToStory(storyId: c.activeStory.id, cloudFileId: 'second');
      await tester.pumpAndSettle();
      await _choose(tester, '复制图片');
      expect(c.requested, ['first']);
      expect(copies.single, orderedEquals(c.png));
      await _tap(tester, tile);
      expect(find.text('Cloud illustration'), findsOneWidget);
      await _tap(tester, find.text('关闭'));
      await _menu(tester, tile);
      await _choose(tester, '移除关联');
      expect(c.activeStory.illustrations.single.cloudFileId, 'second');
    },
    variant: _platforms,
  );
}
