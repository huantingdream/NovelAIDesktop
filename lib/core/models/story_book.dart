import 'dart:math' as math;

import 'package:uuid/uuid.dart';

const _uuid = Uuid();
const _unchanged = Object();

/// Cursor and scroll fractions are local to this device's editor and reader.
typedef StoryPosition = ({int cursor, double edit, double read});

class StoryProgress {
  const StoryProgress({
    this.chapterId = '',
    this.lastChapterId = '',
    this.positions = const {},
  });
  final String chapterId, lastChapterId;
  final Map<String, StoryPosition> positions;
  StoryProgress select(String id) => StoryProgress(
    chapterId: id,
    lastChapterId: id.isEmpty ? lastChapterId : id,
    positions: positions,
  );
  StoryProgress remember(String id, StoryPosition position) => StoryProgress(
    chapterId: chapterId,
    lastChapterId: lastChapterId,
    positions: {...positions, id: position},
  );
  Map<String, dynamic> toJson() => {
    'chapterId': chapterId,
    'last': lastChapterId,
    'positions': {
      for (final e in positions.entries)
        e.key: [e.value.cursor, e.value.edit, e.value.read],
    },
  };
  static Map<String, StoryProgress> read(Object? raw) {
    final result = <String, StoryProgress>{};
    if (raw is! Map) return result;
    for (final row in raw.entries) {
      final v = row.value;
      if (row.key is! String || v is! Map || v['positions'] is! Map) continue;
      final positions = <String, StoryPosition>{};
      for (final e in (v['positions'] as Map).entries) {
        if (e.key is! String) continue;
        if (e.value case [int cursor, num edit, num read]) {
          positions[e.key] = (
            cursor: cursor,
            edit: edit.clamp(0, 1).toDouble(),
            read: read.clamp(0, 1).toDouble(),
          );
        }
      }
      result[row.key] = StoryProgress(
        chapterId: _str(v['chapterId']),
        lastChapterId: _str(v['last']),
        positions: positions,
      );
    }
    return result;
  }
}

int _time(Object? value) =>
    value is int && value >= 0 && value < 8640000000000000 ? value : 0;
int _next(int previous, int now) => math.max(previous + 1, now);
String _str(Object? v) => v is String ? v : '';

class StoryVolume {
  const StoryVolume({
    required this.id,
    required this.title,
    this.updatedAtMs = 0,
  });
  final String id, title;
  final int updatedAtMs;
  StoryVolume copyWith({String? id, String? title, int? updatedAtMs}) =>
      StoryVolume(
        id: id ?? this.id,
        title: title ?? this.title,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'updatedAtMs': updatedAtMs,
  };
  factory StoryVolume.fromJson(Map<String, dynamic> json) => StoryVolume(
    id: _str(json['id']),
    title: _str(json['title']),
    updatedAtMs: _time(json['updatedAtMs']),
  );
}

class StoryChapter {
  const StoryChapter({
    required this.id,
    required this.title,
    required this.text,
    this.volumeId = '',
    this.summary = '',
    this.closesVolume = false,
    this.targetChars,
    this.memory,
    this.authorsNote,
    this.updatedAtMs = 0,
  });
  final String id, title, text, volumeId, summary;
  final bool closesVolume;

  /// Null inherits the default. Zero explicitly disables the target.
  final int? targetChars;
  // Null inherits the book setting. An empty string intentionally disables it.
  final String? memory, authorsNote;
  final int updatedAtMs;

