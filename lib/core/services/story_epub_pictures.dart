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
      _completePng(bytes, data)) {
    return accept('png', data.getUint32(16), data.getUint32(20));
  }
  if (bytes.length >= 25 &&
      data.getUint32(0) == 0x47494638 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61 &&
      _completeGif(bytes, data)) {
    return accept(
      'gif',
      data.getUint16(6, Endian.little),
      data.getUint16(8, Endian.little),
    );
  }
  if (bytes.length >= 25 &&
      data.getUint32(0) == 0x52494646 &&
      data.getUint32(4, Endian.little) <= bytes.length - 8 &&
      data.getUint32(8) == 0x57454250) {
    final end = data.getUint32(4, Endian.little) + 8;
    final size = _webpSize(bytes, data, 12, end);
    if (size != null) return accept('webp', size.$1, size.$2);
  }
  if (data.getUint16(0) == 0xffd8) {
    var pos = 2;
    int? width;
    int? height;
    var inScan = false, hasData = false, completeScan = false;
    while (pos < bytes.length) {
      if (bytes[pos] != 0xff) {
        if (!inScan) break;
        hasData = true;
        pos = bytes.indexOf(0xff, pos);
        if (pos < 0) break;
      }
      while (pos < bytes.length && bytes[pos] == 0xff) {
        pos++;
      }
      if (pos >= bytes.length) break;
      final tag = bytes[pos++];
      // A stuffed FF byte or restart marker belongs to the current scan.
      // Other markers end it. Progressive JPEGs can have several scans.
      if (inScan) {
        if (tag == 0) {
          hasData = true;
          continue;
        }
        if (tag >= 0xd0 && tag <= 0xd7) continue;
        if (!hasData) break;
        inScan = false;
        completeScan = true;
      }
      if (tag == 0xd9) {
        if (completeScan && width != null && height != null) {
          return accept('jpg', width, height);
        }
        break;
      }
      if (tag == 0x01) continue;
      if (tag < 0xc0 || (tag >= 0xd0 && tag <= 0xd8)) break;
      if (pos + 2 > bytes.length) break;
      final size = data.getUint16(pos);
      if (size < 2 || pos + size > bytes.length) break;
      if (tag == 0xda) {
        if (width == null || size < 8 || size != 6 + 2 * bytes[pos + 2]) {
          break;
        }
        inScan = true;
        hasData = false;
      } else if (tag <= 0xcf && !const {0xc4, 0xc8, 0xcc}.contains(tag)) {
        if (width != null || size < 11 || size != 8 + 3 * bytes[pos + 7]) {
          break;
        }
        height = data.getUint16(pos + 3);
        width = data.getUint16(pos + 5);
      }
      pos += size;
    }
  }
  throw const FormatException('Unsupported image format');
}

// Check container structure without decoding pixels. The end marker belongs
// to the image stream and need not be the last byte of a photo file.
bool _completePng(Uint8List bytes, ByteData data) {
  var pos = 8;
  var payload = 0;
  while (pos + 12 <= bytes.length) {
    final len = data.getUint32(pos);
    final type = data.getUint32(pos + 4);
    if (len > bytes.length - pos - 12) return false;
    // Check critical chunks only. Damaged ancillary metadata should not
    // prevent a complete image from loading.
    if (bytes[pos + 4] & 0x20 == 0 &&
        getCrc32(Uint8List.sublistView(bytes, pos + 4, pos + 8 + len)) !=
            data.getUint32(pos + 8 + len)) {
      return false;
    }
    if (type == 0x49444154) payload += len; // IDAT
    // IEND must follow at least a zlib header, deflate data and checksum.
    if (type == 0x49454e44) return len == 0 && payload >= 8;
    pos += 12 + len;
  }
  return false;
}

