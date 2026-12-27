part of 'story_book_files.dart';

/// ZIP members stay in memory and scripts are never loaded.
abstract final class _Epub {
  static const _uuid = Uuid();
  static const _xhtml = 'application/xhtml+xml';
  static const _html = 'http://www.w3.org/1999/xhtml';
  static const _declaration = '<?xml version="1.0" encoding="UTF-8"?>';
  static const _xml = XmlDefaultEntityMapping.xml();
  static const _mime = 'application/epub+zip';
  static const _maxPage = 8 * 1024 * 1024;
  static final _invalidXml = RegExp(
    r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]',
  );

  static String _escape(String value) => _xml
      .encodeText(value.replaceAll(_invalidXml, ''))
      .replaceAll('"', '&quot;');

  static Uint8List encode(
    String title,
    List<StoryChapter> chapters,
    List<StoryVolume> volumes,
    bool zh,
    _EpubPictureWriter pictures,
  ) {
    final archive = Archive();
    var total = 0;
    void put(String path, String text) {
      final bytes = utf8.encode(text);
      total += bytes.length;
      if (bytes.length > _maxPage || total > StoryBookFiles.maxUnpackedBytes) {
        throw const FormatException();
      }
      final item = ArchiveFile.bytes(path, bytes);
      if (path == 'mimetype') item.compression = CompressionType.none;
      archive.addFile(item);
    }

    put('mimetype', _mime);
    put('META-INF/container.xml', '''$_declaration
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="EPUB/package.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''');
    final language = zh ? 'zh-CN' : 'en';
    final name = _escape(title);
    final items = StringBuffer();
    final spine = StringBuffer();
    final toc = StringBuffer();
    final cover = pictures.cover;
    final coverMetadata = cover == null
        ? ''
        : '<meta name="cover" content="${cover.id}"/>';
    for (final image in pictures.pool.files.values) {
      final attr = image == cover ? ' properties="cover-image"' : '';
      items.writeln(
        '<item id="${image.id}" href="${image.path}" media-type="${image.mime}"$attr/>',
      );
      total += image.bytes.length;
      if (total > StoryBookFiles.maxUnpackedBytes) {
        throw const FormatException();
      }
      archive.addFile(
        ArchiveFile.bytes('EPUB/${image.path}', image.bytes)
          ..compression = CompressionType.none,
      );
    }
    final coverPage = pictures.separateCover;
    if (cover != null && coverPage != null) {
      items.writeln(
        '<item id="cover-page" href="cover.xhtml" media-type="$_xhtml"/>',
      );
      spine.writeln('<itemref idref="cover-page"/>');
      put(
        'EPUB/cover.xhtml',
        '''$_declaration
<html xmlns="$_html" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="$language">
<head><title>$name</title><style>figure{margin:0;text-align:center}img{max-width:100%;height:auto}</style></head>
<body epub:type="cover">${_EpubPictureWriter.figure(cover, coverPage)}</body></html>''',
      );
    }
    final groups = {
      for (final (i, v) in volumes.indexed) v.id: (i + 1, v.title),
    };
    for (final (i, chapter) in chapters.indexed) {
      final ordinal = i + 1;
      final file = 'chapter$ordinal.xhtml';
      final volume = groups[chapter.volumeId];
      final label = chapter.title.trim().isNotEmpty
          ? chapter.title
          : (chapters.length == 1
                ? title
                : (zh ? '第 $ordinal 章' : 'Chapter $ordinal'));
      final escapedLabel = _escape(label);
      final volumeTag = volume == null
          ? ''
          : ' data-volume="${volume.$1}" data-volume-title="${_escape(volume.$2)}"';
      items.writeln('<item id="c$ordinal" href="$file" media-type="$_xhtml"/>');
      spine.writeln('<itemref idref="c$ordinal"/>');
      final section = volume == null ? '' : '${_escape(volume.$2)} · ';
      toc.writeln('<li><a href="$file">$section$escapedLabel</a></li>');
      final body = StringBuffer();
      final text = chapter.text;
      final breakPattern = RegExp(r'\r\n?|\n');
      if (text.length > _maxPage ||
          breakPattern.allMatches(text).length > 50000) {
        throw const FormatException();
      }
      final breaks = text.contains('\r')
          ? breakPattern
                .allMatches(text)
                .map(
                  (m) => m[0] == '\r\n'
                      ? 'b'
                      : m[0] == '\r'
                      ? 'r'
                      : 'n',
                )
                .join()
          : '';
      final lineEndings = breaks.isEmpty ? '' : ' data-breaks="$breaks"';
      var hasTitle = false;
      final placements = pictures.byChapter[chapter.id] ?? const <_Placement>[];
      var next = 0;
      var cursor = 0;
      void place(int offset, {bool finished = false, bool insideLine = false}) {
        while (next < placements.length &&
            placements[next].offset <= offset &&
            (finished || placements[next].offset < text.length)) {
          final pic = placements[next++];
          body.write(
            _EpubPictureWriter.figure(
              pic.file,
              pic.picture,
              offset: pic.atEnd ? -1 : pic.offset,
              insideLine: insideLine,
            ),
          );
        }
      }

      for (final (index, line) in text.split(breakPattern).indexed) {
        final prefix = RegExp(r'^#{1,6}[ \t]+').firstMatch(line)?[0] ?? '';
        final source = line.substring(prefix.length);
        final start = cursor + prefix.length;
        place(start);
        final isTitle = source.trim() == label.trim();
        if (isTitle) hasTitle = true;
        final tag = isTitle
            ? 'h1'
            : prefix.isNotEmpty
            ? 'h2'
            : 'p';
        final attr = prefix.isEmpty ? '' : ' data-prefix="$prefix"';
        body.write('<$tag$attr>');
        var consumed = 0;
        while (next < placements.length &&
            placements[next].offset < start + source.length) {
          var split = placements[next].offset - start;
          // Keep the original UTF-16 anchor in data-offset, but never divide
          // a scalar when a stale anchor falls inside a surrogate pair.
          final unit = source.codeUnitAt(split);
          if (unit >= 0xdc00 && unit <= 0xdfff) split++;
          body.write(_escape(source.substring(consumed, split)));
          place(start + split, insideLine: true);
          consumed = split;
        }
        body.write(
          source.isEmpty ? '<br/>' : _escape(source.substring(consumed)),
        );
        body.write('</$tag>');
        cursor +=
            line.length +
            (index < breaks.length && breaks[index] == 'b' ? 2 : 1);
      }
      place(chapter.text.length, finished: true);
      final added = hasTitle || chapters.length == 1 && chapter.title.isEmpty
          ? ''
          : '<h1>$escapedLabel</h1>';
      put(
        'EPUB/$file',
        '''$_declaration
<html xmlns="$_html" xml:lang="$language"><head><title>$escapedLabel</title>
<style>body{line-height:1.7;margin:5%}h1,h2{line-height:1.3}p{white-space:pre-wrap;margin:0.3em 0}figure,.illustration{display:block;margin:1em 0;text-align:center}img{max-width:100%;height:auto}figcaption,.caption{display:block;font-size:0.9em}</style></head>
<body$volumeTag>$added<article data-novelai-text="1"$lineEndings>$body</article></body></html>''',
      );
    }
    put(
      'EPUB/nav.xhtml',
      '''$_declaration
<html xmlns="$_html" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="$language">
<head><title>$name</title></head><body><nav epub:type="toc"><h1>$name</h1><ol>$toc</ol></nav></body></html>''',
    );
    final modified = DateTime.now().toUtc().toIso8601String().split('.').first;
    put('EPUB/package.opf', '''$_declaration
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="book-id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="book-id">urn:uuid:${_uuid.v4()}</dc:identifier>
<dc:title>$name</dc:title><dc:language>$language</dc:language>
<meta property="dcterms:modified">${modified}Z</meta>$coverMetadata</metadata>
<manifest><item id="nav" href="nav.xhtml" media-type="$_xhtml" properties="nav"/>$items</manifest>
<spine>$spine</spine></package>''');
    return ZipEncoder().encodeBytes(archive);
  }

  static ImportedBook decode(
    Uint8List bytes,
    String fallback,
    List<BookPicture>? pictures,
    List<String>? warnings,
  ) {
    final zip = _EpubZip(bytes);
    final assets = _EpubPictureReader(zip);
    if (StoryBookFiles._readText(zip.read('mimetype')).trim() != _mime) {
      throw const FormatException();
    }
    final container = zip.xml('META-INF/container.xml');
    final opf = _resolve(
      '',
      _tags(container, 'rootfile').first.getAttribute('full-path')!,
    );
    final package = zip.xml(opf);
    final metadata = _tags(package, 'metadata').firstOrNull;
    final title = metadata == null
        ? ''
        : _tags(metadata, 'title').firstOrNull?.innerText.trim() ?? '';
    final manifest = <String, String>{};
    final coverId = metadata == null
        ? null
        : _tags(metadata, 'meta')
              .where((e) => e.getAttribute('name')?.toLowerCase() == 'cover')
              .firstOrNull
              ?.getAttribute('content');
    String? legacyCover;
    String? nav;
    for (final item in _tags(_tags(package, 'manifest').first, 'item')) {
      final mime = item.getAttribute('media-type')?.toLowerCase() ?? '';
      final isImage = mime.startsWith('image/');
      if (!isImage && !const {_xhtml, 'text/html'}.contains(mime)) continue;
      final id = item.getAttribute('id')!;
      final href = item.getAttribute('href')!;
      if (isImage &&
          (href.startsWith('//') || Uri.tryParse(href)?.hasScheme == true)) {
        assets.warning('unsupported');
        continue;
      }
      final path = _resolve(opf, href);
      final properties = (item.getAttribute('properties') ?? '').split(
        RegExp(r'\s+'),
      );
      if (isImage) {
        assets.media[path] = mime;
        if (properties.contains('cover-image')) assets.coverPath = path;
        if (id == coverId) legacyCover = path;
        continue;
      }
      if (manifest.containsKey(id)) throw const FormatException();
      manifest[id] = path;
      if (properties.contains('nav')) {
        nav = path;
      }
      if (id == coverId ||
          _coverLabel(id) ||
          _coverLabel(p.posix.basenameWithoutExtension(path))) {
        assets.coverPages.add(path);
      }
    }
    assets.coverPath ??= legacyCover;
    if (coverId != null &&
        assets.coverPath == null &&
        !manifest.containsKey(coverId)) {
      assets.warning('missing');
    }
    for (final ref in _tags(package, 'reference')) {
      if (ref.getAttribute('type')?.toLowerCase() != 'cover') continue;
      final path = _resolve(opf, ref.getAttribute('href')!);
      if (assets.media.containsKey(path)) {
        assets.coverPath ??= path;
      } else {
        assets.coverPages.add(path);
      }
    }
    final paths = <String>{};
    for (final ref in _tags(_tags(package, 'spine').first, 'itemref')) {
      final path = manifest[ref.getAttribute('idref')];
      if (ref.getAttribute('linear') == 'no' &&
          !assets.coverPages.contains(path)) {
        continue;
      }
      if (path == nav && nav != null) continue;
      if (path == null ||
          !paths.add(path) ||
          paths.length > StoryBookFiles.maxChapters) {
        throw const FormatException();
      }
    }
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final volumes = <String, StoryVolume>{};
    final chapters = <StoryChapter>[];
    final coverOnlyPages = assets.coverPages.difference(paths);
    for (final path in [...coverOnlyPages, ...paths]) {
      if (assets.coverPages.contains(path) && !zip.has(path)) {
        assets.warning('missing');
        continue;
      }
      final document = zip.xml(path);
      final body = _tags(document, 'body').first;
      final article = body.childElements
          .where(
            (e) =>
                e.localName == 'article' &&
                e.getAttribute('data-novelai-text') == '1',
          )
          .firstOrNull;
      final pageTitle =
          _tags(document, 'title').firstOrNull?.innerText.trim() ?? '';
      final String text;
      final String chapterTitle;
      var volumeId = '';
      final refs = <_PictureRef>[];
      final pageIsCover =
          assets.coverPages.contains(path) ||
          _coverLabel(pageTitle) ||
          (body.getAttribute('type', namespaceUri: '*') ?? '')
              .split(' ')
              .contains('cover') ||
          _tags(
            body,
            'section',
          ).any((s) => s.getAttribute('type', namespaceUri: '*') == 'cover');
      if (article != null) {
        final lines = <String>[];
        for (final line in article.childElements) {
          if (line.localName == 'figure') {
            final offset =
                int.tryParse(line.getAttribute('data-offset') ?? '') ?? 0;
            final caption =
                _tags(line, 'figcaption').firstOrNull?.innerText ?? '';
            for (final img in _tags(line, 'img')) {
              assets.readTag(path, img, offset, refs, caption: caption);
            }
            continue;
          }
          if (!const {'p', 'h1', 'h2'}.contains(line.localName)) {
            throw const FormatException();
          }
          final prefix = line.getAttribute('data-prefix') ?? '';
          if (prefix.isNotEmpty &&
              !RegExp(r'^#{1,6}[ \t]+$').hasMatch(prefix)) {
            throw const FormatException();
          }
          final prose = StringBuffer(prefix);
          for (final node in line.children) {
            if (node is XmlText || node is XmlCDATA) {
              prose.write(node.value ?? '');
              continue;
            }
            if (node is! XmlElement) continue;
            if (node.localName == 'br' && node.children.isEmpty) continue;
            if (node.localName != 'span' ||
                node.getAttribute('class') != 'illustration') {
              throw const FormatException();
            }
            final caption =
                node.childElements
                    .where(
                      (e) =>
                          e.localName == 'span' &&
                          e.getAttribute('class') == 'caption',
                    )
                    .firstOrNull
                    ?.innerText ??
                '';
            final offset =
                int.tryParse(node.getAttribute('data-offset') ?? '') ?? 0;
            for (final img in node.childElements.where(
              (e) => e.localName == 'img',
            )) {
              assets.readTag(path, img, offset, refs, caption: caption);
            }
          }
          lines.add(prose.toString());
        }
        chapterTitle = pageTitle;
        final breaks = article.getAttribute('data-breaks') ?? '';
        if (breaks.isEmpty) {
          text = lines.join('\n');
        } else {
          if (breaks.length != lines.length - 1 ||
              breaks.contains(RegExp('[^bnr]'))) {
            throw const FormatException();
          }
          final manuscript = StringBuffer(lines.first);
          for (var i = 0; i < breaks.length; i++) {
            manuscript.write(
              breaks[i] == 'b'
                  ? '\r\n'
                  : breaks[i] == 'r'
                  ? '\r'
                  : '\n',
            );
            manuscript.write(lines[i + 1]);
          }
          text = manuscript.toString();
        }
        final key = body.getAttribute('data-volume');
        if (key != null) {
          final group = volumes.putIfAbsent(
            key,
            () => StoryVolume(
              id: _uuid.v4(),
              title: body.getAttribute('data-volume-title') ?? '',
              updatedAtMs: stamp,
            ),
          );
          volumeId = group.id;
        }
      } else {
        final prose = _prose(body, path, assets, refs);
        final metadataCover =
            refs.length == 1 &&
            refs.first.path == assets.coverPath &&
            path == paths.firstOrNull;
        if ((pageIsCover || metadataCover) && refs.isNotEmpty) {
          final separate =
              prose.text.isEmpty ||
              _coverLabel(prose.text.replaceFirst('## ', '')) ||
              coverOnlyPages.contains(path);
          assets.useCover(refs.first, separate: separate);
          if (separate) {
            if (refs.length == 1) continue;
            refs.removeAt(0);
          }
        }
        if (coverOnlyPages.contains(path) ||
            (prose.text.isEmpty && refs.isEmpty)) {
          continue;
        }
        chapterTitle = prose.heading.isEmpty ? pageTitle : prose.heading;
        text = prose.text.isEmpty ? '' : '${prose.text}\n\n';
        // A single spine document may hold an entire plain-text novel.
        if (path == paths.last &&
            chapters.isEmpty &&
            !coverOnlyPages.contains(path)) {
          final parsed = StoryBook.fromText(text, updatedAtMs: stamp);
          if (parsed.chapters.length > StoryBookFiles.maxChapters) {
            throw const FormatException();
          }
          if (parsed.chapters.length > 1) {
            chapters.addAll(parsed.chapters);
            volumes.addAll({
              for (final volume in parsed.volumes) volume.id: volume,
            });
            for (final ref in refs) {
              final chapter = parsed.atOffset(ref.offset);
              assets.place(
                chapter.id,
                ref.at(
                  (ref.offset - parsed.startOf(chapter.id)).clamp(
                    0,
                    chapter.text.length,
                  ),
                ),
              );
            }
            continue;
          }
        }
      }
      chapters.add(
        StoryChapter(
          id: _uuid.v4(),
          title: chapterTitle,
          text: text,
          volumeId: volumeId,
          updatedAtMs: stamp,
        ),
      );
      for (final ref in refs) {
        assets.place(
          chapters.last.id,
          ref.at(ref.offset < 0 ? -1 : ref.offset.clamp(0, text.length)),
        );
      }
    }
    final resolved = assets.resolve();
    if (chapters.isEmpty && resolved.isNotEmpty) {
      chapters.add(
        StoryChapter(
          id: _uuid.v4(),
          title: title,
          text: '',
          updatedAtMs: stamp,
        ),
      );
    }
    if (chapters.isEmpty) throw const FormatException();
    pictures?.addAll(resolved);
    warnings?.addAll(assets.messages);
    return (
      title: title.isEmpty ? fallback : title,
      book: StoryBook(
        chapters: chapters,
        volumes: volumes.values.toList(),
        orderUpdatedAtMs: stamp,
      ),
    );
  }

  static bool _coverLabel(String value) => RegExp(
    r'^(?:cover(?:[-_ ]?page)?|front[-_ ]?cover|title[-_ ]?page|封面)$',
    caseSensitive: false,
  ).hasMatch(value.trim());

  static Iterable<XmlElement> _tags(XmlNode node, String local) => node
      .descendants
      .whereType<XmlElement>()
      .where((e) => e.localName == local);

  static String _resolve(String parent, String href) {
    final decoded = Uri.decodeComponent(href.split('#').first.split('?').first);
    if (decoded.isEmpty ||
        decoded.startsWith('/') ||
        decoded.contains(':') ||
        decoded.contains('\\')) {
      throw const FormatException();
    }
    final key = p.posix.normalize(
      p.posix.join(p.posix.dirname(parent), decoded),
    );
    _EpubZip.validateName(key);
    return key;
  }

  static ({String heading, String text}) _prose(
    XmlElement body,
    String path,
    _EpubPictureReader assets,
    List<_PictureRef> refs,
  ) {
    final lines = <String>[];
    final current = StringBuffer();
    var heading = '';
    var length = 0;
    void flush() {
      final text = current.toString().trim();
      if (text.isNotEmpty) {
        length += text.length + (lines.isEmpty ? 0 : 1);
        lines.add(text);
      }
      current.clear();
    }

    void visit(
      XmlNode node,
      int depth, {
      String caption = '',
      bool inHeading = false,
    }) {
      if (depth > 100) throw const FormatException();
      if (node is XmlText || node is XmlCDATA) {
        current.write(node.value?.replaceAll(RegExp(r'[\t\r\n ]+'), ' ') ?? '');
        return;
      }
      if (node is! XmlElement || node.getAttribute('hidden') != null) return;
      final tag = node.localName.toLowerCase();
      if (const {
        'script',
        'style',
        'figcaption',
        'iframe',
        'nav',
        'audio',
        'video',
        'object',
        'noscript',
        'rt',
        'rp',
      }.contains(tag)) {
        return;
      }
      if (tag == 'img' || tag == 'image' || tag == 'svg') {
        final offset =
            length +
            (current.isEmpty
                ? 0
                : (length == 0 ? 0 : 1) +
                      current.toString().trim().length +
                      (inHeading ? 3 : 0));
        if (tag == 'svg') {
          final alt = caption.isNotEmpty
              ? caption
              : _tags(node, 'title').firstOrNull?.innerText.trim() ?? '';
          for (final image in _tags(node, 'image')) {
            assets.readTag(path, image, offset, refs, caption: alt);
          }
        } else {
          assets.readTag(path, node, offset, refs, caption: caption);
        }
        return;
      }
      if (tag == 'figure') {
        caption = _tags(node, 'figcaption').firstOrNull?.innerText.trim() ?? '';
      }
      final title = const {'h1', 'h2', 'h3'}.contains(tag);
      final block =
          title ||
          const {
            'div',
            'p',
            'li',
            'section',
            'article',
            'br',
            'tr',
            'blockquote',
            'hr',
            'pre',
          }.contains(tag);
      if (block) flush();
      for (final child in node.children) {
        visit(
          child,
          depth + 1,
          caption: caption,
          inHeading: inHeading || title,
        );
      }
      if (title && current.isNotEmpty) {
        final label = current.toString().trim();
        if (heading.isEmpty) heading = label;
        current.clear();
        current.write('## $label');
      }
      if (block) flush();
    }

    visit(body, 0);
    flush();
    return (heading: heading, text: lines.join('\n'));
  }
}