  StoryChapter copyWith({
    String? id,
    String? title,
    String? text,
    String? volumeId,
    String? summary,
    bool? closesVolume,
    Object? targetChars = _unchanged,
    Object? memory = _unchanged,
    Object? authorsNote = _unchanged,
    int? updatedAtMs,
  }) => StoryChapter(
    id: id ?? this.id,
    title: title ?? this.title,
    text: text ?? this.text,
    volumeId: volumeId ?? this.volumeId,
    summary: summary ?? this.summary,
    closesVolume: closesVolume ?? this.closesVolume,
    targetChars: identical(targetChars, _unchanged)
        ? this.targetChars
        : targetChars as int?,
    memory: identical(memory, _unchanged) ? this.memory : memory as String?,
    authorsNote: identical(authorsNote, _unchanged)
        ? this.authorsNote
        : authorsNote as String?,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  StoryChapter renamed(String name, int now) {
    final label = name.trim().replaceAll(RegExp(r'[\r\n]+'), ' ');
    if (label.isEmpty || label == title) return this;
    var raw = text;
    for (final h in _headings(text)) {
      if (h.volume || h.title != title) continue;
      final line = text.substring(h.start, h.end);
      final start = h.start + line.indexOf(title);
      final prefix = line.trimLeft().startsWith('#') || _chapter.hasMatch(label)
          ? ''
          : '## ';
      raw = text.replaceRange(start, start + title.length, '$prefix$label');
      break;
    }
    return copyWith(
      title: label,
      text: raw,
      updatedAtMs: _next(updatedAtMs, now),
    );
  }

  Map<String, dynamic> toJson({bool includeText = true}) => {
    'id': id,
    'title': title,
    if (includeText) 'text': text else 'length': text.length,
    if (volumeId.isNotEmpty) 'volumeId': volumeId,
    if (summary.isNotEmpty) 'summary': summary,
    if (memory != null) 'memory': memory,
    if (authorsNote != null) 'authorsNote': authorsNote,
    if (closesVolume) 'closesVolume': true,
    if (targetChars != null) 'targetChars': targetChars,
    'updatedAtMs': updatedAtMs,
  };

  factory StoryChapter.fromJson(Map<String, dynamic> json) => StoryChapter(
    id: _str(json['id']),
    title: _str(json['title']),
    text: _str(json['text']),
    volumeId: _str(json['volumeId']),
    summary: _str(json['summary']),
    memory: json['memory'] is String ? json['memory'] : null,
    authorsNote: json['authorsNote'] is String ? json['authorsNote'] : null,
    closesVolume: json['closesVolume'] == true,
    targetChars: json['targetChars'] is int
        ? (json['targetChars'] as int).clamp(0, 100000)
        : null,
    updatedAtMs: _time(json['updatedAtMs']),
  );
}

typedef _Heading = ({int start, int end, String title, bool volume, int depth});
final _volume = RegExp(
  r'^(?:第[〇零一二三四五六七八九十百千万两壹贰叁肆伍陆柒捌玖拾佰仟0-9０-９]+[卷部篇]|卷[〇零一二三四五六七八九十百千0-9０-９]+|(?:vol(?:ume)?\.?|book|part)\s+(?:[0-9]+|[ivxlcdm]+)\b)',
  caseSensitive: false,
);
final _chapter = RegExp(
  r'^(?:第\s*[〇零一二三四五六七八九十百千万两壹贰叁肆伍陆柒捌玖拾佰仟0-9０-９]+\s*[章节回话幕]|(?:序章|前言|序言|楔子|尾声|终章|后记|番外)(?:$|[\s：:·（(一二三四五六七八九十0-9])|(?:ch(?:apter)?\.?\s+(?:\d+|[ivxlcdm]+|one|two|three|four|five|six|seven|eight|nine|ten)|prologue|epilogue)\b)',
  caseSensitive: false,
);
final _markdown = RegExp(r'^(#{1,3})[ \t]+(.+?)(?:\s+#+)?$');
final _generationNote = RegExp(
  r"^(?:创作说明|创作思路|作者的话|写作说明|author['’]s notes?|writing notes?)\s*(?:[:：]|$)",
  caseSensitive: false,
);

Iterable<_Heading> _headings(String text) sync* {
  String? fence;
  for (int pos = 0; pos < text.length;) {
    final start = pos;
    final newline = text.indexOf('\n', pos);
    final end = newline == -1 ? text.length : newline;
    pos = end + 1;
    if (end - start > 180) continue;
    final line = text.substring(start, end).trim();
    if (line.startsWith('\x60\x60\x60') || line.startsWith('~~~')) {
      final marker = line.substring(0, 3);
      if (fence == null) {
        fence = marker;
      } else if (fence == marker) {
        fence = null;
      }
      continue;
    }
    if (fence != null || line.isEmpty) continue;
    final md = _markdown.firstMatch(line);
    final title = md?.group(2)?.trim() ?? line;
    final volume = _volume.hasMatch(title);
    if (!volume && md == null && !_chapter.hasMatch(title)) continue;
    yield (
      start: start,
      end: end,
      title: title,
      volume: volume,
      depth: md?.group(1)?.length ?? 0,
    );
  }
}

/// The ordered chapter slices are the manuscript. On disk the legacy
/// "content" string carries all prose once, alongside lengths in UTF-16 units.
class StoryBook {
  const StoryBook({
    required this.chapters,
    this.volumes = const [],
    this.deletedChapters = const {},
    this.deletedVolumes = const {},
    this.outline = '',
    this.orderUpdatedAtMs = 0,
    this.metadataUpdatedAtMs = 0,
  });
  final List<StoryChapter> chapters;
  final List<StoryVolume> volumes;
  final Map<String, int> deletedChapters, deletedVolumes;
  final String outline;
  final int orderUpdatedAtMs, metadataUpdatedAtMs;
  int get length => chapters.fold<int>(0, (n, c) => n + c.text.length);
  String get content => chapters.length == 1
      ? chapters.first.text
      : chapters.map((c) => c.text).join();
  StoryChapter? chapter(String id) =>
      chapters.where((c) => c.id == id).firstOrNull;