bool _completeGif(Uint8List bytes, ByteData data) {
  int tableSize(int packed) => packed & 0x80 == 0 ? 0 : 3 * (2 << (packed & 7));
  final width = data.getUint16(6, Endian.little);
  final height = data.getUint16(8, Endian.little);
  var pos = 13 + tableSize(bytes[10]);
  var hasImage = false;
  while (pos < bytes.length) {
    final tag = bytes[pos++];
    if (tag == 0x3b) return hasImage;
    if (tag == 0x21) {
      pos++; // Extension label.
    } else if (tag == 0x2c) {
      if (pos + 9 > bytes.length) return false;
      final w = data.getUint16(pos + 4, Endian.little);
      final h = data.getUint16(pos + 6, Endian.little);
      if (w == 0 ||
          h == 0 ||
          data.getUint16(pos, Endian.little) + w > width ||
          data.getUint16(pos + 2, Endian.little) + h > height) {
        return false;
      }
      pos += 9 + tableSize(bytes[pos + 8]);
      if (pos + 2 > bytes.length ||
          bytes[pos] < 1 ||
          bytes[pos] > 8 ||
          bytes[pos + 1] == 0) {
        return false;
      }
      pos++; // LZW minimum code size.
      hasImage = true;
    } else {
      return false;
    }
    // Both image data and extensions end at a zero-length sub-block.
    // A 3B inside a palette, comment or compressed pixels is not a trailer.
    while (true) {
      if (pos >= bytes.length) return false;
      final size = bytes[pos++];
      if (size == 0) break;
      pos += size;
    }
  }
  return false;
}

// RIFF size excludes trailing file metadata. Every chunk, including its
// even-byte padding, must fit inside that boundary. VP8X is only a canvas.
(int, int)? _webpSize(
  Uint8List bytes,
  ByteData data,
  int pos,
  int end, {
  bool frame = false,
}) {
  int uint24(int at) =>
      data.getUint16(at, Endian.little) + (bytes[at + 2] << 16);
  (int, int)? canvas;
  var hasPixels = false, animated = false, hasAnimationHeader = false;
  while (pos + 8 <= end) {
    final tag = data.getUint32(pos);
    final size = data.getUint32(pos + 4, Endian.little);
    final start = pos + 8;
    pos = start + size + (size & 1);
    if (pos > end) return null;
    (int, int) pixels;
    switch (tag) {
      case 0x56503858: // VP8X
        if (frame || canvas != null || size != 10) return null;
        canvas = (1 + uint24(start + 4), 1 + uint24(start + 7));
        animated = bytes[start] & 2 != 0;
        continue;
      case 0x414e494d: // ANIM
        if (!animated || size != 6) return null;
        hasAnimationHeader = true;
        continue;
      case 0x414e4d46: // ANMF
        if (!hasAnimationHeader || canvas == null || size < 16) return null;
        final w = 1 + uint24(start + 6), h = 1 + uint24(start + 9);
        if (2 * uint24(start) + w > canvas.$1 ||
            2 * uint24(start + 3) + h > canvas.$2 ||
            _webpSize(bytes, data, start + 16, start + size, frame: true) !=
                (w, h)) {
          return null;
        }
        hasPixels = true;
        continue;
      case 0x5650384c: // VP8L
        if (size <= 5 || bytes[start] != 0x2f) return null;
        final bits = data.getUint32(start + 1, Endian.little);
        if (bits >> 29 != 0) return null;
        pixels = ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
      case 0x56503820: // VP8 key frame
        if (size <= 10 ||
            bytes[start] & 1 != 0 ||
            uint24(start + 3) != 0x2a019d ||
            (uint24(start) >> 5) > size - 10) {
          return null;
        }
        pixels = (
          data.getUint16(start + 6, Endian.little) & 0x3fff,
          data.getUint16(start + 8, Endian.little) & 0x3fff,
        );
      default:
        continue;
    }
    if (animated || hasPixels || canvas != null && canvas != pixels) {
      return null;
    }
    canvas = pixels;
    hasPixels = true;
  }
  return pos == end && hasPixels ? canvas : null;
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
