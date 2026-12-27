import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_illustrations.dart';
import 'package:novel_ai_desktop/features/story/story_markdown_view.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';
import 'package:path/path.dart' as p;

const _book = StoryBook(
  chapters: [
    StoryChapter(id: 'a', title: 'Day', text: 'Dawn 🌤\r\n\r\n'),
    StoryChapter(id: 'b', title: 'Night', text: 'Stars\n\nMoon'),
    StoryChapter(id: 'empty', title: 'Photo', text: ''),
  ],
);

const _doc = StoryDocument(
  id: 's',
  title: 'Sample',
  book: _book,
  coverIllustrationId: 'first',
  illustrations: [
    StoryIllustration(
      id: 'first',
      chapterId: 'a',
      cloudFileId: 'one',
      offset: 0,
    ),
    StoryIllustration(
      id: 'duplicate',
      chapterId: 'a',
      cloudFileId: 'one',
      offset: 0,
    ),
    StoryIllustration(id: 'legacy', cloudFileId: 'old'),
    StoryIllustration(
      id: 'art',
      chapterId: 'b',
      cloudFileId: 'two',
      offset: 5,
      caption: 'Night sky',
    ),
    StoryIllustration(id: 'end', chapterId: 'a', cloudFileId: 'one'),
    StoryIllustration(
      id: 'solo',
      chapterId: 'empty',
      cloudFileId: 'photo',
      caption: 'Just a photo',
    ),
    StoryIllustration(id: 'unused', coverOnly: true, cloudFileId: 'cover'),
  ],
);

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _Storage());
  final loaded = <String>[];

  @override
  Future<Uint8List?> loadCloudImageBytesById(String id) async {
    loaded.add(id);
    return null;
  }

  @override
  List<GalleryItem> get galleryItems => [
    GalleryItem(
      fileName: 'scene.png',
      fileSize: 1,
      modifiedAt: DateTime(2025),
      folderName: 'test',
      path: p.join(
        'macos',
        'Runner',
        'Assets.xcassets',
        'AppIcon.appiconset',
        'app_icon_128.png',
      ),
    ),
  ];
}