  // Keep the line break before the next heading out of the editable range.
  // Appending a stream to a middle chapter must not swallow that heading.
  String separatorAfter(StoryChapter c) {
    if (c == chapters.last || !c.text.endsWith('\n')) return '';
    final next = chapters[chapters.indexOf(c) + 1];
    if (_headings(next.text).firstOrNull?.start != 0) return '';
    return c.text.endsWith('\r\n') ? '\r\n' : '\n';
  }

  String? editorText(String id) {
    final c = chapter(id);
    if (c == null) return null;
    return c.text.substring(0, c.text.length - separatorAfter(c).length);
  }

  StoryBook writeEditorText(String id, String text, int stamp) {
    final c = chapter(id);
    if (c == null) return this;
    return editChapter(id, text + separatorAfter(c), stamp);
  }

  StoryBook copyWith({
    List<StoryChapter>? chapters,
    List<StoryVolume>? volumes,
    Map<String, int>? deletedChapters,
    Map<String, int>? deletedVolumes,
    String? outline,
    int? orderUpdatedAtMs,
    int? metadataUpdatedAtMs,
  }) => StoryBook(
    chapters: chapters ?? this.chapters,
    volumes: volumes ?? this.volumes,
    deletedChapters: deletedChapters ?? this.deletedChapters,
    deletedVolumes: deletedVolumes ?? this.deletedVolumes,
    outline: outline ?? this.outline,
    orderUpdatedAtMs: orderUpdatedAtMs ?? this.orderUpdatedAtMs,
    metadataUpdatedAtMs: metadataUpdatedAtMs ?? this.metadataUpdatedAtMs,
  );

  int startOf(String id) {
    var offset = 0;
    for (final c in chapters) {
      if (c.id == id) return offset;
      offset += c.text.length;
    }
    return 0;
  }

  StoryChapter atOffset(int offset) {
    for (final c in chapters) {
      if (offset < c.text.length) return c;
      offset -= c.text.length;
    }
    return chapters.last;
  }

