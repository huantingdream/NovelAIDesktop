import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../models/story_models.dart';

part 'story_epub.dart';
part 'story_epub_pictures.dart';

enum BookFileFormat {
  txt('txt', 'TXT', 'text/plain', 'public.plain-text'),
  markdown('md', 'Markdown', 'text/markdown', 'net.daringfireball.markdown'),
  epub('epub', 'EPUB', 'application/epub+zip', 'org.idpf.epub-container');

  const BookFileFormat(this.extension, this.label, this.mimeType, this.uti);
  final String extension;
  final String label;
  final String mimeType;
  final String uti;

  static BookFileFormat? forName(String name) =>
      switch (p.extension(name).toLowerCase()) {
        '.txt' => txt,
        '.md' || '.markdown' => markdown,
        '.epub' => epub,
        _ => null,
      };
}

typedef ImportedBook = ({String title, StoryBook book});

/// [offset] is measured in UTF-16 code units of the chapter's original text.
/// A negative offset follows the end of the chapter as it grows.
/// Multiple placements of the same raster share their [bytes] on import.
/// Each placement has its own [widthPercent] and horizontal [alignment].
class BookPicture {
  const BookPicture({
    required this.bytes,
    this.chapterId = '',
    this.offset = 0,
    this.caption = '',
    this.cover = false,
    this.coverOnly = false,
    int widthPercent = 100,
    String alignment = 'center',
  }) : widthPercent = widthPercent < 10
           ? 10
           : widthPercent > 100
           ? 100
           : widthPercent,
       alignment = alignment == 'left' || alignment == 'right'
           ? alignment
           : 'center';
  final Uint8List bytes;
  final String chapterId;
  final int offset;
  final String caption;
  final bool cover;
  final bool coverOnly;
  final int widthPercent;
  final String alignment;
  String get extension => validate(bytes);

  /// Inspect the encoded raster without allocating a decoded pixel buffer.
  static String validate(Uint8List bytes) => _checkRaster(bytes);
}

/// Converts user-selected book files only. The output never includes memory,
/// summaries, lore, credentials, image links from the gallery or drafts.
abstract final class StoryBookFiles {
  static const maxBytes = 32 * 1024 * 1024;
  static const maxEpubBytes = 96 * 1024 * 1024;
  static const maxUnpackedBytes = 128 * 1024 * 1024;
  static int limitFor(BookFileFormat? format) =>
      format == BookFileFormat.epub ? maxEpubBytes : maxBytes;
  static const maxChapters = 8000;
  static const maxPictures = 2048;
  static const maxPictureBytes = 32 * 1024 * 1024;
  static const maxPicturePixels = 32000000;

