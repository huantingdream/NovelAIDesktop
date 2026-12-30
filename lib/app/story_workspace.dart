part of 'app_controller.dart';

/// Chapter selection and reading positions stay local. Only edits to the
/// underlying manuscript produce a new Drive revision.
extension StoryWorkspace on AppController {
  bool canUseStoryModel(NaiTextModel model) {
    if (model == NaiTextModel.glm46 &&
        (accountInformation?.trialActionsLeft ?? 0) > 0) {
      return true;
    }
    final sub = subscription;
    if (sub == null || !sub.active) return false;
    return switch (model) {
      NaiTextModel.xialong ||
      NaiTextModel.erato => sub.tier == SubscriptionTier.opus,
      NaiTextModel.glm46 ||
      NaiTextModel.kayra => sub.tier != SubscriptionTier.paper,
    };
  }

  StoryContextBudget storyContextBudget(StoryGenerationConfig config) =>
      StoryContextBudget.forSubscription(config, subscription);

  /// Apply temporary per-request limits without overwriting the author's presets.
  StoryGenerationConfig storyRequestConfig(StoryDocument projected) {
    final config = StoryContextBuilder.forChapter(projected, storyConfig);
    if (config.backend != StoryEngineBackend.novelAi) return config;
    final length = storyContextBudget(config).reservedOutput;
    return length == config.maxLength
        ? config
        : config.copyWith(maxLength: length);
  }

  void moveLorebookEntry(String storyId, String entryId, int destination) {
    final doc = activeStory;
    if (doc.id != storyId ||
        destination < 0 ||
        destination >= doc.lorebook.length) {
      return;
    }
    final index = doc.lorebook.indexWhere((entry) => entry.id == entryId);
    if (index < 0 || index == destination) return;
    final ordered = [...doc.lorebook];
    ordered.insert(destination, ordered.removeAt(index));
    _saveLoreOrder(doc, ordered);
  }

  void sortLorebook(
    String storyId, {
    bool alwaysFirst = false,
    bool descending = false,
  }) {
    final doc = activeStory;
    if (doc.id != storyId || doc.lorebook.length < 2) return;
    final sorted = doc.lorebook.indexed.toList()
      ..sort((a, b) {
        final x = a.$2;
        final y = b.$2;
        if (alwaysFirst) {
          if (x.alwaysActive != y.alwaysActive) return x.alwaysActive ? -1 : 1;
        } else {
          final order = x.name.trim().toLowerCase().compareTo(
            y.name.trim().toLowerCase(),
          );
          if (order != 0) return descending ? -order : order;
        }
        return a.$1.compareTo(b.$1);
      });
    if (sorted.indexed.every((item) => item.$1 == item.$2.$1)) return;
    _saveLoreOrder(doc, [for (final entry in sorted) entry.$2]);
  }

  void _saveLoreOrder(StoryDocument doc, List<LorebookEntry> ordered) {
    updateActiveStory(
      doc.copyWith(
        lorebook: ordered,
        updatedAtMs: AppController._nextEdit(doc.updatedAtMs),
      ),
    );
  }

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
    _positionPersistTimer?.cancel();
    _positionPersistTimer = Timer(const Duration(milliseconds: 650), () {
      _positionPersistTimer = null;
      if (!_disposed) unawaited(_persist(trackDirty: false));
    });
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
  StoryDocument storyForModel(StoryDocument doc, {String? chapterId}) {
    final book = doc.book;
    final selected = book.chapter(chapterId ?? activeChapterId);
    if (selected == null &&
        book.outline.trim().isEmpty &&
        book.chapters.length == 1 &&
        book.chapters.first.memory == null &&
        book.chapters.first.authorsNote == null) {
      return doc;
    }
    final current = selected ?? book.chapters.last;
    return doc.copyWith(
      book: selected == null
          ? book
          : StoryBook(
              chapters: [current.copyWith(text: book.editorText(current.id))],
            ),
      // Keep the editable text separate from the source material. The
      // generation budget and script hooks are applied later, on each run.
      continuity: (
        previous: List<StoryChapter>.unmodifiable(
          book.chapters.takeWhile((e) => e.id != current.id),
        ),
        title: current.title,
        outline: book.outline,
        zh: strings.zh,
        selected: selected != null,
      ),
      memory: current.memory ?? doc.memory,
      authorsNote: current.authorsNote ?? doc.authorsNote,
      snapshots: selected == null ? null : const [],
      illustrations: selected == null ? null : const [],
      coverImagePath: selected == null ? null : '',
      coverIllustrationId: selected == null ? null : '',
      deletedIllustrations: selected == null ? null : const {},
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