  /// Deterministic IDs let two machines upgrade the same legacy story offline.
  /// Heading lines, front matter, blank lines and CRLFs are never discarded.
  factory StoryBook.fromText(String text, {int updatedAtMs = 0}) {
    final headings = _headings(text).toList();
    final hasSecond = headings.any((h) => h.depth == 2);
    final volumes = <StoryVolume>[];
    final starts = <({int start, String title, String volume})>[];
    var group = '';
    int? pending;
    void add(int offset, String label) {
      if (starts.isEmpty && offset > 0) {
        final intro = text.substring(0, offset).trim();
        if (intro.isEmpty ||
            (!intro.contains('\n') && intro.startsWith('# '))) {
          offset = 0;
        } else {
          starts.add((start: 0, title: '', volume: ''));
        }
      }
      starts.add((start: offset, title: label, volume: group));
    }

    for (final h in headings) {
      if (h.volume) {
        if (pending != null) add(pending, '');
        group = 'volume-${volumes.length + 1}';
        volumes.add(
          StoryVolume(id: group, title: h.title, updatedAtMs: updatedAtMs),
        );
        pending = h.start;
      } else {
        if (hasSecond &&
            (h.depth == 3 || h.depth == 1) &&
            !_chapter.hasMatch(h.title)) {
          continue;
        }
        add(pending ?? h.start, h.title);
        pending = null;
      }
    }
    if (pending != null) add(pending, '');
    if (starts.isEmpty) add(0, '');
    return StoryBook(
      volumes: volumes,
      orderUpdatedAtMs: updatedAtMs,
      metadataUpdatedAtMs: updatedAtMs,
      chapters: [
        for (final (i, s) in starts.indexed)
          StoryChapter(
            id: 'chapter-${i + 1}',
            volumeId: s.volume,
            title: s.title,
            text: text.substring(
              s.start,
              i + 1 == starts.length ? text.length : starts[i + 1].start,
            ),
            updatedAtMs: updatedAtMs,
          ),
      ],
    );
  }

  StoryBook replaceChapter(StoryChapter next) => copyWith(
    chapters: [for (final c in chapters) c.id == next.id ? next : c],
  );

  /// Only inspect new, complete headings once the stream has finished.
  /// Never reparse manual chapter boundaries or touch later chapters.
  StoryBook splitContinuation(StoryChapter original, int from, int now) {
    final index = chapters.indexWhere((c) => c.id == original.id);
    if (index < 0) return this;
    final current = chapters[index];
    final text = current.text;
    final starts = <_Heading>[];
    for (final h in _headings(text)) {
      if (h.start < from ||
          h.volume ||
          h.title.length > 90 ||
          _generationNote.hasMatch(h.title)) {
        continue;
      }
      final plain = _chapter.firstMatch(h.title);
      if (h.depth != 2 && plain == null) continue;
      // “第二章的线索……” is prose. A plain heading needs a separator
      // after its number. Do not count ordinary dialogue or scene breaks.
      if (h.depth == 0 &&
          plain != null &&
          plain.end < h.title.length &&
          !RegExp(r'[\s:：·.、—\-（(]').hasMatch(h.title[plain.end])) {
        continue;
      }
      if (h.depth == 0 && RegExp(r'[。！？!?；;，,]').hasMatch(h.title)) continue;
      if (starts.isEmpty && text.substring(0, h.start).trim().isEmpty) continue;
      starts.add(h);
    }
    if (starts.isEmpty) return this;
    final stamp = _next(current.updatedAtMs, now);
    final first = text.substring(0, starts.first.start);
    return copyWith(
      orderUpdatedAtMs: _next(orderUpdatedAtMs, now),
      chapters: [
        ...chapters.take(index),
        original.copyWith(text: first, updatedAtMs: stamp),
        for (final (i, h) in starts.indexed)
          StoryChapter(
            id: _uuid.v4(),
            title: h.title,
            volumeId: original.volumeId,
            text: text.substring(
              h.start,
              i + 1 < starts.length ? starts[i + 1].start : text.length,
            ),
            updatedAtMs: stamp,
          ),
        ...chapters.skip(index + 1),
      ],
    );
  }

  StoryBook split(String id, int offset, int now) {
    final i = chapters.indexWhere((c) => c.id == id);
    if (i < 0) return this;
    final old = chapters[i];
    if (offset <= 0 || offset >= old.text.length) return this;
    final unit = old.text.codeUnitAt(offset);
    if ((unit >= 0xdc00 && unit <= 0xdfff) ||
        (unit == 10 && old.text.codeUnitAt(offset - 1) == 13)) {
      return this;
    }
    final tail = old.text.substring(offset);
    final heading = _headings(tail).firstOrNull;
    final stamp = _next(old.updatedAtMs, now);
    return copyWith(
      chapters: [
        ...chapters.take(i),
        old.copyWith(
          text: old.text.substring(0, offset),
          closesVolume: false,
          updatedAtMs: stamp,
        ),
        StoryChapter(
          id: _uuid.v4(),
          title: heading?.start == 0 ? heading!.title : '',
          text: tail,
          volumeId: old.volumeId,
          memory: old.memory,
          authorsNote: old.authorsNote,
          closesVolume: old.closesVolume,
          updatedAtMs: stamp,
        ),
        ...chapters.skip(i + 1),
      ],
      orderUpdatedAtMs: _next(orderUpdatedAtMs, now),
    );
  }