  /// Text imports use stable IDs such as "chapter-1". Generate new IDs on
  /// append so neither existing chapters nor Drive tombstones can collide.
  static StoryBook append(StoryBook base, ImportedBook incoming) {
    const uuid = Uuid();
    final book = incoming.book;
    if (book.chapters.isEmpty ||
        base.chapters.length + book.chapters.length > maxChapters) {
      throw const FormatException();
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final stamp = now > base.orderUpdatedAtMs ? now : base.orderUpdatedAtMs + 1;
    final volumes = {
      for (final volume in book.volumes)
        volume.id: volume.copyWith(id: uuid.v4(), updatedAtMs: stamp),
    };
    final end =
        base.chapters.where((c) => c.text.isNotEmpty).lastOrNull?.text ?? '';
    final separator =
        end.isEmpty ||
            end.endsWith('\n') ||
            book.chapters.first.text.startsWith('\n')
        ? ''
        : '\n\n';
    return base.copyWith(
      volumes: [...base.volumes, ...volumes.values],
      chapters: [
        ...base.chapters,
        for (final (i, chapter) in book.chapters.indexed)
          chapter.copyWith(
            id: uuid.v4(),
            volumeId: volumes[chapter.volumeId]?.id ?? '',
            title: chapter.title.isEmpty && book.chapters.length == 1
                ? incoming.title
                : chapter.title,
            text: i == 0 ? '$separator${chapter.text}' : chapter.text,
            updatedAtMs: stamp,
          ),
      ],
      orderUpdatedAtMs: stamp,
    );
  }

  static ImportedBook decode(
    Uint8List bytes,
    String name, {
    List<BookPicture>? pictures,
    List<String>? warnings,
  }) {
    try {
      final format = BookFileFormat.forName(name);
      if (bytes.isEmpty || bytes.length > limitFor(format)) {
        throw const FormatException();
      }
      final fallback = p.basenameWithoutExtension(name).trim();
      if (format == null || fallback.isEmpty) throw const FormatException();
      if (format == BookFileFormat.epub) {
        return _Epub.decode(bytes, fallback, pictures, warnings);
      }
      var text = _readText(bytes);
      var title = fallback;
      if (format == BookFileFormat.markdown) {
        // A single leading H1 is a book title. Multiple H1s are chapters.
        final heading = RegExp(r'^# [ \t]*(\S[^\n]*)\n').firstMatch(text);
        if (heading != null &&
            StoryBook.fromText(heading[0]!).volumes.isEmpty &&
            (heading[1]!.trim() == fallback ||
                !RegExp(
                  r'^#\s',
                  multiLine: true,
                ).hasMatch(text.substring(heading.end)))) {
          title = heading[1]!.trim();
          text = text.substring(heading.end);
          if (text.startsWith('\n')) text = text.substring(1);
        }
      }
      if (text.trim().isEmpty) throw const FormatException();
      final book = StoryBook.fromText(
        text,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (book.chapters.length > maxChapters) throw const FormatException();
      return (title: title, book: book);
    } catch (_) {
      // Picker paths, malformed source data and XML fragments are private.
      throw const FormatException('Unreadable book');
    }
  }

  static Uint8List encode(
    String title,
    StoryBook book,
    BookFileFormat format, {
    String? chapterId,
    bool zh = true,
    List<BookPicture> pictures = const [],
  }) {
    final chapter = chapterId == null
        ? null
        : book.chapters.where((c) => c.id == chapterId).firstOrNull;
    if (chapterId != null && chapter == null) {
      throw const FormatException('Chapter not found');
    }
    final chapters = chapter == null ? book.chapters : [chapter];
    if (chapters.isEmpty || chapters.length > maxChapters) {
      throw const FormatException();
    }
    final number = chapter == null ? 0 : book.chapters.indexOf(chapter) + 1;
    final rawTitle = chapter == null
        ? title
        : chapter.title.trim().isNotEmpty
        ? chapter.title
        : zh
        ? '第 $number 章'
        : 'Chapter $number';
    final safeTitle = rawTitle.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    final name = safeTitle.isNotEmpty ? safeTitle : (zh ? '未命名' : 'Untitled');
    final Uint8List bytes;
    if (format == BookFileFormat.epub) {
      bytes = _Epub.encode(
        name,
        chapters,
        chapter == null ? book.volumes : const [],
        zh,
        _EpubPictureWriter(book, pictures, chapterId),
      );
    } else if (format == BookFileFormat.txt) {
      bytes = utf8.encode(chapter?.text ?? book.content);
    } else {
      final markdown = StringBuffer('# $name\n\n');
      for (final item in chapters) {
        var text = item.text;
        final heading = RegExp(r'^(#{1,6})[ \t]+([^\n]+)').firstMatch(text);
        final firstLine = text.indexOf('\n');
        final plainTitle = text
            .substring(0, firstLine < 0 ? text.length : firstLine)
            .trim();
        if (chapter != null &&
            (heading?[2]?.trim() == name || plainTitle == name)) {
          text = text
              .substring(firstLine < 0 ? text.length : firstLine)
              .replaceFirst(RegExp(r'^\n\n?'), '');
        } else if (chapter == null && heading?[1] == '#') {
          text = '#$text';
        }
        markdown.write(text);
      }
      bytes = utf8.encode(markdown.toString());
    }
    if (bytes.length > limitFor(format)) throw const FormatException();
    return bytes;
  }

  static String _readText(Uint8List bytes) {
    String value;
    if (bytes.length >= 2 &&
        ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
            (bytes[0] == 0xfe && bytes[1] == 0xff))) {
      if (bytes.length.isOdd) throw const FormatException();
      final data = ByteData.sublistView(bytes);
      final endian = bytes.first == 0xff ? Endian.little : Endian.big;
      final units = Uint16List((bytes.length - 2) ~/ 2);
      for (var i = 0; i < units.length; i++) {
        units[i] = data.getUint16(2 + 2 * i, endian);
      }
      value = String.fromCharCodes(units);
    } else {
      value = utf8.decode(bytes);
    }
    if (value.contains('\u0000')) throw const FormatException();
    return value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }
}
