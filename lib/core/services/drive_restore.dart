import 'dart:convert';
import 'dart:math' show max;

import '../models/prompt_models.dart';
import '../models/story_models.dart';
import 'drive_story_fields.dart';
import 'snippet_dedup.dart';
import 'snippet_tree.dart';
import 'storage_service.dart';

const _invalidHistory = FormatException('无效的 Drive 配置历史快照');

/// The general import parser deliberately accepts partial/legacy backups.
/// Restoring a revision interprets absence as deletion, so require a complete
/// desktop configuration and reject rows that the importer might silently skip.
bool _validateHistory(String text) {
  final root = jsonDecode(text);
  if (root is! Map<String, dynamic> ||
      root['kind'] != 'novelai-assistant' ||
      root['source'] != 'novelai-desktop' ||
      root['version'] != 1 ||
      root['exportedAt'] is! int ||
      (root['exportedAt'] as int) <= 0 ||
      root['prefs'] is! Map<String, dynamic>) {
    throw _invalidHistory;
  }
  final prefs = root['prefs'] as Map<String, dynamic>;

  void checkRows(
    Object? rows,
    List<String> fields, {
    bool category = false,
    bool preset = false,
  }) {
    if (rows is! List) throw _invalidHistory;
    final seen = <String>{};
    for (final row in rows) {
      if (row is! Map<String, dynamic>) throw _invalidHistory;
      final id = row[category ? 'name' : 'id'];
      if (id is! String || id.trim().isEmpty || !seen.add(id.trim())) {
        throw _invalidHistory;
      }
      if (row.containsKey('deleted')) {
        if (category ||
            row['deleted'] != true ||
            row['updatedAt'] is! int ||
            (row['updatedAt'] as int) <= 0) {
          throw _invalidHistory;
        }
      } else if (fields.any((field) => row[field] is! String) ||
          (preset && row['values'] is! Map)) {
        throw _invalidHistory;
      }
    }
  }

  checkRows(root['presets'], ['name'], preset: true);
  checkRows(root['snippets'], ['name', 'content', 'target', 'category']);
  checkRows(prefs['snippetCategories'], ['target'], category: true);
  if (root.containsKey('stories')) {
    checkRows(root['stories'], ['title', 'content']);
    for (final row in root['stories'] as List) {
      if (row['deleted'] == true) continue;
      if (row.containsKey('book')) {
        _validateBook(row['book'], row['content'] as String);
      }
      final images = row['illustrations'] ?? const [];
      checkRows(images, const []);
      if ((images as List).any((e) => e.containsKey('deleted'))) {
        throw _invalidHistory;
      }
      final alive = {for (final item in images) item['id']};
      final retired = row['deletedIllustrations'] ?? const {};
      if (retired is! Map ||
          retired.entries.any(
            (e) =>
                alive.contains(e.key) ||
                e.key.toString().trim().isEmpty ||
                e.value is! int ||
                e.value <= 0 ||
                e.value >= 8640000000000000,
          )) {
        throw _invalidHistory;
      }
      final cover = row['coverIllustrationId'] ?? '';
      if (cover != '' && !alive.contains(cover)) throw _invalidHistory;
    }
  }
  if (prefs.containsKey('galleryCollections')) {
    checkRows(prefs['galleryCollections'], ['name']);
  }
  for (final field in [
    'deletedSnippetCategories',
    'snippetCategoryUpdatedAt',
    'galleryImageCollectionsUpdatedAt',
  ]) {
    if (!prefs.containsKey(field)) continue;
    final dates = prefs[field];
    if (dates is! Map || dates.values.any((v) => v is! int || v <= 0)) {
      throw _invalidHistory;
    }
  }
  if (prefs.containsKey('galleryImageCollections')) {
    final images = prefs['galleryImageCollections'];
    if (images is! Map ||
        images.values.any((v) => v is! List || v.any((id) => id is! String))) {
      throw _invalidHistory;
    }
  }
  return root.containsKey('stories');
}

