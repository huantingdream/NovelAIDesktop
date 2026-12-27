part of 'story_book_files.dart';

String _checkRaster(Uint8List bytes) {
  if (bytes.length < 14 || bytes.length > StoryBookFiles.maxPictureBytes) {
    throw const FormatException('Invalid image size');
  }
  final data = ByteData.sublistView(bytes);
  String accept(String ext, int width, int height) {
    if (width <= 0 ||
        height <= 0 ||
        width > 16384 ||
        height > 16384 ||
        width * height > StoryBookFiles.maxPicturePixels) {
      throw const FormatException('Invalid image dimensions');
    }
    return ext;
  }

  if (bytes.length >= 45 &&
      data.getUint32(0) == 0x89504e47 &&
      data.getUint32(4) == 0x0d0a1a0a &&
      data.getUint32(8) == 13 &&
      data.getUint32(12) == 0x49484452 &&
      _hasPngIend(bytes, data)) {
    return accept('png', data.getUint32(16), data.getUint32(20));
  }
  if (bytes.length >= 25 &&
      data.getUint32(0) == 0x47494638 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61 &&
      _hasGifTrailer(bytes)) {
    return accept(
      'gif',
      data.getUint16(6, Endian.little),
      data.getUint16(8, Endian.little),
    );
  }
  if (bytes.length >= 25 &&
      data.getUint32(0) == 0x52494646 &&
      data.getUint32(4, Endian.little) <= bytes.length - 8 &&
      data.getUint32(8) == 0x57454250 &&
      data.getUint32(16, Endian.little) <= bytes.length - 20) {
    final tag = data.getUint32(12);
    if (tag == 0x5650384c && bytes[20] == 0x2f) {
      // VP8L
      final size = data.getUint32(21, Endian.little);
      return accept('webp', (size & 0x3fff) + 1, ((size >> 14) & 0x3fff) + 1);
    }
    if (bytes.length >= 30 &&
        tag == 0x56503820 &&
        bytes[23] == 0x9d &&
        bytes[24] == 1 &&
        bytes[25] == 0x2a) {
      // VP8
      return accept(
        'webp',
        data.getUint16(26, Endian.little) & 0x3fff,
        data.getUint16(28, Endian.little) & 0x3fff,
      );
    }
    if (bytes.length >= 30 && tag == 0x56503858) {
      // VP8X
      int dimension(int at) =>
          1 + data.getUint16(at, Endian.little) + (bytes[at + 2] << 16);
      return accept('webp', dimension(24), dimension(27));
    }
  }
  if (data.getUint16(0) == 0xffd8) {
    var pos = 2;
    int? width;
    int? height;
    var hasSos = false;
    while (pos < bytes.length && bytes[pos] == 0xff) {
      while (pos < bytes.length && bytes[pos] == 0xff) {
        pos++;
      }
      if (pos >= bytes.length) break;
      final tag = bytes[pos++];
      if (tag == 0xd9) break;
      if (tag == 0x01 || (tag >= 0xd0 && tag <= 0xd7)) continue;
      if (pos + 2 > bytes.length) break;
      final size = data.getUint16(pos);
      if (size < 2 || pos + size > bytes.length) break;
      if (tag == 0xda) {
        hasSos = true;
        break;
      }
      if (size >= 8 &&
          tag >= 0xc0 &&
          tag <= 0xcf &&
          !const {0xc4, 0xc8, 0xcc}.contains(tag)) {
        height = data.getUint16(pos + 3);
        width = data.getUint16(pos + 5);
      }
      pos += size;
    }
    if (width != null &&
        height != null &&
        (hasSos || _hasJpegEoi(bytes, pos))) {
      return accept('jpg', width, height);
    }
  }
  throw const FormatException('Unsupported image format');
}

bool _hasPngIend(Uint8List bytes, ByteData data) {
  var pos = 8;
  while (pos + 12 <= bytes.length) {
    final len = data.getUint32(pos);
    final type = data.getUint32(pos + 4);
    if (type == 0x49454e44) {
      return len == 0 && pos + 12 <= bytes.length;
    }
    if (len > bytes.length - pos - 12) return false;
    pos += 12 + len;
  }
  return false;
}