/// Enumerate headers lazily before decompressing any entry. archive 4.8
/// caps inflate at the declared size and checks the actual size and CRC.
class _EpubZip {
  _EpubZip(Uint8List bytes) {
    final stream = InputMemoryStream(bytes);
    var total = 0;
    for (final item in ZipDirectory().headers(stream, verify: true)) {
      final name = item.filename;
      validateName(name);
      const limit = StoryBookFiles.maxUnpackedBytes;
      if (_entries.length >= 10000 ||
          _entries.containsKey(name) ||
          item.uncompressedSize < 0 ||
          item.uncompressedSize > limit - total ||
          item.compressedSize < 0 ||
          item.compressedSize > bytes.length ||
          item.generalPurposeBitFlag & 1 != 0 ||
          !const {0, 8}.contains(item.compressionMethod) ||
          (item.externalFileAttributes >> 16) & 0xf000 == 0xa000) {
        throw const FormatException();
      }
      total += item.uncompressedSize;
      _entries[name] = item;
    }
  }
  final _entries = <String, ZipFileHeader>{};
  var _remaining = StoryBookFiles.maxUnpackedBytes;
  static void validateName(String name) {
    if (name.isEmpty ||
        name.length > 1024 ||
        name.startsWith('/') ||
        name.contains('\\') ||
        name.contains(':') ||
        name.contains('\x00') ||
        name.split('/').any((s) => s == '.' || s == '..')) {
      throw const FormatException();
    }
  }

  bool has(String key) => _entries.containsKey(key);

  Uint8List read(String key, {int limit = _Epub._maxPage}) {
    final entry = _entries[key];
    if (entry == null ||
        entry.uncompressedSize <= 0 ||
        entry.uncompressedSize > limit ||
        entry.uncompressedSize > _remaining) {
      throw const FormatException();
    }
    final file = entry.file!;
    if (file.flags & 1 != 0 ||
        file.uncompressedSize != entry.uncompressedSize ||
        !const {
          CompressionType.none,
          CompressionType.deflate,
        }.contains(file.compressionMethod)) {
      throw const FormatException();
    }
    file.verify = true;
    file.throwOnError = true;
    _remaining -= entry.uncompressedSize;
    return file.getStream().toUint8List();
  }

  XmlDocument xml(String path) {
    final text = StoryBookFiles._readText(read(path));
    if ('<'.allMatches(text).length > 160000 ||
        RegExp(r'<!ENTITY', caseSensitive: false).hasMatch(text)) {
      throw const FormatException();
    }
    return XmlDocument.parse(
      text,
      entityMapping: const XmlDefaultEntityMapping.html5(),
    );
  }
}