// StoryBook.read can recover text from a bad index by detecting headings.
// A rollback would then delete the original chapters, so reject such an index.
void _validateBook(Object? book, String text) {
  bool validTime(Object? t) => t is int && t >= 0 && t < 8640000000000000;
  if (book is! Map ||
      book['chapters'] is! List ||
      (book['chapters'] as List).isEmpty ||
      book['volumes'] is! List ||
      (book.containsKey('outline') && book['outline'] is! String) ||
      !validTime(book['orderUpdatedAtMs'] ?? 0) ||
      !validTime(book['metadataUpdatedAtMs'] ?? 0)) {
    throw _invalidHistory;
  }
  final volumes = <String>{}, chapters = <String>{};
  var offset = 0;
  for (final group in ['volumes', 'chapters']) {
    final ids = group == 'volumes' ? volumes : chapters;
    for (final row in book[group] as List) {
      if (row is! Map ||
          row['title'] is! String ||
          row['id'] is! String ||
          (row['id'] as String).trim().isEmpty ||
          !ids.add(row['id'] as String) ||
          !validTime(row['updatedAtMs'] ?? 0)) {
        throw _invalidHistory;
      }
      if (group == 'volumes') continue;
      final length = row['length'];
      final volume = row['volumeId'] ?? '';
      if (length is! int ||
          length < 0 ||
          length > text.length - offset ||
          (volume != '' && !volumes.contains(volume)) ||
          [
            'summary',
            'memory',
            'authorsNote',
          ].any((key) => row.containsKey(key) && row[key] is! String)) {
        throw _invalidHistory;
      }
      offset += length;
      if (offset < text.length &&
          text.codeUnitAt(offset) >= 0xdc00 &&
          text.codeUnitAt(offset) <= 0xdfff) {
        throw _invalidHistory;
      }
    }
    final field = group == 'volumes' ? 'deletedVolumes' : 'deletedChapters';
    if (!book.containsKey(field)) continue;
    final removed = book[field];
    if (removed is! Map ||
        removed.entries.any(
          (e) =>
              e.key.toString().trim().isEmpty ||
              ids.contains(e.key) ||
              !validTime(e.value) ||
              e.value == 0,
        )) {
      throw _invalidHistory;
    }
  }
  if (offset != text.length) throw _invalidHistory;
}

String _content(Map<String, dynamic> fields) => jsonEncode(
  fields
    ..remove('createdAt')
    ..remove('createdAtMs')
    ..remove('updatedAt')
    ..remove('updatedAtMs'),
);

