import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/shell/desktop_shell.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);
const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});
const _all = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.android,
  TargetPlatform.iOS,
});
const _doc = StoryDocument(
  id: 'sample',
  title: '云桥',
  book: StoryBook(
    chapters: [
      StoryChapter(id: 'a', title: '云端', text: 'Cloudy day\n\n'),
      StoryChapter(id: 'b', title: '夜雨', text: 'Quiet evening\nRoad'),
    ],
  ),
);

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _App extends AppController {
  _App() : super(storage: _Storage());
  final calls = <({String chapter, int offset, int count})>[];
  @override
  Future<bool> insertStoryImages({
    required StoryDocument target,
    required String chapterId,
    required int offset,
    required List<Uint8List> images,
  }) async {
    expectSync(target.id, 'sample');
    expectSync(images.first, _png);
    calls.add((chapter: chapterId, offset: offset, count: images.length));
    return true;
  }

  @override
  Future<Uint8List?> loadCloudImageBytesById(String id) async => _png;
}

class _Picker extends FileSelectorPlatform {
  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    expectSync(
      acceptedTypeGroups!.single.extensions,
      containsAll(['png', 'webp', 'jpeg', 'gif']),
    );
    return [
      XFile.fromData(_png, name: 'A.png'),
      XFile.fromData(_png, name: 'B.png'),
    ];
  }
}

class _Drop extends DropItemFile {
  _Drop() : super('art.png');
  @override
  Future<Uint8List> readAsBytes() async => _png;
  @override
  Future<int> length() async => _png.length;
}