Future<_Controller> _open(
  WidgetTester tester,
  StoryDocument doc,
  StoryViewMode mode, {
  String chapterId = '',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(320, 650)
      : const Size(1420, 880);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller();
  addTearDown(c.dispose);
  c.setStudioMode(StudioWorkspaceMode.story);
  c.updateActiveStory(doc, bumpContentVersion: true, immediatePersist: true);
  c.selectChapter(chapterId);
  c.updateStoryConfig(c.storyConfig.copyWith(viewMode: mode));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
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

void main() {
  testWidgets(
    'GIF copy makes a PNG for the native clipboard and leaves the original intact',
    (tester) async {
      final image = base64Decode(
        'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
      );
      final result = await tester.runAsync(() => storyClipboardPng(image));
      expect(result!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(
        base64Encode(image),
        'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
      );
    },
  );
  test('whole-book and chapter anchors use UTF16 positions and range ends', () {
    final start = _book.startOf('b');
    expect(storyArtAnchor(_book, '', TextSelection.collapsed(offset: start)), (
      chapterId: 'b',
      offset: 0,
    ));
    expect(
      storyArtAnchor(
        _book,
        '',
        TextSelection(baseOffset: 0, extentOffset: start),
      ),
      (chapterId: 'a', offset: start),
    );
    expect(
      storyArtAnchor(_book, '', TextSelection.collapsed(offset: start + 2)),
      (chapterId: 'b', offset: 2),
    );
    expect(
      storyArtAnchor(
        _book,
        'b',
        const TextSelection.collapsed(offset: 1),
        previewText: 'Moon',
      ),
      (chapterId: 'b', offset: 11),
    );
    expect(
      storyArtAnchor(_book, 'empty', const TextSelection.collapsed(offset: 0)),
      (chapterId: 'empty', offset: 0),
    );
    expect(safeStoryOffset('🌤\r\n', 1), 2);
    expect(safeStoryOffset('🌤\r\n', 3), 4);
    expect(storyParagraphAt('One\r\n\r\nTwo\r\n\r\nThree', 8), 'Two');
    expect(storyParagraphAt('One\n\nTwo\nlines\n\n', 16), 'Two\nlines');
  });

  test('whole book deduplicates images at a single position, keeps later placements', () {
    final all = storyArtPositions(_doc, '');
    expect(all.first.cover, isTrue);
    expect(all.map((p) => p.image.id), [
      'first',
      'end',
      'art',
      'legacy',
      'solo',
    ]);
    expect(all[2].offset, _book.startOf('b') + 5);
    final a = storyArtPositions(_doc, 'a');
    expect(a.map((p) => p.image.id), ['first', 'end']);
    expect(a.last.offset, _book.editorText('a')!.length);
    expect(a.first.cover, isFalse);
    expect(storyArtPositions(_doc, 'b').single.image.id, 'art');
    expect(storyArtPositions(_doc, 'empty').single.image.id, 'solo');
    expect(storyStripImages(_doc, 'b').map((p) => p.id), [
      'legacy',
      'art',
      'unused',
    ]);
    final legacy = const StoryDocument(
      id: 's',
      title: 'Old',
      coverImagePath: 'old.png',
    );
    expect(storyArtPositions(legacy, '').single.image.imagePath, 'old.png');
    expect(storyArtPositions(legacy, '').single.cover, isTrue);
  });

  test('the same image at one anchor can have separate layouts', () {
    final doc = _doc.copyWith(
      illustrations: [
        _doc.illustrations.first,
        _doc.illustrations[1].copyWith(widthPercent: 50),
      ],
    );
    final positions = storyArtPositions(doc, 'a');
    expect(positions.map((p) => p.image.widthPercent), [100, 50]);
  });

  test(
    'blank chapters, UTF16, inline marks, headings and fences remain intact',
    () {
      List<StoryMdBlock> render(String text, List<int> offsets) =>
          parseStoryMarkdownBlocks(
            text,
            illustrations: [
              for (final offset in offsets)
                (
                  offset: offset,
                  image: StoryIllustration(id: '$offset'),
                  cover: false,
                ),
            ],
          );
      expect(render('', [0]).single.kind, StoryMdBlockKind.illustration);
      const source =
          '## Header\r\n\r\nSky🌤river **night** stars\r\n\r\n~~~\r\n';
      final blocks = render(source, [
        0,
        3,
        source.indexOf('🌤') + 1,
        source.indexOf('night') + 1,
      ]);
      expect(blocks.map((b) => b.art == null ? b.text : 'IMAGE'), [
        'IMAGE',
        'Header',
        'IMAGE',
        'Sky🌤',
        'IMAGE',
        'river **night**',
        'IMAGE',
        'stars',
        '~~~',
      ]);
      final code = render('\x60\x60\x60\nabc\ndef\n\x60\x60\x60\n\nNext', [5]);
      expect(code.map((b) => b.kind), [
        StoryMdBlockKind.codeBlock,
        StoryMdBlockKind.illustration,
        StoryMdBlockKind.paragraph,
      ]);
      expect(code.first.text, 'abc\ndef');
      expect(code.last.text, 'Next');
    },
  );

  testWidgets('long manuscripts build pictures lazily as the reader scrolls', (
    tester,
  ) async {
    final content = List.filled(2500, '清晨的第一班船驶过了港口。').join('\n\n');
    var renders = 0;
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: StoryMarkdownView(
            content: content,
            zh: true,
            fontPreset: StoryFontPreset.systemSans,
            fontSize: 16,
            lineHeight: 1.7,
            adventureMode: false,
            scrollController: scroll,
            illustrations: [
              (
                image: const StoryIllustration(id: 'end'),
                offset: content.length,
                cover: false,
              ),
            ],
            illustrationBuilder: (_) {
              renders++;
              return const Text('End picture');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(renders, 0);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('End picture'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reader filters gallery strip, renders image-only chapter and zooms',
    (tester) async {
      final c = await _open(
        tester,
        _doc,
        StoryViewMode.preview,
        chapterId: 'empty',
      );
      expect(find.text('故事插图 (3)'), findsOneWidget);
      expect(find.text('Just a photo'), findsOneWidget);
      expect(find.text('Night sky'), findsNothing);
      expect(c.loaded, ['photo']);
      final art = find.byKey(const ValueKey('story-inline-solo'));
      await tester.ensureVisible(art);
      await tester.pumpAndSettle();
      await tester.tap(art);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('story-art-viewer')), findsOneWidget);
      await tester.tap(find.byTooltip('设为封面'));
      await tester.pumpAndSettle();
      expect(c.activeStory.coverIllustrationId, 'solo');
      c.selectChapter('b');
      await tester.pumpAndSettle();
      expect(find.text('Night sky'), findsOneWidget);
      expect(art, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'unavailable synced assets never fall back to unverified Drive bytes',
    (tester) async {
      final doc = _doc.copyWith(
        illustrations: const [
          StoryIllustration(
            id: 'lost',
            assetHash: 'fixture',
            cloudFileId: 'remote',
            chapterId: 'empty',
          ),
        ],
      );
      final c = await _open(
        tester,
        doc,
        StoryViewMode.preview,
        chapterId: 'empty',
      );
      expect(find.text('图片暂不可用，请重新同步'), findsOneWidget);
      expect(c.loaded, isEmpty);
      await tester.tap(find.byKey(const ValueKey('story-inline-lost')));
      await tester.pumpAndSettle();
      expect(c.loaded, isEmpty);
      expect(find.byKey(const ValueKey('story-art-viewer')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'split mode shows local cover and inline art, shelf reads ID-only cover',
    (tester) async {
      final local = p.join(
        'macos',
        'Runner',
        'Assets.xcassets',
        'AppIcon.appiconset',
        'app_icon_128.png',
      );
      final doc = _doc.copyWith(
        illustrations: [
          StoryIllustration(id: 'first', imagePath: local, coverOnly: true),
          const StoryIllustration(
            id: 'inside',
            chapterId: 'a',
            cloudFileId: 'one',
            offset: 2,
          ),
        ],
      );
      await _open(tester, doc, StoryViewMode.split);
      expect(find.byKey(const ValueKey('story-cover')), findsOneWidget);
      expect(find.byKey(const ValueKey('shelf-cover-s')), findsOneWidget);
      final reader = tester.widget<StoryMarkdownView>(
        find.byType(StoryMarkdownView),
      );
      expect(reader.illustrations.map((p) => p.image.id), ['first', 'inside']);
      final scroll = reader.scrollController!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('story-inline-inside')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'gallery and AI illustration actions use current full-book caret and excerpt',
    (tester) async {
      final doc = _doc.copyWith(
        illustrations: const [],
        coverIllustrationId: '',
      );
      final c = await _open(tester, doc, StoryViewMode.edit);
      final editor = tester
          .widgetList<TextField>(find.byType(TextField))
          .firstWhere((field) => field.expands)
          .controller!;
      final offset = _book.startOf('b') + 3;
      editor.selection = TextSelection.collapsed(offset: offset);
      await tester.pumpAndSettle();
      await tester.tap(find.text('关联画廊插图'));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Image),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(c.activeStory.illustrations.single.chapterId, 'b');
      expect(c.activeStory.illustrations.single.offset, 3);
      editor.selection = TextSelection.collapsed(offset: offset);
      await tester.tap(find.text('为本段配图'));
      await tester.pumpAndSettle();
      expect(c.pendingStoryIllustration!.chapterId, 'b');
      expect(c.pendingStoryIllustration!.offset, 3);
      expect(c.pendingStoryIllustration!.excerpt, 'Stars');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );
}