bool _hasGifTrailer(Uint8List bytes) {
  if (bytes.last == 0x3b) return true;
  for (var i = bytes.length - 1; i >= 14; i--) {
    if (bytes[i] == 0x3b) return true;
  }
  return false;
}

bool _hasJpegEoi(Uint8List bytes, int from) {
  for (var i = bytes.length - 2; i >= from; i--) {
    if (bytes[i] == 0xff && bytes[i + 1] == 0xd9) return true;
  }
  return false;
}

class _Raster {
  _Raster(this.id, this.bytes, this.ext);
  final String id;
  final Uint8List bytes;
  final String ext;
  String get path => 'images/$id.$ext';
  String get mime => ext == 'jpg' ? 'image/jpeg' : 'image/$ext';
}

class _RasterPool {
  final files = <String, _Raster>{};
  final _known = Map<Uint8List, _Raster>.identity();
  int _size = 0;

  _Raster add(Uint8List data) {
    final existing = _known[data];
    if (existing != null) return existing;
    final ext = BookPicture.validate(data);
    final digest = sha256.convert(data).toString();
    final result = files.putIfAbsent(digest, () {
      if (_size + data.length > StoryBookFiles.maxEpubBytes) {
        throw const FormatException();
      }
      _size += data.length;
      return _Raster('img${files.length + 1}', data, ext);
    });
    _known[data] = result;
    return result;
  }
}

typedef _Placement = ({
  _Raster file,
  int offset,
  bool atEnd,
  BookPicture picture,
  int order,
});

class _EpubPictureWriter {
  _EpubPictureWriter(
    StoryBook book,
    List<BookPicture> pictures,
    String? selection,
  ) {
    final chapters = {for (final c in book.chapters) c.id: c};
    var order = 0;
    for (final pic in pictures) {
      // Unbound illustrations use whole-book coordinates, including -1 for
      // end of book. Rebase them onto the same chapter the reader displays.
      var id = pic.chapterId;
      var local = pic.offset;
      if (id.isEmpty) {
        final target = local < 0 ? book.chapters.last : book.atOffset(local);
        id = target.id;
        if (local >= 0) local -= book.startOf(id);
      }
      final isCover = pic.cover || pic.coverOnly;
      final inChapter =
          !pic.coverOnly && (selection == null || selection == id);
      if (!isCover && !inChapter) continue;
      if (++order > StoryBookFiles.maxPictures || pic.caption.length > 16384) {
        throw const FormatException();
      }
      final raster = pool.add(pic.bytes);
      if (isCover) {
        if (cover != null && cover != raster) {
          throw const FormatException('Multiple covers');
        }
        cover = raster;
        // Matching image bytes can occur again with independent formatting.
        // Suppress the cover page only for the actual in-chapter cover.
        if (!inChapter) separateCover = pic;
      }
      if (inChapter) {
        final chapter = chapters[id];
        if (chapter == null) throw const FormatException('Unbound image');
        final offset = local < 0
            ? chapter.text.length
            : local.clamp(0, chapter.text.length);
        (byChapter[id] ??= []).add((
          file: raster,
          offset: offset,
          atEnd: local < 0,
          picture: pic,
          order: order,
        ));
      }
    }
    for (final list in byChapter.values) {
      list.sort(
        (a, b) => a.offset != b.offset
            ? a.offset.compareTo(b.offset)
            : a.order.compareTo(b.order),
      );
    }
  }
  final pool = _RasterPool();
  final byChapter = <String, List<_Placement>>{};
  _Raster? cover;
  BookPicture? separateCover;

