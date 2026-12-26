import 'dart:convert';

import 'snippet_dedup.dart';
import 'snippet_tree.dart';
import 'storage_service.dart';

const _invalidHistory = FormatException('无效的 Drive 配置历史快照');

/// The general import parser deliberately accepts partial/legacy backups.
/// Restoring a revision interprets absence as deletion, so require a complete
/// desktop configuration and reject rows that the importer might silently skip.
void _validateHistory(String text) {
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
  _validateHistory(portableJson);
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
  final stories = restore(
    current.stories,
    target.stories,
    current.deletedStoryIds,
    target.deletedStoryIds,
    (s) => s.id,
    (s) => s.toJson(),
    (s) => s.copyWith(updatedAtMs: stamp),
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
  final categories = restore(
    SnippetTreeHelper.allCategories(current.snippets, current.categories),
    SnippetTreeHelper.allCategories(target.snippets, target.categories),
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