/// Revert to a local history entry as a new edit. This only produces a state
/// for the controller, without writing to disk, Drive or the current state.
AppPersistedState restoreDriveConfiguration(
  AppPersistedState current,
  String portableJson,
  StorageService storage,
) {
  final hasStories = _validateHistory(portableJson);
  final target = () {
    try {
      return storage.parseBackupJson(portableJson);
    } on TypeError {
      throw _invalidHistory;
    }
  }();

  // Use a single revision for the revert, even with clocks ahead of this
  // device. A category deletion must also outrank its previous snippets.
  var stamp = DateTime.now().millisecondsSinceEpoch;
  void observe(int? value) {
    if (value == null || value < stamp) return;
    if (value >= 8640000000000000) throw _invalidHistory;
    stamp = value + 1;
  }

  observe(current.generationDefaults.updatedAt);
  observe(current.workflow.updatedAt);
  observe(target.workflow.updatedAt);
  observe(target.generationDefaults.updatedAt);
  for (final dates in [
    current.deletedPresetIds,
    target.deletedPresetIds,
    current.deletedSnippetIds,
    target.deletedSnippetIds,
    current.deletedStoryIds,
    target.deletedStoryIds,
    current.deletedGalleryCollectionIds,
    target.deletedGalleryCollectionIds,
    current.deletedCategoryTimestamps,
    target.deletedCategoryTimestamps,
    current.categoryUpdatedAt,
    target.categoryUpdatedAt,
    current.galleryImageCollectionsUpdatedAt,
    target.galleryImageCollectionsUpdatedAt,
  ]) {
    dates.values.forEach(observe);
  }
  for (final items in [current.presets, target.presets]) {
    for (final item in items) {
      observe(item.updatedAt);
    }
  }
  for (final items in [current.snippets, target.snippets]) {
    for (final item in items) {
      observe(item.updatedAt);
    }
  }
  for (final items in [current.stories, target.stories]) {
    for (final item in items) {
      observe(item.updatedAtMs);
      observe(item.coverUpdatedAtMs);
      item.deletedIllustrations.values.forEach(observe);
      for (final image in item.illustrations) {
        observe(image.createdAtMs);
        observe(image.updatedAtMs);
      }
      final book = item.book;
      observe(book.orderUpdatedAtMs);
      observe(book.metadataUpdatedAtMs);
      book.deletedChapters.values.forEach(observe);
      book.deletedVolumes.values.forEach(observe);
      for (final chapter in book.chapters) {
        observe(chapter.updatedAtMs);
      }
      for (final volume in book.volumes) {
        observe(volume.updatedAtMs);
      }
    }
  }
  for (final items in [current.galleryCollections, target.galleryCollections]) {
    for (final item in items) {
      observe(item.updatedAtMs);
    }
  }

  ({List<T> items, Map<String, int> deleted}) restore<T extends Object>(
    List<T> before,
    List<T> wanted,
    Map<String, int> existingDeletes,
    Map<String, int> priorDeletes,
    String Function(T) key,
    Map<String, dynamic> Function(T) encode,
    T Function(T) changed,
  ) {
    final remaining = {for (final item in before) key(item): item};
    final deleted = Map.of(existingDeletes);
    for (final e in priorDeletes.entries) {
      if (e.value > (deleted[e.key] ?? 0)) deleted[e.key] = e.value;
    }
    final items = <T>[];
    for (final item in wanted) {
      final id = key(item);
      final old = remaining.remove(id);
      deleted.remove(id);
      if (old != null &&
          !existingDeletes.containsKey(id) &&
          _content(encode(old)) == _content(encode(item))) {
        items.add(old);
      } else {
        items.add(changed(item));
      }
    }
    for (final id in remaining.keys) {
      deleted[id] = stamp;
    }
    return (items: items, deleted: deleted);
  }

  final presets = restore(
    current.presets,
    target.presets,
    current.deletedPresetIds,
    target.deletedPresetIds,
    (p) => p.id,
    (p) => p.toJson(),
    (p) => p.copyWith(updatedAt: stamp),
  );
  final snippets = restore(
    current.snippets,
    target.snippets,
    current.deletedSnippetIds,
    target.deletedSnippetIds,
    (s) => s.id,
    (s) => s.toJson(),
    (s) => s.copyWith(updatedAt: stamp),
  );
  final previousStories = {
    for (final story in current.stories) story.id: story,
  };
  StoryDocument restoreStory(StoryDocument story) {
    final old = previousStories[story.id];
    final before = old?.book;
    final wanted = story.book;
    final chapters = restore<StoryChapter>(
      before?.chapters ?? const [],
      wanted.chapters,
      before?.deletedChapters ?? const {},
      wanted.deletedChapters,
      (item) => item.id,
      (item) => item.toJson(),
      (item) => item.copyWith(updatedAtMs: stamp),
    );
    final volumes = restore<StoryVolume>(
      before?.volumes ?? const [],
      wanted.volumes,
      before?.deletedVolumes ?? const {},
      wanted.deletedVolumes,
      (item) => item.id,
      (item) => item.toJson(),
      (item) => item.copyWith(updatedAtMs: stamp),
    );
    final localImages = {
      for (final i in old?.illustrations ?? const <StoryIllustration>[])
        i.id: i,
    };
    final images = restore<StoryIllustration>(
      old?.illustrations ?? const [],
      [
        for (final image in story.illustrations)
          completeDriveOriginal(image, localImages[image.id]),
      ],
      old?.deletedIllustrations ?? const {},
      story.deletedIllustrations,
      (image) => image.id,
      driveIllustrationFields,
      (image) {
        final existing = localImages[image.id];
        final match = existing != null && sameDriveOriginal(existing, image);
        return image.copyWith(
          updatedAtMs: stamp,
          imagePath: match ? existing.imagePath : '',
          cloudFileId: match && !image.isCloud
              ? existing.cloudFileId
              : image.cloudFileId,
        );
      },
    );
    final coverId = driveCoverId(story);
    final cover = images.items.where((e) => e.id == coverId).firstOrNull;
    final sameCover = old != null && driveCoverId(old) == coverId;
    final unchangedOrder =
        before != null &&
        jsonEncode(driveStoryOrder(before)) ==
            jsonEncode(driveStoryOrder(wanted));
    final unchangedMetadata =
        old != null &&
        jsonEncode(driveStoryMetadata(old)) ==
            jsonEncode(driveStoryMetadata(story));
    return story.copyWith(
      updatedAtMs: stamp,
      priorDeletionMs: max(
        story.priorDeletionMs,
        max(old?.priorDeletionMs ?? 0, current.deletedStoryIds[story.id] ?? 0),
      ),
      illustrations: images.items,
      deletedIllustrations: images.deleted,
      coverIllustrationId: cover?.id ?? '',
      coverImagePath: cover?.imagePath ?? (sameCover ? old.coverImagePath : ''),
      coverUpdatedAtMs: sameCover ? old.coverUpdatedAtMs : stamp,
      book: wanted.copyWith(
        chapters: chapters.items,
        volumes: volumes.items,
        deletedChapters: chapters.deleted,
        deletedVolumes: volumes.deleted,
        orderUpdatedAtMs: unchangedOrder ? before.orderUpdatedAtMs : stamp,
        metadataUpdatedAtMs: unchangedMetadata
            ? before!.metadataUpdatedAtMs
            : stamp,
      ),
    );
  }

  final stories = restore(
    current.stories,
    // Old desktop revisions that predate story support omitted this field.
    hasStories
        ? target.stories.map(driveRemoteStory).toList()
        : current.stories,
    current.deletedStoryIds,
    target.deletedStoryIds,
    (s) => s.id,
    driveStoryFields,
    restoreStory,
  );
  final albums = restore(
    current.galleryCollections,
    target.galleryCollections,
    current.deletedGalleryCollectionIds,
    target.deletedGalleryCollectionIds,
    (g) => g.id,
    (g) => g.toJson(),
    (g) => g.copyWith(updatedAtMs: stamp),
  );
  final categoryTimes = Map.of(current.categoryUpdatedAt);
  final beforeCategories = SnippetTreeHelper.allCategories(
    current.snippets,
    current.categories,
  );
  final fixedName = SnippetCategory.fixedNameFor(
    beforeCategories.followedBy(target.categories),
  );
  // Keep the existing category's settings when history predates it, while
  // restoring the individual snippets exactly as recorded.
  final wantedCategories = SnippetTreeHelper.allCategories(target.snippets, [
    ...target.categories,
    if (fixedName != null && !target.categories.any((c) => c.name == fixedName))
      ...beforeCategories.where((c) => c.name == fixedName),
  ]);
  if (SnippetCategory.fixedNameFor(wantedCategories) ==
      SnippetCategory.roleName) {
    wantedCategories.removeWhere((c) => c.isUnusedStarter(target.snippets));
  }
  final categories = restore(
    beforeCategories,
    wantedCategories,
    current.deletedCategoryTimestamps,
    target.deletedCategoryTimestamps,
    (c) => c.name,
    (c) => c.toJson(),
    (c) {
      categoryTimes[c.name] = stamp;
      return c;
    },
  );
  final names = categories.items.map((c) => c.name).toSet();
  categoryTimes.removeWhere((name, _) => !names.contains(name));
  final hidden = {...current.deletedCategoryNames, ...categories.deleted.keys}
    ..removeAll(names);

  // Normalize legacy local and mirrored paths before deciding whether a
  // membership changed. Empty memberships carry the removal to other devices.
  final previous = <String, Set<String>>{};
  final imageTimes = <String, int>{};
  for (final raw in {
    ...current.galleryImageCollections.keys,
    ...current.galleryImageCollectionsUpdatedAt.keys,
  }) {
    final key = SyncDedupHelper.normalizeGalleryImageKey(raw);
    if (key.isEmpty) continue;
    final time = current.galleryImageCollectionsUpdatedAt[raw] ?? 0;
    final existing = imageTimes[key] ?? 0;
    if (time < existing) continue;
    if (time > existing) {
      imageTimes[key] = time;
      previous.remove(key);
    }
    (previous[key] ??= {}).addAll(
      current.galleryImageCollections[raw] ?? const [],
    );
  }
  final albumIds = albums.items.map((a) => a.id).toSet();
  final images = <String, List<String>>{};
  for (final key in {
    ...previous.keys,
    ...target.galleryImageCollections.keys,
    ...target.galleryImageCollectionsUpdatedAt.keys,
  }) {
    final before = previous[key] ?? const <String>{};
    final wanted = (target.galleryImageCollections[key] ?? const <String>[])
        .where(albumIds.contains)
        .toSet();
    if (before.length != wanted.length || !before.containsAll(wanted)) {
      imageTimes[key] = stamp;
    } else if (target.galleryImageCollectionsUpdatedAt.containsKey(key)) {
      imageTimes[key] ??= target.galleryImageCollectionsUpdatedAt[key]!;
    }
    if (wanted.isNotEmpty || imageTimes.containsKey(key)) {
      images[key] = wanted.toList()..sort();
    }
  }

  return AppPersistedState(
    workflow:
        target.workflow.updatedAt == 0 ||
            _content(target.workflow.toJson()) ==
                _content(current.workflow.toJson())
        ? current.workflow
        : target.workflow.copyWith(updatedAt: stamp),
    generationDefaults:
        target.generationDefaults.updatedAt == 0 ||
            _content(target.generationDefaults.toJson()) ==
                _content(current.generationDefaults.toJson())
        ? current.generationDefaults
        : target.generationDefaults.withUpdatedAt(stamp),
    drive: current.drive,
    archive: current.archive,
    usageEvents: current.usageEvents,
    storyEvents: current.storyEvents,
    presets: presets.items,
    snippets: snippets.items,
    stories: stories.items,
    galleryCollections: albums.items,
    categories: categories.items,
    deletedPresetIds: presets.deleted,
    deletedSnippetIds: snippets.deleted,
    deletedStoryIds: stories.deleted,
    deletedGalleryCollectionIds: albums.deleted,
    deletedCategoryNames: hidden,
    deletedCategoryTimestamps: categories.deleted,
    categoryUpdatedAt: categoryTimes,
    galleryImageCollections: images,
    galleryImageCollectionsUpdatedAt: imageTimes,
  );
}
