part of 'app_controller.dart';

/// Chapter selection and reading positions stay local. Only edits to the
/// underlying manuscript produce a new Drive revision.
extension StoryWorkspace on AppController {
  StoryProgress get storyProgress =>
      _storyProgress[activeStory.id] ?? const StoryProgress();
  String get activeChapterId {
    final id = storyProgress.chapterId;
    return id.isNotEmpty && activeStory.book.chapter(id) != null ? id : '';
  }

  String get activeStoryText =>
      activeStory.book.editorText(activeChapterId) ?? activeStory.content;

  void saveStoryPosition(
    String storyId,
    String chapterId,
    StoryPosition value,
  ) {
    if (_disposed) return;
    final progress = _storyProgress[storyId] ?? const StoryProgress();
    if (progress.positions[chapterId] == value) return;
    _storyProgress[storyId] = progress.remember(chapterId, value);
    _schedulePersist();
  }

  void importStoryBook(String title, StoryBook book) {
    if (book.chapters.isEmpty) throw const FormatException();
    importStoryText(title: title, content: '', book: book);
  }

  StoryDocument editStoryText(
    StoryDocument doc,
    String chapterId,
    String next,
  ) {
    final now = AppController._nextEdit(doc.updatedAtMs);
    return doc.copyWith(
      book: chapterId.isEmpty
          ? doc.book.editFull(next, now)
          : doc.book.writeEditorText(chapterId, next, now),
      updatedAtMs: now,
    );
  }

  void changeBook(StoryBook book, String selected) {
    if (_isGeneratingStory || book.chapters.isEmpty) return;
    final current = activeStory;
    _pushStoryUndo(current.book);
    _lastStoryContinuationPrevContent = null;
    _storyProgress[current.id] = storyProgress.select(
      book.chapter(selected) == null ? '' : selected,
    );
    updateActiveStory(
      current.copyWith(book: book),
      bumpContentVersion: true,
      immediatePersist: true,
    );
  }

  // An undo or a snapshot restore is a fresh revision, not a resurrection of
  // an old timestamp. Preserve unchanged rows, including concurrent edits.
  StoryBook _restoreBook(StoryBook target) {
    final old = activeStory.book;
    final now = AppController._nextEdit(activeStory.updatedAtMs);
    final chapters = {for (final c in old.chapters) c.id: c};
    final volumes = {for (final v in old.volumes) v.id: v};
    final deleted = {...old.deletedChapters, ...target.deletedChapters};
    final removed = {...old.deletedVolumes, ...target.deletedVolumes};
    final rows = <StoryChapter>[];
    final groups = <StoryVolume>[];
    for (final c in target.chapters) {
      final prev = chapters.remove(c.id);
      final stamp = max(prev?.updatedAtMs ?? 0, deleted.remove(c.id) ?? 0);
      rows.add(
        identical(prev, c) ? c : c.copyWith(updatedAtMs: max(stamp + 1, now)),
      );
    }
    for (final v in target.volumes) {
      final prev = volumes.remove(v.id);
      final stamp = max(prev?.updatedAtMs ?? 0, removed.remove(v.id) ?? 0);
      groups.add(
        identical(prev, v) ? v : v.copyWith(updatedAtMs: max(stamp + 1, now)),
      );
    }
    for (final c in chapters.values) {
      deleted[c.id] = max(now, c.updatedAtMs + 1);
    }
    for (final v in volumes.values) {
      removed[v.id] = max(now, v.updatedAtMs + 1);
    }
    return target.copyWith(
      chapters: rows,
      volumes: groups,
      deletedChapters: deleted,
      deletedVolumes: removed,
      orderUpdatedAtMs: max(old.orderUpdatedAtMs + 1, now),
      metadataUpdatedAtMs: old.outline == target.outline
          ? old.metadataUpdatedAtMs
          : now,
    );
  }

  /// The context viewer and the real request use the same chapter projection.
  /// Summaries and overrides are temporary. Never append them to saved prose.
  StoryDocument storyForModel(StoryDocument doc) {
    final book = doc.book;
    final selected = book.chapter(activeChapterId);
    if (selected == null &&
        book.outline.trim().isEmpty &&
        book.chapters.length == 1 &&
        book.chapters.first.memory == null &&
        book.chapters.first.authorsNote == null) {
      return doc;
    }
    final current = selected ?? book.chapters.last;
    final zh = strings.zh;
    final earlier = book.chapters.takeWhile((e) => e.id != current.id).toList();
    final memories = <String>[];
    final original = current.memory ?? doc.memory;
    if (original.trim().isNotEmpty) memories.add(original);
    if (book.outline.trim().isNotEmpty) {
      memories.add('[${zh ? "全书大纲" : "Outline"}]\n${book.outline.trim()}');
    }
    final recent = earlier.reversed
        .where((e) => e.summary.trim().isNotEmpty)
        .take(4)
        .toList()
        .reversed;
    if (recent.isNotEmpty) {
      memories.add(
        '[${zh ? "前文摘要" : "Previous chapters"}]\n${recent.map((e) => [e.title, e.summary.trim()].where((s) => s.isNotEmpty).join(" · ")).join("\n")}',
      );
    }
    if (selected != null &&
        earlier.isNotEmpty &&
        earlier.last.summary.trim().isEmpty) {
      final prev = earlier.last.text;
      var start = max(0, prev.length - 800);
      if (start > 0 &&
          prev.codeUnitAt(start) >= 0xdc00 &&
          prev.codeUnitAt(start) <= 0xdfff) {
        start++;
      }
      memories.add(
        '[${zh ? "上章结尾" : "Previous ending"}]\n${prev.substring(start)}',
      );
    }
    final history = memories.skip(original.trim().isEmpty ? 0 : 1).join('\n');
    return doc.copyWith(
      book: selected == null
          ? book
          : StoryBook(
              chapters: [current.copyWith(text: book.editorText(current.id))],
            ),
      memory: memories.join('\n\n'),
      authorsNote: current.authorsNote ?? doc.authorsNote,
      lorebook: history.isEmpty
          ? doc.lorebook
          : [
              for (final entry in doc.lorebook)
                entry.matchesText(history)
                    ? entry.copyWith(alwaysActive: true)
                    : entry,
            ],
    );
  }

  Future<String> summarizeChapter(StoryChapter chapter) async {
    final profile = activeAiProfile;
    if (profile == null) {
      throw NovelAiTextException(
        strings.t(
          '请先在「设置 → AI 接口」配置摘要使用的模型。',
          'Configure a model in Settings → AI Providers first.',
        ),
      );
    }
    return _textService.summarizeChapter(profile: profile, text: chapter.text);
  }
}
