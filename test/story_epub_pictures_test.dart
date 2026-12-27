import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/story_book_files.dart';
import 'package:xml/xml.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);
final _gif = base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
final _webp = base64Decode(
  'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA',
);
final _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDA'
  'sKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQU'
  'FBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAABAA'
  'EDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIE'
  'AwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJi'
  'coKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWW'
  'l5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09f'
  'b3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQA'
  'AQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKj'
  'U2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJma'
  'oqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9'
  'oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
);

Uint8List _book({
  String meta = '',
  String items = '',
  String? coverPage,
  String body = '',
  String? second,
  String guide = '',
  String? svg,
  Uint8List? broken,
}) {
  final data = Archive();
  void add(String name, String raw) =>
      data.addFile(ArchiveFile.bytes(name, utf8.encode(raw)));
  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfile full-path="OEBPS/package.opf"/></container>',
  );
  add(
    'OEBPS/package.opf',
    '''<package xmlns:dc="urn:test"><metadata><dc:title>风铃</dc:title>$meta</metadata>
    <manifest>
    <item id="front" href="images/front.png" media-type="image/png" $items/>
    <item id="art" href="images/page%201.gif" media-type="image/gif"/>
    ${coverPage == null ? '' : '<item id="cover" href="text/titlepage.xhtml" media-type="application/xhtml+xml"/>'}
    <item id="one" href="text/1.xhtml" media-type="application/xhtml+xml"/>
    ${second == null ? '' : '<item id="two" href="text/2.xhtml" media-type="application/xhtml+xml"/>'}
    </manifest><spine>${coverPage == null ? '' : '<itemref idref="cover"/>'}<itemref idref="one"/>
    ${second == null ? '' : '<itemref idref="two"/>'}</spine>$guide</package>''',
  );
  if (coverPage != null) {
    add('OEBPS/text/titlepage.xhtml', '<html><body>$coverPage</body></html>');
  }
  add('OEBPS/text/1.xhtml', '<html><body>$body</body></html>');
  if (second != null) {
    add('OEBPS/text/2.xhtml', '<html><body>$second</body></html>');
  }
  if (svg != null) add('OEBPS/images/card.svg', svg);
  data.addFile(ArchiveFile.bytes('OEBPS/images/front.png', _png));
  data.addFile(ArchiveFile.bytes('OEBPS/images/page 1.gif', _gif));
  data.addFile(
    ArchiveFile.bytes(
      'OEBPS/images/broken.png',
      broken ?? utf8.encode('<svg><script>ignored</script></svg>'),
    ),
  );
  return ZipEncoder().encodeBytes(data);
}