Finder get _body => find.byWidgetPredicate((w) => w is TextField && w.expands);
Future<_App> _open(WidgetTester tester, {bool shell = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(320, 650)
      : const Size(1440, 900);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _App();
  addTearDown(c.dispose);
  c.setStudioMode(StudioWorkspaceMode.story);
  c.updateActiveStory(_doc, bumpContentVersion: true, immediatePersist: true);
  c.updateStoryConfig(c.storyConfig.copyWith(viewMode: StoryViewMode.edit));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: shell
          ? DesktopShell(controller: c)
          : Scaffold(
              body: ListenableBuilder(
                listenable: c,
                builder: (_, _) => StoryStudioPage(controller: c),
              ),
            ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _paste(WidgetTester tester) async {
  final mod = DesktopPlatform.isMacOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(mod);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
  await tester.sendKeyUpEvent(mod);
  await tester.pumpAndSettle();
}

Future<_App> _openLayout(WidgetTester tester) async {
  final c = await _open(tester);
  c.selectChapter('b');
  final image = c.attachImageToStory(
    storyId: 'sample',
    chapterId: 'b',
    offset: 3,
    cloudFileId: 'one',
    alsoAddToStoryCollection: false,
  )!;
  await tester.pumpAndSettle();
  final tile = find.byKey(ValueKey(image.id));
  if (DesktopPlatform.isMobile) {
    await tester.longPress(tile);
  } else {
    await tester.tap(
      tile,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
  }
  await tester.pumpAndSettle();
  await tester.tap(find.text('位置与大小'));
  await tester.pumpAndSettle();
  return c;
}

void main() {
  testWidgets(
    'Native paste inserts at a chapter-local caret and text paste keeps Flutter selection semantics',
    (tester) async {
      final c = await _open(tester);
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('novelai_desktop/window');
      bool image = true;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'readImages' && image ? [_png] : null,
      );
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': 'fog'} : null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      await tester.showKeyboard(_body);
      final field = tester.widget<TextField>(_body).controller!;
      field.selection = const TextSelection.collapsed(offset: 15);
      await tester.pump();
      await _paste(tester);
      expect(c.calls, [(chapter: 'b', offset: 3, count: 1)]);
      expect(field.text, _doc.content);
      image = false;
      field.selection = const TextSelection(baseOffset: 0, extentOffset: 6);
      await _paste(tester);
      expect(field.text, 'fog day\n\nQuiet evening\nRoad');
      expect(c.calls.length, 1);
      await tester.pump(const Duration(seconds: 4));
    },
    variant: _desktop,
  );

  testWidgets(
    'Local multi-select and explicit paste work in the chapter toolbar',
    (tester) async {
      final c = await _open(tester);
      c.selectChapter('b');
      await tester.pumpAndSettle();
      final previous = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _Picker();
      addTearDown(() => FileSelectorPlatform.instance = previous);
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('novelai_desktop/window');
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'readImages' ? [_png] : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final field = tester.widget<TextField>(_body).controller!;
      field.selection = const TextSelection.collapsed(offset: 4);
      for (final option in ['从本地选择', '粘贴图片']) {
        await tester.tap(find.byKey(const ValueKey('story-insert-art')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(PopupMenuItem<String>, option));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
      }
      expect(c.calls, [
        (chapter: 'b', offset: 4, count: 2),
        (chapter: 'b', offset: 4, count: 1),
      ]);
      expect(tester.takeException(), isNull);
    },
    variant: _all,
  );

  testWidgets(
    'Dropping a file into the shell follows the pointer in prose, leaving image studio alone',
    (tester) async {
      final c = await _open(tester, shell: true);
      final drop = tester.widget<DropTarget>(find.byType(DropTarget).first);
      final editor = find.descendant(
        of: _body,
        matching: find.byType(EditableText),
      );
      final render = tester.state<EditableTextState>(editor).renderEditable;
      final point = render.localToGlobal(
        render.getLocalRectForCaret(const TextPosition(offset: 3)).center,
      );
      drop.onDragEntered!(
        DropEventDetails(localPosition: point, globalPosition: point),
      );
      await tester.pumpAndSettle();
      expect(find.text('松手插入故事图片'), findsOneWidget);
      drop.onDragDone!(
        DropDoneDetails(
          files: [_Drop()],
          localPosition: point,
          globalPosition: point,
        ),
      );
      await tester.pumpAndSettle();
      expect(c.calls, [(chapter: 'a', offset: 3, count: 1)]);
      expect(c.studioMode, StudioWorkspaceMode.story);
      await tester.pump(const Duration(seconds: 4));
    },
    variant: _desktop,
  );

  testWidgets(
    'Dragging a thumbnail to a text caret relocates the existing image, with no new text',
    (tester) async {
      final c = await _open(tester);
      final image = c.attachImageToStory(
        storyId: 'sample',
        chapterId: 'b',
        offset: 4,
        cloudFileId: 'one',
        alsoAddToStoryCollection: false,
      )!;
      await tester.pumpAndSettle();
      final tile = find.byKey(ValueKey(image.id));
      final editable = find.descendant(
        of: _body,
        matching: find.byType(EditableText),
      );
      final render = tester.state<EditableTextState>(editable).renderEditable;
      final target = render.localToGlobal(
        render.getLocalRectForCaret(const TextPosition(offset: 5)).center,
      );
      final pointer = await tester.startGesture(
        tester.getCenter(tile),
        kind: PointerDeviceKind.mouse,
      );
      await pointer.moveBy(const Offset(0, 32));
      await tester.pump();
      await pointer.moveTo(target);
      await tester.pump();
      await pointer.up();
      await tester.pumpAndSettle();
      final moved = c.activeStory.illustrations.single;
      expect(moved.id, image.id);
      expect(moved.chapterId, 'a');
      expect(moved.offset, 5);
      expect(c.activeStory.content, _doc.content);
      await tester.pump(const Duration(seconds: 4));
    },
    variant: _desktop,
  );
  testWidgets(
    'Placement controls apply size, alignment and chapter end, with undo and redo',
    (tester) async {
      final c = await _openLayout(tester);
      for (final label in ['50%', '居右', '章末', '应用']) {
        final control = find.text(label).last;
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.tap(control);
        await tester.pumpAndSettle();
      }
      StoryIllustration current() => c.activeStory.illustrations.single;
      expect(current().widthPercent, 50);
      expect(current().alignment, 'right');
      expect(current().offset, -1);
      c.undoLastStoryContinuation();
      expect(current().widthPercent, 100);
      expect(current().offset, 3);
      c.redoLastStoryChange();
      expect(current().widthPercent, 50);
      expect(current().offset, -1);
      expect(c.activeStory.content, _doc.content);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: _all,
  );

  testWidgets(
    'Moving to a paragraph in a different chapter preserves the original text',
    (tester) async {
      final c = await _openLayout(tester);
      for (final option in [
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(ListTile),
            )
            .first,
        find.text('云端').last,
        find.text('选段落').last,
        find.text('Cloudy day').last,
        find.text('应用').last,
      ]) {
        await tester.ensureVisible(option);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
      }
      StoryIllustration current() => c.activeStory.illustrations.single;
      expect(current().chapterId, 'a');
      expect(current().offset, 10);
      expect(c.activeStory.content, _doc.content);
      c.undoLastStoryContinuation();
      expect(current().chapterId, 'b');
      expect(current().offset, 3);
      c.redoLastStoryChange();
      expect(current().chapterId, 'a');
      expect(current().offset, 10);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: _all,
  );
}