  static String figure(
    _Raster raster,
    BookPicture picture, {
    int? offset,
    bool insideLine = false,
  }) {
    final label = _Epub._escape(picture.caption);
    final anchor = offset == null ? '' : ' data-offset="$offset"';
    final attr = '$anchor style="text-align:${picture.alignment}"';
    final cover = offset != null && picture.cover ? ' data-cover="1"' : '';
    final image =
        '<img src="${raster.path}" alt="$label"$cover '
        'style="width:${picture.widthPercent}%"/>';
    // A figure is not legal phrasing content inside a paragraph or heading.
    if (insideLine) {
      final note = label.isEmpty ? '' : '<span class="caption">$label</span>';
      return '<span class="illustration"$attr>$image$note</span>';
    }
    final note = label.isEmpty ? '' : '<figcaption>$label</figcaption>';
    return '<figure$attr>$image$note</figure>';
  }
}

typedef _PictureLayout = ({int widthPercent, String alignment});

// Only recognise small literal layout values. Never copy styles, selectors,
// URLs or other CSS from imported documents to the resulting EPUB.
final _percent = RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)\s*%$');
final _important = RegExp(r'!\s*important$');

double? _percentValue(String? raw) {
  if (raw == null || raw.length > 24) return null;
  final value = raw.trim();
  if (!_percent.hasMatch(value)) return null;
  return double.tryParse(value.substring(0, value.length - 1));
}

String? _horizontal(String? value) {
  if (value == null || value.length > 24) return null;
  return switch (value.trim().toLowerCase()) {
    'left' || 'start' => 'left',
    'right' || 'end' => 'right',
    'center' || 'middle' => 'center',
    _ => null,
  };
}

String? _marginAlignment(Map<String, String> css) {
  final values = css['margin']?.split(RegExp(r'\s+'));
  String? left = css['margin-left'];
  String? right = css['margin-right'];
  if (values != null && values.length <= 4) {
    right ??= values.length == 1 ? values[0] : values[1];
    left ??= values.length == 4 ? values[3] : right;
  }
  if (left == 'auto') return right == 'auto' ? 'center' : 'right';
  return right == 'auto' ? 'left' : null;
}

_PictureLayout _pictureLayout(XmlElement image) {
  var width = 100.0;
  String? alignment;
  XmlElement? node = image;
  for (var depth = 0; node != null && depth < 8; depth++) {
    final tag = node.localName.toLowerCase();
    if (tag == 'html') break;
    final css = <String, String>{};
    final style = node.getAttribute('style');
    if (style != null && style.length <= 2048) {
      for (final declaration in style.toLowerCase().split(';')) {
        final colon = declaration.indexOf(':');
        if (colon < 1) continue;
        final key = declaration.substring(0, colon).trim();
        final value = declaration.substring(colon + 1).trim();
        if (value.length <= 80) {
          css[key] = value.replaceFirst(_important, '').trimRight();
        }
      }
    }
    if (tag == 'body') {
      alignment ??=
          _horizontal(css['text-align']) ??
          _horizontal(node.getAttribute('align'));
      break;
    }
    // A 100% image inside a 60% figure occupies 60% of the page.
    final size =
        _percentValue(css['width']) ??
        _percentValue(node.getAttribute('width')) ??
        100.0;
    final limit = _percentValue(css['max-width']) ?? 100.0;
    width *= size.clamp(0.0, limit) / 100;
    alignment ??=
        _horizontal(css['float']) ??
        _horizontal(css['text-align']) ??
        _marginAlignment(css) ??
        _horizontal(node.getAttribute('align')) ??
        (tag == 'center' ? 'center' : null);
    node = node.parentElement;
  }
  return (
    widthPercent: width.round().clamp(10, 100),
    alignment: alignment ?? 'center',
  );
}

class _PictureRef {
  _PictureRef(
    this.path,
    this.offset,
    this.caption,
    this.layout,
    this.markedCover,
  );
  final String path, caption;
  final int offset;
  final _PictureLayout layout;
  final bool markedCover;

  _PictureRef at(int value) =>
      _PictureRef(path, value, caption, layout, markedCover);
}

/// Only load image bytes after the text. A missing or oversized resource
/// must not prevent a recoverable book from opening.
class _EpubPictureReader {
  _EpubPictureReader(this.zip);
  final _EpubZip zip;
  final _pool = _RasterPool();
  final _cache = <String, _Raster?>{};
  final _placements = <({String chapter, _PictureRef ref})>[];
  final messages = <String>[];
  final coverPages = <String>{};
  final media = <String, String>{};
  String? coverPath;
  _PictureRef? _coverPage;
  _PictureRef? _markedCover;
  int _refs = 0;

