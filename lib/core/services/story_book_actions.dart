import 'dart:math' as math;

import '../models/story_models.dart';

/// Structural edits use IDs, so a stale menu cannot affect another chapter.
/// Indexes for moves are in the destination *after* removing the moved item.
class StoryBookActions {
  StoryBookActions(this.book, {int? now})
    : _clock = now ?? DateTime.now().millisecondsSinceEpoch;

  final StoryBook book;
  final int _clock;

  // Keep ordering and tombstones newer even after importing a book from a
  // machine with a clock ahead of this one.
  late final int _stamp = math.max(
    _clock,
    1 +
        [
          book.orderUpdatedAtMs,
          for (final chapter in book.chapters) chapter.updatedAtMs,
          for (final volume in book.volumes) volume.updatedAtMs,
          ...book.deletedChapters.values,
          ...book.deletedVolumes.values,
        ].reduce(math.max),
  );

  /// Empty and missing volume IDs are visible in the ungrouped section.
  static Map<String, List<StoryChapter>> groups(StoryBook book) {
    final result = <String, List<StoryChapter>>{
      '': [],
      for (final volume in book.volumes) volume.id: [],
    };
    for (final chapter in book.chapters) {
      (result[chapter.volumeId] ?? result['']!).add(chapter);
    }
    return result;
  }

  StoryBook addVolume(String id, String title) {
    if (id.isEmpty ||
        title.trim().isEmpty ||
        book.deletedVolumes.containsKey(id) ||
        book.volumes.any((v) => v.id == id)) {
      return book;
    }
    return book.copyWith(
      volumes: [
        ...book.volumes,
        StoryVolume(id: id, title: title.trim(), updatedAtMs: _stamp),
      ],
      orderUpdatedAtMs: _stamp,
    );
  }

  StoryBook renameVolume(String id, String title) {
    final i = book.volumes.indexWhere((v) => v.id == id);
    if (i < 0 ||
        title.trim().isEmpty ||
        book.volumes[i].title == title.trim()) {
      return book;
    }
    final volumes = book.volumes.toList();
    final old = volumes[i].title;
    final label = title.trim().replaceAll(RegExp(r'[\r\n]+'), ' ');
    volumes[i] = volumes[i].copyWith(title: label, updatedAtMs: _stamp);
    final next = book.copyWith(volumes: volumes);
    final first = book.chapters.where((c) => c.volumeId == id).firstOrNull;
    if (first == null) return next;
    final heading = _volumeHeading(first, old);
    if (heading == null) return next;
    final line = heading.group(0)!;
    final start = heading.start + line.indexOf(old);
    final prefix =
        line.trimLeft().startsWith('#') ||
            StoryBook.fromText(label).volumes.isNotEmpty
        ? ''
        : '# ';
    return next.replaceChapter(
      first.copyWith(
        text: first.text.replaceRange(
          start,
          start + old.length,
          '$prefix$label',
        ),
        updatedAtMs: _stamp,
      ),
    );
  }

  // A legacy manuscript can carry a volume heading inside its first chapter.
  // Only touch a matching opening heading, never a title mentioned in prose.
  static RegExpMatch? _volumeHeading(StoryChapter first, String title) {
    if (title.trim().isEmpty || title.contains('\n')) return null;
    final text = first.text;
    final pattern = RegExp(
      r'^[ \t]*(?:#{1,3}[ \t]+)?' +
          RegExp.escape(title) +
          r'(?:[ \t]+#+)?[ \t]*(?:\r?\n|$)',
      multiLine: true,
    );
    final match = pattern.firstMatch(text);
    if (match == null) return null;
    final intro = text.substring(0, match.start).trim();
    if (intro.isNotEmpty && (!intro.startsWith('# ') || intro.contains('\n'))) {
      return null;
    }
    if ((first.title == title || !match.group(0)!.trimLeft().startsWith('#')) &&
        StoryBook.fromText(title).volumes.isEmpty) {
      return null;
    }
    return match;
  }

  StoryBook removeVolume(String id) {
    if (id.isEmpty || !book.volumes.any((v) => v.id == id)) return book;
    final sections = groups(book);
    sections['']!.addAll(
      sections
          .remove(id)!
          .map((c) => c.copyWith(volumeId: '', updatedAtMs: _stamp)),
    );
    return _ordered(sections).copyWith(
      volumes: book.volumes.where((v) => v.id != id).toList(),
      deletedVolumes: {...book.deletedVolumes, id: _stamp},
    );
  }

  StoryBook moveVolume(String id, int index) {
    final volumes = book.volumes.toList();
    final from = volumes.indexWhere((v) => v.id == id);
    if (from < 0 || index < 0 || index >= volumes.length || from == index) {
      return book;
    }
    final source = volumes.removeAt(from);
    volumes.insert(index, source);
    final sections = groups(book);
    return _ordered({
      '': sections['']!,
      for (final volume in volumes) volume.id: sections[volume.id]!,
    }).copyWith(volumes: volumes);
  }

