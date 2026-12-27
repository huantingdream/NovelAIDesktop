import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/story_book_files.dart';
import 'package:novel_ai_desktop/features/story/story_file_transfer.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

const _text = '第一卷 落日\n第一章 山\n山 & 水 <不会执行> "甲乙" 🕯\n\n第二章 海\n云上见。\n';
StoryBook _book() {
  final parsed = StoryBook.fromText(_text);
  return parsed.copyWith(
    outline: 'private-outline',
    chapters: [
      for (final chapter in parsed.chapters)
        chapter.copyWith(
          summary: 'private-summary',
          memory: 'private-memory',
          authorsNote: 'private-note',
        ),
    ],
  );
}

Uint8List _externalEpub({
  String? extraFile,
  String firstHref = '../text/1.xhtml',
  String extraXml = '',
}) {
  final archive = Archive();
  void add(String path, String body) => archive.addFile(
    ArchiveFile.bytes(path, utf8.encode(body))
      ..compression = CompressionType.none,
  );
  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfiles><rootfile full-path="OPS/opf/book.opf"/></rootfiles></container>',
  );
  add(
    'OPS/opf/book.opf',
    '''<package xmlns:dc="http://purl.org/dc/elements/1.1/">
    <metadata><dc:title>Flight</dc:title></metadata>
    <manifest>
      <item id="one" href="$firstHref" media-type="application/xhtml+xml"/>
      <item id="two" href="../text/%32.xhtml" media-type="application/xhtml+xml"/>
      <item id="navigation" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    </manifest>
    <spine><itemref idref="navigation"/><itemref idref="two"/><itemref idref="one"/></spine>
    </package>''',
  );
  add(
    'OPS/text/1.xhtml',
    '<html><body><h1>Finish</h1><p>A <b>final</b> line.</p></body></html>',
  );
  add('OPS/text/2.xhtml', '''$extraXml<html><body><h2>Start</h2>
    <style>skip-me</style><p>Sun &amp; Moon<br/>Day</p>
    <script>skip-me</script><object data="skip-me"/><p hidden="hidden">skip-me</p>
    </body></html>''');
  if (extraFile != null) add(extraFile, 'bad');
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  for (final format in BookFileFormat.values) {
    test(
      'Whole book ${format.label} retains chapters, volume and manuscript only',
      () {
        final bytes = StoryBookFiles.encode('薄暮', _book(), format);
        final item = StoryBookFiles.decode(bytes, '薄暮.${format.extension}');
        expect(item.title, '薄暮');
        expect(item.book.content, _text);
        expect(item.book.volumes.single.title, '第一卷 落日');
        expect(item.book.chapters.map((c) => c.title), ['第一章 山', '第二章 海']);
        expect(item.book.chapters.last.volumeId, item.book.volumes.single.id);
        expect(item.book.outline, isEmpty);
        if (format == BookFileFormat.epub) {
          final files = ZipDecoder().decodeBytes(bytes, verify: true);
          expect(files.first.name, 'mimetype');
          expect(files.first.compression, CompressionType.none);
          expect(utf8.decode(files.first.content), 'application/epub+zip');
          expect(ByteData.sublistView(bytes).getUint16(28, Endian.little), 0);
          expect(files.findFile('EPUB/nav.xhtml'), isNotNull);
          for (final f in files) {
            expect(utf8.decode(f.content), isNot(contains('private-')));
          }
        } else {
          expect(utf8.decode(bytes), isNot(contains('private-')));
        }
      },
    );
    test('Single chapter ${format.label} excludes adjacent chapters', () {
      final book = _book();
      final data = StoryBookFiles.encode(
        '薄暮',
        book,
        format,
        chapterId: book.chapters.last.id,
      );
      final loaded = StoryBookFiles.decode(data, '第二章 海.${format.extension}');
      expect(loaded.book.chapters, hasLength(1));
      expect(loaded.book.content, contains('云上见'));
      expect(loaded.book.content, isNot(contains('第一章')));
      if (format == BookFileFormat.markdown) {
        expect('第二章 海'.allMatches(utf8.decode(data)), hasLength(1));
      }
      expect(
        () => StoryBookFiles.encode('薄暮', book, format, chapterId: 'removed'),
        throwsFormatException,
      );
    });
  }

  test('Reads title, H2 chapters and Unicode BOMs', () {
    const markdown = '# A Book\n\n## One\nA\n## Two\nB';
    final parsed = StoryBookFiles.decode(
      utf8.encode('\uFEFF$markdown'),
      'filename.MARKDOWN',
    );
    expect(parsed.title, 'A Book');
    expect(parsed.book.chapters.map((c) => c.title), ['One', 'Two']);
    final utf16bytes = Uint8List.fromList([
      255,
      254,
      for (final code in '第一章\r\n诗'.codeUnits) ...[code & 255, code >> 8],
    ]);
    expect(
      StoryBookFiles.decode(utf16bytes, 'book.TXT').book.content,
      '第一章\n诗',
    );
    final headings = StoryBookFiles.decode(
      utf8.encode('# First\nA\n# Second\nB'),
      'book.md',
    );
    expect(headings.book.chapters, hasLength(2));
  });

  test('EPUB follows spine order, resolves contained relative paths and ignores executable content', () {
    final read = StoryBookFiles.decode(_externalEpub(), 'book.EPUB');
    expect(read.title, 'Flight');
    expect(read.book.chapters.map((e) => e.title), ['Start', 'Finish']);
    expect(read.book.content, contains('Sun & Moon\nDay'));
    expect(read.book.content, contains('A final line.'));
    expect(read.book.content, isNot(contains('skip-me')));
  });

  test('Rejects unsafe paths, external XML entities, malformed files and expansion claims', () {
    final oversized = _externalEpub();
    final view = ByteData.sublistView(oversized);
    for (var i = 0; i <= oversized.length - 46; i++) {
      if (view.getUint32(i, Endian.little) == 0x02014b50) {
        view.setUint32(i + 24, 0x70000000, Endian.little);
        break;
      }
    }
    for (final input in [
      _externalEpub(extraFile: '../outside'),
      _externalEpub(extraFile: r'C:\outside'),
      _externalEpub(firstHref: '%2e%2e/%2e%2e/%2e%2e/1.xhtml'),
      _externalEpub(firstHref: 'https://example.invalid/a'),
      _externalEpub(extraXml: '<!DOCTYPE html [<!ENTITY sample "unsafe">]>'),
      oversized,
      Uint8List.fromList([1, 2, 3]),
    ]) {
      expect(
        () => StoryBookFiles.decode(input, 'book.epub'),
        throwsFormatException,
      );
    }
  });

  test('Append remaps local chapter and volume IDs, keeps order and previous metadata', () {
    final base = _book().copyWith(
      deletedChapters: {'removed': 25},
      deletedVolumes: {'old': 26},
    );
    final incoming = (title: 'Appendix', book: StoryBook.fromText(_text));
    final result = StoryBookFiles.append(base, incoming);
    expect(result.chapters.take(2), base.chapters);
    expect(result.chapters.map((c) => c.id).toSet(), hasLength(4));
    expect(result.volumes.map((v) => v.id).toSet(), hasLength(2));
    expect(result.chapters.last.volumeId, result.volumes.last.id);
    expect(result.outline, base.outline);
    expect(result.content, '$_text$_text');
    expect(result.deletedChapters, base.deletedChapters);
    expect(result.deletedVolumes, base.deletedVolumes);
  });

  testWidgets(
    'Illustrated import previews the cover and reports skipped images before changing the story',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final controller = AppController(storage: _Storage());
      addTearDown(controller.dispose);
      final before = controller.activeStory;
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => confirmBookImport(
                  context,
                  controller,
                  (title: '图书', book: _book()),
                  BookFileFormat.epub,
                  pictures: [
                    BookPicture(bytes: png, cover: true, coverOnly: true),
                    BookPicture(
                      bytes: png,
                      chapterId: _book().chapters.last.id,
                    ),
                  ],
                  skipped: 2,
                ),
                child: const Text('preview'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('preview'));
      await tester.pumpAndSettle();
      expect(find.textContaining('含封面 · 1 张正文插图'), findsOneWidget);
      expect(find.textContaining('2 处图片缺失'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(controller.activeStory, same(before));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'Conflicting edits refresh append target before changing the book and can be undone',
    (tester) async {
      final controller = AppController(storage: _Storage());
      addTearDown(controller.dispose);
      controller.importStoryBook('原书', StoryBook.fromText('原稿'));
      final id = controller.activeStory.id;
      final addition = (title: '文末', book: StoryBook.fromText('新段落'));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => confirmBookImport(
                  context,
                  controller,
                  addition,
                  BookFileFormat.txt,
                ),
                child: const Text('choose'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('choose'));
      await tester.pumpAndSettle();
      controller.updateActiveStory(
        controller.activeStory.copyWith(
          title: '更新书名',
          book: StoryBook.fromText('最新稿'),
        ),
        immediatePersist: true,
      );
      await tester.tap(find.text('追加到当前书'));
      await tester.pumpAndSettle();
      expect(find.textContaining('当前书已更新'), findsOneWidget);
      expect(find.textContaining('更新书名'), findsOneWidget);
      expect(controller.activeStory.content, '最新稿');
      await tester.tap(find.text('追加到当前书'));
      await tester.pumpAndSettle();
      expect(controller.activeStory.id, id);
      expect(controller.activeStory.content, '最新稿\n\n新段落');
      expect(controller.activeStory.book.chapters.last.title, '文末');
      expect(
        controller.activeChapterId,
        controller.activeStory.book.chapters.last.id,
      );
      controller.undoLastStoryContinuation();
      expect(controller.activeStory.content, '最新稿');
      expect(controller.activeStory.title, '更新书名');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Export dialog toggles full book and chapter on a narrow screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final controller = AppController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showBookExport(
                  context,
                  controller,
                  chapterId: controller.activeStory.book.chapters.first.id,
                ),
                child: const Text('files'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('files'));
      await tester.pumpAndSettle();
      expect(find.text('单章'), findsOneWidget);
      for (final format in BookFileFormat.values) {
        expect(find.text(format.label), findsOneWidget);
      }
      await tester.tap(find.textContaining('整本（'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EPUB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