  StoryChapter _edited(StoryChapter c, String text, int now) {
    if (c.text == text) return c;
    _Heading? heading(String raw) {
      final all = _headings(raw).where((h) => !h.volume);
      final first = all.firstOrNull;
      if (first?.depth == 1 && first?.title != c.title) {
        return all.where((h) => h.depth == 2).firstOrNull ?? first;
      }
      return first;
    }

    final h = heading(text);
    final original = heading(c.text);
    final updateTitle =
        h != null &&
        (h.start == 0 ||
            original?.title == c.title ||
            (c.title.isEmpty && text.substring(0, h.start).trim().isEmpty));
    return c.copyWith(
      text: text,
      title: updateTitle ? h.title : null,
      updatedAtMs: _next(c.updatedAtMs, now),
    );
  }

  StoryBook editChapter(String id, String text, int now) {
    final c = chapter(id);
    if (c == null || c.text == text) return this;
    return replaceChapter(_edited(c, text, now));
  }

  /// Map a contiguous editor replacement to its original chapter(s). Preserve
  /// boundaries outside that span, including manual splits with no heading.
  StoryBook editFull(String text, int now) {
    final old = content;
    if (old == text) return this;
    var start = 0;
    final common = math.min(old.length, text.length);
    while (start < common && old.codeUnitAt(start) == text.codeUnitAt(start)) {
      start++;
    }
    var end = old.length, newEnd = text.length;
    while (end > start &&
        newEnd > start &&
        old.codeUnitAt(end - 1) == text.codeUnitAt(newEnd - 1)) {
      end--;
      newEnd--;
    }
    final a = atOffset(start);
    final b = atOffset(math.max(start, end - 1));
    final i = chapters.indexOf(a), j = chapters.indexOf(b);
    final from = startOf(a.id);
    final to = startOf(b.id) + b.text.length + text.length - old.length;
    final part = text.substring(from, to);
    final parsed = StoryBook.fromText(part, updatedAtMs: now);
    if (i == j && parsed.chapters.length == 1 && parsed.volumes.isEmpty) {
      return replaceChapter(_edited(a, part, now));
    }
    final prior = chapters.sublist(i, j + 1);
    final oldMarkers = StoryBook.fromText(prior.map((c) => c.text).join())
        .chapters
        .length;
    final expand =
        parsed.chapters.length > 1 &&
        (i != j || parsed.chapters.length > oldMarkers);
    final slices = expand
        ? parsed.chapters
        : [StoryChapter(id: a.id, title: a.title, text: part)];
    final used = <String>{};
    final rows = <StoryChapter>[];
    final newVolumes = <StoryVolume>[];
    final volumeMap = <String, String>{};
    for (final v in parsed.volumes) {
      final existing = volumes.where((e) => e.title == v.title).firstOrNull;
      final id = existing?.id ?? _uuid.v4();
      if (existing == null && expand) newVolumes.add(v.copyWith(id: id));
      volumeMap[v.id] = id;
    }
    // Reserve exact matches first. Inserting a new heading above an existing
    // chapter must not give the new material that chapter's settings or ID.
    final assigned = <int, StoryChapter>{};
    void reserve(String Function(StoryChapter) key) {
      final candidates = <String, List<StoryChapter>>{};
      for (final c in prior.reversed) {
        if (!used.contains(c.id) && key(c).isNotEmpty) {
          (candidates[key(c)] ??= []).add(c);
        }
      }
      for (final (k, s) in slices.indexed) {
        if (assigned.containsKey(k)) continue;
        final matches = candidates[key(s)];
        if (matches == null || matches.isEmpty) continue;
        final c = matches.removeLast();
        assigned[k] = c;
        used.add(c.id);
      }
    }

    reserve((c) => c.text);
    reserve((c) => c.title);
    final remaining = prior
        .where((c) => !used.contains(c.id))
        .toList()
        .reversed
        .toList();
    for (final (k, s) in slices.indexed) {
      final match =
          assigned[k] ?? (remaining.isEmpty ? null : remaining.removeLast());
      if (match != null) {
        used.add(match.id);
        final revised = _edited(match, s.text, now);
        rows.add(
          expand && s.volumeId.isNotEmpty
              ? revised.copyWith(volumeId: volumeMap[s.volumeId])
              : revised,
        );
      } else {
        rows.add(
          s.copyWith(
            id: _uuid.v4(),
            volumeId: volumeMap[s.volumeId] ?? a.volumeId,
            updatedAtMs: now,
          ),
        );
      }
    }
    final removed = {
      for (final c in prior)
        if (!used.contains(c.id)) c.id: _next(c.updatedAtMs, now),
    };
    final reordered =
        removed.isNotEmpty ||
        rows.length != prior.length ||
        rows.indexed.any((entry) => entry.$2.id != prior[entry.$1].id);
    return copyWith(
      chapters: [...chapters.take(i), ...rows, ...chapters.skip(j + 1)],
      volumes: [...volumes, ...newVolumes],
      deletedChapters: {...deletedChapters, ...removed},
      orderUpdatedAtMs: reordered
          ? _next(orderUpdatedAtMs, now)
          : orderUpdatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'chapters': [for (final c in chapters) c.toJson(includeText: false)],
    'volumes': [for (final v in volumes) v.toJson()],
    if (deletedChapters.isNotEmpty) 'deletedChapters': deletedChapters,
    if (deletedVolumes.isNotEmpty) 'deletedVolumes': deletedVolumes,
    if (outline.isNotEmpty) 'outline': outline,
    'orderUpdatedAtMs': orderUpdatedAtMs,
    'metadataUpdatedAtMs': metadataUpdatedAtMs,
  };

  static StoryBook read(Object? raw, String text, int stamp) =>
      tryRead(raw, text) ?? StoryBook.fromText(text, updatedAtMs: stamp);
  static StoryBook? tryRead(Object? raw, String text) {
    if (raw is! Map || raw['chapters'] is! List) return null;
    final seen = <String>{};
    final chapters = <StoryChapter>[], volumes = <StoryVolume>[];
    if (raw['volumes'] is List) {
      for (final entry in raw['volumes'] as List) {
        if (entry is! Map<String, dynamic>) continue;
        final v = StoryVolume.fromJson(entry);
        if (v.id.isNotEmpty && seen.add(v.id)) volumes.add(v);
      }
    }
    final volumeIds = seen.toSet();
    seen.clear();
    var offset = 0;
    for (final row in raw['chapters'] as List) {
      if (row is! Map<String, dynamic>) return null;
      final count = row['length'];
      final id = row['id'];
      if (count is! int ||
          count < 0 ||
          count > text.length - offset ||
          id is! String ||
          id.isEmpty ||
          !seen.add(id)) {
        return null;
      }
      final end = offset + count;
      if (end < text.length &&
          text.codeUnitAt(end) >= 0xdc00 &&
          text.codeUnitAt(end) <= 0xdfff) {
        return null;
      }
      chapters.add(
        StoryChapter.fromJson({
          ...row,
          'text': text.substring(offset, end),
          if (!volumeIds.contains(row['volumeId'])) 'volumeId': '',
        }),
      );
      offset = end;
    }
    if (offset != text.length || chapters.isEmpty) return null;
    Map<String, int> deleted(Object? x) => x is Map
        ? {
            for (final entry in x.entries)
              if (entry.key is String && _time(entry.value) > 0)
                entry.key as String: _time(entry.value),
          }
        : {};
    return StoryBook(
      chapters: chapters,
      volumes: volumes,
      outline: _str(raw['outline']),
      metadataUpdatedAtMs: _time(raw['metadataUpdatedAtMs']),
      orderUpdatedAtMs: _time(raw['orderUpdatedAtMs']),
      deletedChapters: deleted(raw['deletedChapters']),
      deletedVolumes: deleted(raw['deletedVolumes']),
    );
  }
}