  StoryBook addChapter(String id, String title, {String volumeId = ''}) {
    final sections = groups(book);
    if (id.isEmpty ||
        title.trim().isEmpty ||
        !sections.containsKey(volumeId) ||
        book.deletedChapters.containsKey(id) ||
        book.chapters.any((c) => c.id == id)) {
      return book;
    }
    sections[volumeId]!.add(
      StoryChapter(
        id: id,
        title: title.trim(),
        text: '## ${title.trim()}\n\n',
        volumeId: volumeId,
        updatedAtMs: _stamp,
      ),
    );
    return _ordered(sections);
  }

  StoryBook renameChapter(String id, String title) {
    final i = book.chapters.indexWhere((c) => c.id == id);
    if (i < 0 ||
        title.trim().isEmpty ||
        book.chapters[i].title == title.trim()) {
      return book;
    }
    final chapters = book.chapters.toList();
    chapters[i] = chapters[i].renamed(title.trim(), _stamp);
    return book.copyWith(chapters: chapters);
  }

  StoryBook moveChapter(String id, String volumeId, {int? index}) {
    final sections = groups(book);
    final target = sections[volumeId];
    final chapter = book.chapters.where((c) => c.id == id).firstOrNull;
    if (chapter == null || target == null) return book;
    final source = sections[chapter.volumeId] ?? sections['']!;
    final from = source.indexOf(chapter);
    source.removeAt(from);
    final to = index ?? target.length;
    if (to < 0 || to > target.length || (source == target && from == to)) {
      return book;
    }
    target.insert(
      to,
      chapter.volumeId == volumeId
          ? chapter
          : chapter.copyWith(volumeId: volumeId, updatedAtMs: _stamp),
    );
    return _ordered(sections);
  }

  StoryBook removeChapter(String id) {
    if (book.chapters.length <= 1 || !book.chapters.any((c) => c.id == id)) {
      return book;
    }
    final sections = groups(book);
    for (final list in sections.values) {
      list.removeWhere((c) => c.id == id);
    }
    return _ordered(sections)
        .copyWith(deletedChapters: {...book.deletedChapters, id: _stamp});
  }

  /// Keep all prose, including the second heading. A cursor split may have
  /// occurred mid-sentence, so merging must reproduce the original bytes.
  StoryBook merge(String firstId, String secondId) {
    final chapters = book.chapters.toList();
    final i = chapters.indexWhere((c) => c.id == firstId);
    if (i < 0 || i + 1 >= chapters.length || chapters[i + 1].id != secondId) {
      return book;
    }
    final first = chapters[i];
    final second = chapters.removeAt(i + 1);
    String? combine(String? a, String? b) {
      if (a == null || a.isEmpty) return b ?? a;
      if (b == null || b.isEmpty || a == b) return a;
      return '$a\n\n$b';
    }

    chapters[i] = first.copyWith(
      text: first.text + second.text,
      summary: combine(first.summary, second.summary)!,
      memory: combine(first.memory, second.memory),
      authorsNote: combine(first.authorsNote, second.authorsNote),
      closesVolume: first.closesVolume || second.closesVolume,
      updatedAtMs: _stamp,
    );
    return book.copyWith(
      chapters: chapters,
      orderUpdatedAtMs: _stamp,
      deletedChapters: {...book.deletedChapters, secondId: _stamp},
    );
  }

  StoryBook _ordered(Map<String, List<StoryChapter>> sections) {
    // When a volume's first chapter changes, carry its imported heading to
    // the new first chapter without recreating or duplicating the original.
    final previousSections = groups(book);
    final detach = <String, int>{};
    final attach = <String, String>{};
    for (final volume in book.volumes) {
      final first = previousSections[volume.id]?.firstOrNull;
      final target = sections[volume.id];
      if (first == null ||
          target == null ||
          target.isEmpty ||
          first.id == target.first.id) {
        continue;
      }
      final heading = _volumeHeading(first, volume.title);
      if (heading == null) continue;
      detach[first.id] = heading.end;
      final prefix = first.text.substring(0, heading.end);
      attach[target.first.id] = prefix.endsWith('\n') ? prefix : '$prefix\n';
    }
    final chapters = sections.values.expand((group) => group).map((c) {
      if (!attach.containsKey(c.id) && !detach.containsKey(c.id)) return c;
      final body = c.text.substring(detach[c.id] ?? 0);
      return c.copyWith(
        text: "${attach[c.id] ?? ''}$body",
        updatedAtMs: _stamp,
      );
    }).toList();
    // Only newly adjacent text can need separation. Leave unrelated boundaries
    // and user whitespace untouched, including exact mid-paragraph splits.
    final oldNext = <String, String>{};
    String? last;
    for (final c in book.chapters) {
      if (c.text.isEmpty) continue;
      if (last != null) oldNext[last] = c.id;
      last = c.id;
    }
    int? previous;
    for (final (index, next) in chapters.indexed) {
      if (next.text.isEmpty) continue;
      if (previous != null) {
        final prev = chapters[previous];
        if (oldNext[prev.id] != next.id &&
            !prev.text.endsWith('\n') &&
            !next.text.startsWith('\n') &&
            !next.text.startsWith('\r\n')) {
          chapters[previous] = prev.copyWith(
            text: '${prev.text}\n\n',
            updatedAtMs: _stamp,
          );
        }
      }
      previous = index;
    }
    return book.copyWith(chapters: chapters, orderUpdatedAtMs: _stamp);
  }
}
