import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_illustrations.dart';
import 'package:novel_ai_desktop/features/story/story_markdown_view.dart';

const _variants = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.iOS,
  TargetPlatform.android,
});
const _text = '## Tide\r\n\r\nMoon 🌕 rises.\r\n\r\nThe last boat.\r\n\r\n';
Finder _key(String name) => find.byKey(ValueKey(name));

class _Harness {
  _Harness(this.tester);
  final WidgetTester tester;
  final reader = GlobalKey<StoryMarkdownViewState>();
  late StateSetter update;
  String content = _text;
  bool editable = true;
  StoryIllustration art = const StoryIllustration(
    id: 'art',
    offset: 0,
    caption: 'Harbour',
    widthPercent: 60,
    alignment: 'left',
  );
  int tapped = 0, edited = 0, moved = 0;
  final widths = <int>[];
  final drops = <(String, int)>[];
  double get width => DesktopPlatform.isMobile ? 320 : 600;
  Finder get picture => _key('story-inline-art');
  StoryMarkdownViewState get state => reader.currentState!;

  Future<void> open({bool image = true}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 660);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return StoryMarkdownView(
                key: reader,
                storyId: 's',
                content: content,
                zh: true,
                adventureMode: false,
                fontPreset: StoryFontPreset.systemSans,
                fontSize: 15,
                lineHeight: 1.45,
                illustrations: [
                  if (image) (image: art, offset: art.offset, cover: false),
                ],
                onDropIllustration: (id, at) => drops.add((id, at)),
                illustrationBuilder: (position) => StoryInlineArt(
                  storyId: 's',
                  position: position,
                  zh: true,
                  loadCloud: (_) async => null,
                  onTap: () => tapped++,
                  onEdit: editable ? () => edited++ : null,
                  onMove: editable ? () => moved++ : null,
                  onResize: editable
                      ? (value) {
                          widths.add(value);
                          setState(
                            () => art = art.copyWith(widthPercent: value),
                          );
                        }
                      : null,
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (image && !DesktopPlatform.isMobile) {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(picture));
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
    }
  }

  Future<void> resize(double fraction) async {
    final handle = _key('story-art-resize-art');
    final drag = await tester.startGesture(tester.getCenter(handle));
    final count = widths.length;
    await drag.moveBy(Offset((width - 56) * fraction, 0));
    await tester.pump();
    expect(widths.length, count);
    await drag.up();
    await tester.pumpAndSettle();
  }
}

void main() {
  test('reader keeps raw source boundaries around markup and CRLF', () {
    const text =
        '# Title\r\n\r\n> Line\r\n> Quote\r\n\r\n- A\r\n\r\n***\r\n\r\n\x60\x60\x60\r\ncode\r\n\x60\x60\x60\r\n\r\nA🌤B';
    final blocks = parseStoryMarkdownBlocks(
      text,
      illustrations: [
        (
          image: const StoryIllustration(id: 'sun'),
          offset: text.indexOf('🌤') + 2,
          cover: false,
        ),
      ],
    );
    expect(blocks.map((b) => text.substring(b.sourceStart, b.sourceEnd)), [
      '# Title',
      '> Line\r\n> Quote',
      '- A',
      '***',
      '\x60\x60\x60\r\ncode\r\n\x60\x60\x60',
      'A🌤',
      '',
      'B',
    ]);
  });

  testWidgets(
    'inline width and alignment follow the frame, controls commit on release',
    (tester) async {
      final h = _Harness(tester);
      await h.open();
      final box = h.width - 56;
      expect(tester.getSize(h.picture).width, closeTo(box * .6, .05));
      expect(tester.getTopLeft(h.picture).dx, closeTo(28, .05));
      await h.resize(.2);
      expect(h.widths, [80]);
      expect(tester.getSize(h.picture).width, closeTo(box * .8, .05));
      h.update(() => h.art = h.art.copyWith(alignment: 'right'));
      await tester.pumpAndSettle();
      expect(tester.getTopRight(h.picture).dx, closeTo(h.width - 28, .05));
      await h.resize(.2);
      expect(h.widths, [80, 60]);
      h.update(() => h.art = h.art.copyWith(alignment: 'center'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(h.picture).dx, closeTo(h.width / 2, .05));
      await h.resize(-.3);
      expect(h.widths.last, 10);
      await tester.tap(h.picture);
      await tester.tap(_key('story-art-edit-art'));
      await tester.tap(_key('story-art-move-art'));
      await tester.pumpAndSettle();
      expect((h.tapped, h.edited, h.moved), (1, 1, 1));
      expect(h.drops, isEmpty);
      h.update(() => h.editable = false);
      await tester.pumpAndSettle();
      expect(_key('story-art-resize-art'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _variants,
  );

  testWidgets('move handle and native drop share paragraph edges and marker', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.open();
    final finder = find.text('The last boat.', findRichText: true);
    final rect = tester.getRect(finder);
    final start = rect.topCenter + const Offset(0, 2);
    final end = rect.bottomCenter + const Offset(0, 9);
    expect(h.state.offsetForGlobalPoint(start), _text.indexOf('The last'));
    expect(h.state.offsetForGlobalPoint(end), _text.indexOf('boat.') + 5);
    expect(h.state.offsetForGlobalPoint(const Offset(14, 580)), _text.length);
    expect(h.state.offsetForGlobalPoint(const Offset(-1, 5)), isNull);
    h.state.showExternalDrop(start);
    await tester.pump();
    final line = _key('story-drop-line');
    expect(line, findsOneWidget);
    final firstY = tester.getCenter(line).dy;
    h.state.showExternalDrop(end);
    await tester.pump();
    expect(tester.getCenter(line).dy, greaterThan(firstY));
    h.state.showExternalDrop(null);
    await tester.pump();
    expect(line, findsNothing);

    final gesture = await tester.startGesture(
      tester.getCenter(_key('story-art-move-art')),
    );
    await gesture.moveBy(const Offset(0, 28));
    await tester.pump();
    await gesture.moveTo(start);
    await tester.pump();
    expect(line, findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(line, findsNothing);
    expect(h.drops, [('art', _text.indexOf('The last'))]);
    expect((h.tapped, h.moved), (0, 0));
    expect(tester.takeException(), isNull);
  }, variant: _variants);

  testWidgets('empty reader accepts an external image at the beginning', (
    tester,
  ) async {
    final h = _Harness(tester)..content = '';
    await h.open(image: false);
    expect(h.state.offsetForGlobalPoint(const Offset(110, 180)), 0);
    h.state.showExternalDrop(const Offset(110, 180));
    await tester.pump();
    expect(_key('story-drop-line'), findsOneWidget);
    h.state.showExternalDrop(null);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('cover edit action fits a 320px viewport', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    String? action;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showStoryArtwork(
                context,
                image: const StoryIllustration(
                  id: 'cover',
                  coverOnly: true,
                  caption: 'Long name for the cover page',
                ),
                zh: false,
                isCover: true,
                loadCloud: (_) async => null,
                onAction: (value) => action = value,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(_key('story-art-dialog-edit'));
    await tester.pumpAndSettle();
    expect(action, 'edit');
    expect(tester.takeException(), isNull);
  });
}