void main() {
  test('Only complete image streams accept trailing bytes', () {
    for (final (ext, bytes) in [
      ('jpg', _jpeg),
      ('gif', _gif),
      ('png', _png),
      ('webp', _webp),
    ]) {
      final padded = Uint8List.fromList([42, ...bytes, ...'XMP'.codeUnits]);
      expect(BookPicture.validate(Uint8List.sublistView(padded, 1)), ext);
      for (var end = 0; end < bytes.length; end++) {
        expect(
          () => BookPicture.validate(Uint8List.sublistView(bytes, 0, end)),
          throwsFormatException,
          reason: '$ext truncated to $end bytes',
        );
      }
    }
  });

  test(
    'JPEG requires frame, nonempty scan and an EOI outside segment data',
    () {
      final scan = _jpeg.lastIndexOf(0xda) - 1;
      final scanData =
          scan + 2 + ByteData.sublistView(_jpeg).getUint16(scan + 2);
      final prefix = _jpeg.sublist(0, scanData);
      const eoi = [0xff, 0xd9];
      // Marker stuffing, restart markers and additional scans remain legal.
      final scans = Uint8List.fromList([
        ...prefix,
        42,
        0xff,
        0x00,
        0xd9,
        0xff,
        0xd0,
        42,
        ..._jpeg.sublist(scan, scanData),
        42,
        ...eoi,
      ]);
      expect(BookPicture.validate(scans), 'jpg');
      for (final invalid in [
        [..._jpeg.sublist(0, scan), ...eoi],
        [...prefix, ...eoi],
        [...prefix, 42, 0xff, 0x00, 0xd9],
        [...prefix, 42, 0xff, 0xfe, 0, 4, ...eoi],
        [...prefix, 42, 0xff, 0xe1, 255, 255, ...eoi],
      ]) {
        expect(
          () => BookPicture.validate(Uint8List.fromList(invalid)),
          throwsFormatException,
        );
      }
    },
  );

  test('GIF skips palettes, comment and frame sub-blocks before a trailer', () {
    final header = _gif.sublist(0, 19);
    final frame = _gif.sublist(19, _gif.length - 1);
    const comment = [0x21, 0xfe, 1, 0x3b, 0];
    final animation = Uint8List.fromList([
      ...header,
      ...frame,
      ...comment,
      ...frame,
      0x3b,
      0,
    ]);
    expect(BookPicture.validate(animation), 'gif');
    for (final invalid in [
      [...header, ...comment, 0x3b], // no frame
      [...header, ...frame, ...comment], // no trailer
      [...header, ...frame.sublist(0, frame.length - 2), 0x3b, 0], // LZW data
      [...header, ...frame, 0x21, 0xfe, 8, 0x3b], // cut extension
      [...header, ...frame, 0x2c, 0x3b], // cut descriptor
    ]) {
      expect(
        () => BookPicture.validate(Uint8List.fromList(invalid)),
        throwsFormatException,
      );
    }
  });

  test(
    'PNG requires actual image data, critical checksums and complete chunks',
    () {
      final noPixels = Uint8List.fromList([
        ..._png.sublist(0, 33),
        ..._png.sublist(_png.length - 12),
      ]);
      final badCrc = Uint8List.fromList(_png)..[43] ^= 1;
      final oversized = Uint8List.fromList(_png)..[33] = 255;
      for (final invalid in [noPixels, badCrc, oversized]) {
        expect(() => BookPicture.validate(invalid), throwsFormatException);
      }
    },
  );

  test('WebP confines image and animation payloads to their RIFF chunks', () {
    List<int> chunk(String tag, List<int> data) => [
      ...tag.codeUnits,
      data.length,
      0,
      0,
      0,
      ...data,
      if (data.length.isOdd) 0,
    ];
    Uint8List riff(List<int> chunks) => Uint8List.fromList([
      ...'RIFF'.codeUnits,
      chunks.length + 4,
      0,
      0,
      0,
      ...'WEBP'.codeUnits,
      ...chunks,
    ]);
    final pixels = _webp.sublist(12);
    final canvas = chunk('VP8X', List.filled(10, 0));
    final animation = [
      ...chunk('VP8X', [2, ...List.filled(9, 0)]),
      ...chunk('ANIM', List.filled(6, 0)),
    ];
    final frame = chunk('ANMF', [...List.filled(16, 0), ...pixels]);
    expect(BookPicture.validate(riff([...canvas, ...pixels])), 'webp');
    expect(
      BookPicture.validate(riff([...animation, ...frame, ...frame])),
      'webp',
    );
    for (final invalid in [
      Uint8List.fromList(_webp)..[4] = 4,
      Uint8List.fromList(_webp)..[16] = 0,
      riff(canvas),
      riff([...canvas, ...pixels, ...'EXIF'.codeUnits, 20, 0, 0, 0]),
      riff(chunk('VP8L', [0x2f, 0, 0, 0, 0])),
      riff(chunk('VP8 ', _webp.sublist(20, 30))),
      riff([...animation, ...chunk('ANMF', List.filled(16, 0))]),
      riff([...animation, ...frame.sublist(0, frame.length - 1)]),
    ]) {
      expect(() => BookPicture.validate(invalid), throwsFormatException);
    }
  });

  test(
    'EPUB skips broken images with a warning while preserving readable text',
    () {
      for (final image in [_jpeg, _gif, _png, _webp]) {
        final bytes = _book(
          body: '<p>正文<img src="../images/broken.png"/></p>',
          broken: image.sublist(0, image.length - 1),
        );
        final pictures = <BookPicture>[];
        final warnings = <String>[];
        final result = StoryBookFiles.decode(
          bytes,
          'book.epub',
          pictures: pictures,
          warnings: warnings,
        );
        expect(result.book.content.trim(), '正文');
        expect(warnings, ['unsupported']);
        expect(pictures, isEmpty);
      }
    },
  );

  test('Each placement keeps its own layout in XHTML and on reimport', () {
    final book = StoryBook.fromText('雪落在檐上');
    final source = [
      BookPicture(
        bytes: _png,
        cover: true,
        coverOnly: true,
        widthPercent: 75,
        alignment: 'right',
        caption: '封面',
      ),
      BookPicture(bytes: _png, widthPercent: 10, alignment: 'left'),
      BookPicture(bytes: _png, offset: 2, widthPercent: 33),
      BookPicture(bytes: _png, offset: 2, widthPercent: 54, alignment: 'right'),
      BookPicture(bytes: _png, offset: -1),
    ];
    final bytes = StoryBookFiles.encode(
      '雪',
      book,
      BookFileFormat.epub,
      pictures: source,
    );
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    expect(
      archive.files.where((f) => f.name.startsWith('EPUB/images/')),
      hasLength(1),
    );
    final images = [
      for (final name in ['cover', 'chapter1'])
        ...XmlDocument.parse(
          utf8.decode(archive.findFile('EPUB/$name.xhtml')!.content),
        ).findAllElements('img'),
    ];
    expect(images.map((e) => e.parentElement!.localName), [
      'figure',
      'figure',
      'span',
      'span',
      'figure',
    ]);
    final out = <BookPicture>[];
    final read = StoryBookFiles.decode(bytes, 'test.epub', pictures: out);
    expect(read.book.content, book.content);
    expect(out, hasLength(source.length));
    for (final (i, pic) in source.indexed) {
      final wrapper = images[i].parentElement!;
      expect(wrapper.getAttribute('style'), 'text-align:${pic.alignment}');
      expect(images[i].getAttribute('style'), 'width:${pic.widthPercent}%');
      expect(out[i].widthPercent, pic.widthPercent);
      expect(out[i].alignment, pic.alignment);
      expect(out[i].offset, pic.offset);
      expect(out[i].coverOnly, pic.coverOnly);
      expect(out[i].cover, pic.cover);
      expect(out[i].caption, pic.caption);
      expect(out[i].bytes, same(out.first.bytes));
    }
  });

  test(
    'A repeated chapter image retains the exact cover placement and style',
    () {
      final book = StoryBook.fromText('## 夏\n海边\n## 秋\n山上');
      final source = [
        BookPicture(
          bytes: _png,
          chapterId: book.chapters.first.id,
          widthPercent: 30,
        ),
        BookPicture(
          bytes: _png,
          chapterId: book.chapters.last.id,
          widthPercent: 61,
          alignment: 'left',
          cover: true,
        ),
      ];
      for (final selection in [null, book.chapters.first.id]) {
        final bytes = StoryBookFiles.encode(
          '四季',
          book,
          BookFileFormat.epub,
          chapterId: selection,
          pictures: source,
        );
        final out = <BookPicture>[];
        StoryBookFiles.decode(bytes, 'test.epub', pictures: out);
        expect(out, hasLength(2));
        final cover = out.singleWhere((p) => p.cover);
        expect(cover.coverOnly, selection != null);
        expect(cover.widthPercent, 61);
        expect(cover.alignment, 'left');
        expect(out.singleWhere((p) => !p.cover).widthPercent, 30);
      }
    },
  );

  test('Third-party inline percentages and alignment survive chapter splitting', () {
    const path = '../images/page%201.gif';
    final source = _book(
      items: 'properties="cover-image"',
      coverPage: '''<div align="right"><svg width="70%">
          <image href="../images/front.png" width="100%"/>
        </svg></div>''',
      body:
          '''<h1>One</h1><p style="text-align: left">X<img src="$path" width="33%"/>Y</p>
        <figure style="width:80%;text-align:right">
          <img src="$path" style="WIDTH: 50% !important" width="20%"/>
        </figure>
        <h1>Two</h1><p align="left">A<img src="$path" align="RIGHT" style="width: 43.5%;"/>B</p>
        <img src="$path" style="max-width:55%;display:block;margin-left:auto"/>
        <img src="$path" style="float:left;width:25%"/>
        <img src="$path" style="margin:0 auto;width:150%"/>''',
    );
    final out = <BookPicture>[];
    final read = StoryBookFiles.decode(source, 'test.epub', pictures: out);
    expect(read.book.chapters, hasLength(2));
    expect(out.first.coverOnly, isTrue);
    expect(out[1].chapterId, read.book.chapters.first.id);
    expect(out[3].chapterId, read.book.chapters.last.id);
    expect(out.map((p) => (p.widthPercent, p.alignment)), [
      (70, 'right'),
      (33, 'left'),
      (40, 'right'),
      (44, 'right'),
      (55, 'right'),
      (25, 'left'),
      (100, 'center'),
    ]);
  });

  test('CSS values are bounded and untrusted styles are never re-emitted', () {
    final source = _book(
      body: '''<p>文字</p>
        <img src="../images/page%201.gif" style="width: 5%;text-align:justify;background:url(unsafe)"/>
        <img src="../images/page%201.gif" align="unsafe" style="width:calc(unsafe);float:unsafe"/>
        <img src="../images/page%201.gif" width="300" style="width: 200px"/>''',
    );
    final out = <BookPicture>[];
    final read = StoryBookFiles.decode(source, 'test.epub', pictures: out);
    out.add(
      BookPicture(bytes: _png, widthPercent: 999, alignment: 'left;unsafe'),
    );
    out.add(BookPicture(bytes: _png, widthPercent: -1, alignment: '">unsafe'));
    expect(out.map((p) => p.widthPercent), [10, 100, 100, 100, 10]);
    expect(out.map((p) => p.alignment), everyElement('center'));
    final bytes = StoryBookFiles.encode(
      read.title,
      read.book,
      BookFileFormat.epub,
      pictures: out,
    );
    final exported = utf8.decode(
      ZipDecoder().decodeBytes(bytes).findFile('EPUB/chapter1.xhtml')!.content,
    );
    expect(exported, isNot(contains('unsafe')));
  });

  test('XHTML contains paragraph and heading images between their actual text fragments', () {
    const source = '## 标题\r\n甲😀乙&<尾>';
    final book = StoryBook.fromText(source);
    final middle = source.indexOf('😀') + 1;
    final after = source.indexOf('乙');
    final bytes = StoryBookFiles.encode(
      '书',
      book,
      BookFileFormat.epub,
      pictures: [
        BookPicture(bytes: _gif, offset: 4, caption: '题图'),
        BookPicture(bytes: _png, offset: middle, caption: '分界'),
        BookPicture(bytes: _gif, offset: after, caption: '第二张'),
        BookPicture(bytes: _png, offset: after, caption: '第三张'),
        BookPicture(
          bytes: _webp,
          offset: source.indexOf('尾'),
          caption: '<图注> & 注解',
        ),
      ],
    );
    final xhtml = utf8.decode(
      ZipDecoder()
          .decodeBytes(bytes, verify: true)
          .findFile('EPUB/chapter1.xhtml')!
          .content,
    );
    final article = XmlDocument.parse(xhtml).findAllElements('article').single;
    List<String> sequence(XmlElement line) => [
      for (final child in line.children)
        if (child is XmlElement)
          child.findElements('img').single.getAttribute('alt')!
        else
          child.value!,
    ];
    expect(sequence(article.findElements('h1').single), ['标', '题图', '题']);
    expect(sequence(article.findElements('p').single), [
      '甲😀',
      '分界',
      '第二张',
      '第三张',
      '乙&<',
      '<图注> & 注解',
      '尾>',
    ]);
    expect(xhtml, isNot(contains('\ufffd')));
    final pictures = <BookPicture>[];
    final restored = StoryBookFiles.decode(
      bytes,
      'book.epub',
      pictures: pictures,
    );
    expect(restored.book.content, source);
    expect(pictures.map((p) => p.offset), [
      4,
      middle,
      after,
      after,
      source.indexOf('尾'),
    ]);
    expect(pictures.last.caption, '<图注> & 注解');
  });

  test('Tail anchors are last, ties are stable, and mixed line endings keep original UTF-16 offsets', () {
    final book = StoryBook.fromText(
      '## First\r\n🌙 Text\n\n## Last\r\nHello\r\n',
    );
    final last = book.chapters.last;
    final mid = '## Last\r\nHe'.length;
    final bytes = StoryBookFiles.encode(
      'Mixed',
      book,
      BookFileFormat.epub,
      pictures: [
        BookPicture(
          bytes: _gif,
          chapterId: last.id,
          offset: -1,
          caption: 'tail-1',
        ),
        BookPicture(
          bytes: _png,
          chapterId: last.id,
          offset: 0,
          caption: 'start',
        ),
        BookPicture(
          bytes: _png,
          chapterId: last.id,
          offset: mid,
          caption: 'middle-a',
        ),
        BookPicture(
          bytes: _png,
          chapterId: last.id,
          offset: mid,
          caption: 'middle-b',
        ),
        BookPicture(bytes: _gif, offset: -1, caption: 'tail-2'),
      ],
    );
    final xhtml = utf8.decode(
      ZipDecoder().decodeBytes(bytes).findFile('EPUB/chapter2.xhtml')!.content,
    );
    expect(xhtml.indexOf('start'), lessThan(xhtml.indexOf('<h1')));
    expect(xhtml.indexOf('tail-1'), greaterThan(xhtml.lastIndexOf('</p>')));
    final out = <BookPicture>[];
    final read = StoryBookFiles.decode(bytes, 'mixed.epub', pictures: out);
    expect(read.book.content, book.content);
    expect(out.map((p) => p.offset), [0, mid, mid, -1, -1]);
    expect(out.map((p) => p.caption), [
      'start',
      'middle-a',
      'middle-b',
      'tail-1',
      'tail-2',
    ]);
    expect(out.map((p) => p.chapterId).toSet(), {read.book.chapters.last.id});
  });

  test(
    'Consecutive image-only pages survive an import and a second EPUB export',
    () {
      const image = '<img src="../images/page%201.gif"/>';
      final external = _book(
        body: '$image$image',
        second: '<svg><image href="../images/front.png"/></svg>',
      );
      final pictures = <BookPicture>[];
      final imported = StoryBookFiles.decode(
        external,
        'art.epub',
        pictures: pictures,
      );
      expect(imported.book.chapters, hasLength(2));
      expect(imported.book.content, isEmpty);
      expect(pictures, hasLength(3));
      final saved = StoryBookFiles.encode(
        imported.title,
        imported.book,
        BookFileFormat.epub,
        pictures: pictures,
      );
      final restored = <BookPicture>[];
      final second = StoryBookFiles.decode(
        saved,
        'art.epub',
        pictures: restored,
      );
      expect(second.book.chapters, hasLength(2));
      expect(restored.map((p) => p.chapterId), [
        second.book.chapters.first.id,
        second.book.chapters.first.id,
        second.book.chapters.last.id,
      ]);
      expect(restored[0].bytes, same(restored[1].bytes));
    },
  );
  test('Raster identification checks dimensions and rejects XML, corrupt headers and oversized inputs', () {
    expect(BookPicture.validate(_png), 'png');
    expect(BookPicture.validate(_gif), 'gif');
    expect(BookPicture.validate(_webp), 'webp');
    final big = Uint8List.fromList(_png);
    ByteData.sublistView(big)
      ..setUint32(16, 8000)
      ..setUint32(20, 5000);
    for (final invalid in [
      big,
      utf8.encode('<svg><script>hidden</script></svg>'),
      Uint8List(20),
      _png.sublist(0, 30),
    ]) {
      expect(() => BookPicture.validate(invalid), throwsFormatException);
    }
  });

  test('Cover and image positions round trip and repeated byte streams share a member', () {
    final book = StoryBook.fromText('## 风🌙\n夜色\n\n## 雨\n细雨来\n');
    final first = book.chapters.first;
    final last = book.chapters.last;
    final pictures = [
      BookPicture(
        bytes: _gif,
        cover: true,
        coverOnly: true,
        caption: '封面 & 书名',
      ),
      BookPicture(
        bytes: _png,
        chapterId: first.id,
        offset: '## 风🌙\n'.length,
        caption: '<图> & "夜"',
      ),
      BookPicture(
        bytes: Uint8List.fromList(_png),
        chapterId: first.id,
        offset: first.text.length,
        caption: '尾图',
      ),
      BookPicture(bytes: _webp, chapterId: last.id, offset: 3, caption: '次图'),
    ];
    final bytes = StoryBookFiles.encode(
      '风铃',
      book,
      BookFileFormat.epub,
      pictures: pictures,
    );
    final zip = ZipDecoder().decodeBytes(bytes, verify: true);
    expect(
      zip.files.where((f) => f.name.startsWith('EPUB/images/')),
      hasLength(3),
    );
    final opf = utf8.decode(zip.findFile('EPUB/package.opf')!.content);
    expect(opf, contains('properties="cover-image"'));
    expect(opf, contains('<meta name="cover"'));
    final out = <BookPicture>[];
    final diagnostics = <String>[];
    final read = StoryBookFiles.decode(
      bytes,
      'file.epub',
      pictures: out,
      warnings: diagnostics,
    );
    expect(diagnostics, isEmpty);
    expect(read.book.content, book.content);
    expect(read.book.chapters, hasLength(2));
    expect(out, hasLength(4));
    expect(out.first.coverOnly, isTrue);
    expect(out.first.cover, isTrue);
    expect(out.first.caption, '封面 & 书名');
    expect(out[1].chapterId, read.book.chapters.first.id);
    expect(out.last.chapterId, read.book.chapters.last.id);
    expect(out[1].bytes, same(out[2].bytes));
    for (final (i, entry) in out.indexed) {
      expect(entry.offset, pictures[i].offset);
      expect(entry.caption, pictures[i].caption);
      expect(entry.bytes, pictures[i].bytes);
    }
    final subset = StoryBookFiles.encode(
      '风铃',
      book,
      BookFileFormat.epub,
      pictures: pictures,
      chapterId: last.id,
    );
    final subsetOut = <BookPicture>[];
    final selected = StoryBookFiles.decode(
      subset,
      'file.epub',
      pictures: subsetOut,
    );
    expect(selected.book.content, last.text);
    expect(subsetOut.map((entry) => entry.extension), ['gif', 'webp']);
  });

  test('Chapter image used as cover stays in the chapter and has no duplicate cover page', () {
    final book = StoryBook.fromText('正文');
    final raw = StoryBookFiles.encode(
      '图书',
      book,
      BookFileFormat.epub,
      pictures: [BookPicture(bytes: _png, cover: true, offset: 1)],
    );
    expect(ZipDecoder().decodeBytes(raw).findFile('EPUB/cover.xhtml'), isNull);
    final pictures = <BookPicture>[];
    final read = StoryBookFiles.decode(raw, 'cover.epub', pictures: pictures);
    expect(pictures.single.cover, isTrue);
    expect(pictures.single.coverOnly, isFalse);
    expect(pictures.single.chapterId, read.book.chapters.single.id);
    expect(pictures.single.offset, 1);
  });

  test('EPUB 2 cover metadata and SVG title page deduplicate, preserving image-only chapter', () {
    final bytes = _book(
      meta: '<meta name="cover" content="front"/>',
      coverPage: '<svg xmlns:xlink="http://www.w3.org/1999/xlink"><image xlink:href="../images/front.png"/></svg>',
      body: '<h1>Intro</h1><p>Hi 🌙<img src="../images/page%201.gif" alt="star"/>!</p>',
      second: '<figure><img src="../images/page%201.gif"/><figcaption>尾图</figcaption></figure>',
    );
    final pictures = <BookPicture>[];
    final warnings = <String>[];
    final read = StoryBookFiles.decode(
      bytes,
      'fixture.epub',
      pictures: pictures,
      warnings: warnings,
    );
    expect(warnings, isEmpty);
    expect(read.book.chapters, hasLength(2));
    expect(read.book.chapters.last.text, isEmpty);
    expect(read.book.content, isNot(contains('尾图')));
    expect(pictures, hasLength(3));
    expect(pictures.first.coverOnly, isTrue);
    expect(pictures.first.bytes, _png);
    expect(pictures[1].offset, '## Intro\nHi 🌙'.length);
    expect(pictures[1].caption, 'star');
    expect(pictures[2].caption, '尾图');
    expect(pictures[2].chapterId, read.book.chapters.last.id);
  });

  test('EPUB 3 manifest cover, nested SVG bitmap and offsets follow split chapter headings', () {
    final bytes = _book(
      items: 'properties="cover-image"',
      body: '<h1>One</h1><p>A.</p><h1>Two</h1><p>B<img src="../images/card.svg"/>.</p>',
      svg: '<svg><image href="page%201.gif"/></svg>',
    );
    final pictures = <BookPicture>[];
    final read = StoryBookFiles.decode(
      bytes,
      'fixture.epub',
      pictures: pictures,
    );
    expect(read.book.chapters, hasLength(2));
    expect(pictures.first.cover, isTrue);
    expect(pictures.last.bytes, _gif);
    expect(pictures.last.chapterId, read.book.chapters.last.id);
    expect(pictures.last.offset, '## Two\nB'.length);
  });

  test('Broken and remote images warn without exposing paths and keep readable prose', () {
    final bytes = _book(
      body: '<p>保留正文</p><img src="https://example.invalid/private"/><img src="../images/broken.png"/><img src="private.png"/>',
    );
    final warnings = <String>[];
    final pics = <BookPicture>[];
    final read = StoryBookFiles.decode(
      bytes,
      'book.epub',
      pictures: pics,
      warnings: warnings,
    );
    expect(read.book.content, contains('保留正文'));
    expect(
      warnings,
      unorderedEquals(['unsupported', 'unsupported', 'missing']),
    );
    expect(pics, isEmpty);
    expect(
      () => StoryBookFiles.decode(
        _book(body: '<p>unsafe</p><img src="../../../outside.png"/>'),
        'book.epub',
        pictures: pics,
      ),
      throwsFormatException,
    );
    expect(pics, isEmpty);
  });
}