  void warning(String code) {
    if (messages.length < StoryBookFiles.maxPictures) messages.add(code);
  }

  void readTag(
    String page,
    XmlElement element,
    int offset,
    List<_PictureRef> output, {
    String caption = '',
  }) {
    if (++_refs > StoryBookFiles.maxPictures) {
      if (_refs == StoryBookFiles.maxPictures + 1) warning('unsupported');
      return;
    }
    final source = element.localName == 'img'
        ? element.getAttribute('src')
        : element.getAttribute('href', namespaceUri: '*');
    if (source == null || source.trim().isEmpty) {
      warning('missing');
      return;
    }
    if (source.startsWith('//') || Uri.tryParse(source)?.hasScheme == true) {
      warning('unsupported');
      return;
    }
    final path = _Epub._resolve(page, source);
    final text = caption.isNotEmpty
        ? caption
        : (element.getAttribute('alt') ?? element.getAttribute('title') ?? '');
    if (text.length > 16384) warning('unsupported');
    output.add(
      _PictureRef(
        path,
        offset,
        text.length > 16384 ? '' : text,
        _pictureLayout(element),
        element.getAttribute('data-cover') == '1',
      ),
    );
  }

  void place(String id, _PictureRef ref) {
    _placements.add((chapter: id, ref: ref));
    if (ref.markedCover && ref.path == coverPath) _markedCover ??= ref;
  }

  void useCover(_PictureRef ref, {required bool separate}) {
    coverPath ??= ref.path;
    if (separate) _coverPage ??= ref;
  }

  _Raster? _load(String path, {bool nested = false}) {
    if (_cache.containsKey(path)) return _cache[path];
    _cache[path] = null;
    if (!zip.has(path)) {
      warning('missing');
      return null;
    }
    if (media[path] == 'image/svg+xml' ||
        p.posix.extension(path).toLowerCase() == '.svg') {
      if (nested) {
        warning('unsupported');
        return null;
      }
      XmlDocument svg;
      try {
        svg = zip.xml(path);
      } catch (_) {
        warning('unsupported');
        return null;
      }
      final images = <_PictureRef>[];
      for (final node in _Epub._tags(svg, 'image')) {
        readTag(path, node, 0, images);
      }
      if (images.length != 1 || images.first.path == path) {
        warning('unsupported');
        return null;
      }
      return _cache[path] = _load(images.first.path, nested: true);
    }
    try {
      return _cache[path] = _pool.add(
        zip.read(path, limit: StoryBookFiles.maxPictureBytes),
      );
    } catch (_) {
      warning('unsupported');
      return null;
    }
  }

  List<BookPicture> resolve() {
    final cover = coverPath == null ? null : _load(coverPath!);
    final result = <BookPicture>[];
    final page = _coverPage;
    final standalone =
        page != null && cover != null && _load(page.path) == cover;
    var used = false;
    for (final item in _placements) {
      final raster = _load(item.ref.path);
      if (raster == null) continue;
      final isCover =
          !standalone &&
          !used &&
          cover == raster &&
          (_markedCover == null || _markedCover == item.ref);
      if (isCover) used = true;
      result.add(
        BookPicture(
          bytes: raster.bytes,
          chapterId: item.chapter,
          offset: item.ref.offset,
          caption: item.ref.caption,
          widthPercent: item.ref.layout.widthPercent,
          alignment: item.ref.layout.alignment,
          cover: isCover,
        ),
      );
    }
    if (cover != null && !used) {
      result.insert(
        0,
        BookPicture(
          bytes: cover.bytes,
          cover: true,
          coverOnly: true,
          caption: standalone ? page.caption : '',
          widthPercent: standalone ? page.layout.widthPercent : 100,
          alignment: standalone ? page.layout.alignment : 'center',
        ),
      );
    }
    if (result.length > StoryBookFiles.maxPictures) {
      result.removeLast();
      warning('unsupported');
    }
    return result;
  }
}
