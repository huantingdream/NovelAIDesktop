import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/account_models.dart';
import '../models/drive_models.dart';
import '../models/gallery_models.dart';
import '../models/prompt_models.dart';
import '../models/story_models.dart';
import 'snippet_dedup.dart';
import 'snippet_tree.dart';
import 'storage_service.dart';

/// Combine peer snapshots first, so a stale peer can never win merely by
/// being downloaded last. Honors `{ id, deleted: true, updatedAt }` tombstones
/// across peers, merges unified gallery image classifications by timestamp,
/// and collapses duplicate snippets / presets / albums deterministically so
/// repeated syncs converge cleanly without accumulation.
class DriveSyncPlan {
  final _presets = <String, Preset>{};
  final _snippets = <String, Snippet>{};
  final _categories = <String, SnippetCategory>{};
  final _events = <String, UsageEvent>{};
  final _stories = <String, StoryDocument>{};
  final _storyEvents = <String, StoryUsageEvent>{};
  final _galleryCollections = <String, GalleryCollection>{};
  final _galleryImageCollections = <String, List<String>>{};
  final _galleryImageCollectionsUpdatedAt = <String, int>{};

  final _deletedPresets = <String, int>{};
  final _deletedSnippets = <String, int>{};
  final _deletedStories = <String, int>{};
  final _deletedGalleryCollections = <String, int>{};
  final _deletedCategories = <String, int>{};
  final _categoryUpdatedAt = <String, int>{};

  static void _mergeTombstones(Map<String, int> target, Map<String, int> src) {
    for (final e in src.entries) {
      if (e.value > (target[e.key] ?? 0)) {
        target[e.key] = e.value;
      }
    }
  }

  DriveSyncPlan(StorageService storage, List<String> payloads) {
    for (final raw in payloads) {
      final ({
        List<Preset> presets,
        List<Snippet> snippets,
        List<SnippetCategory> categories,
        List<UsageEvent> events,
        List<StoryDocument> stories,
        List<StoryUsageEvent> storyEvents,
        List<GalleryCollection> galleryCollections,
        Map<String, List<String>> galleryImageCollections,
        Map<String, int> galleryImageCollectionsUpdatedAt,
        Map<String, int> deletedPresetIds,
        Map<String, int> deletedSnippetIds,
        Map<String, int> deletedStoryIds,
        Map<String, int> deletedGalleryCollectionIds,
        Map<String, int> deletedCategoryTimestamps,
        Map<String, int> categoryUpdatedAt,
        BackupImportSummary summary,
      })
      data;
      try {
        data = storage.parseBackupJson(raw);
      } catch (_) {
        continue;
      }

      _mergeTombstones(_deletedPresets, data.deletedPresetIds);
      _mergeTombstones(_deletedSnippets, data.deletedSnippetIds);
      _mergeTombstones(_deletedStories, data.deletedStoryIds);
      _mergeTombstones(
        _deletedGalleryCollections,
        data.deletedGalleryCollectionIds,
      );
      _mergeTombstones(_deletedCategories, data.deletedCategoryTimestamps);
      _mergeTombstones(_categoryUpdatedAt, data.categoryUpdatedAt);

      for (final p in data.presets) {
        if ((_presets[p.id]?.updatedAt ?? -1) < (p.updatedAt ?? 0)) {
          _presets[p.id] = p;
        }
      }
      for (final s in data.snippets) {
        if ((_snippets[s.id]?.updatedAt ?? -1) < (s.updatedAt ?? 0)) {
          _snippets[s.id] = s;
        }
      }
      for (final c in data.categories) {
        final incomingTs = data.categoryUpdatedAt[c.name] ?? 0;
        final existingTs = _categoryUpdatedAt[c.name] ?? 0;
        if (!_categories.containsKey(c.name)) {
          _categories[c.name] = c;
        } else if (incomingTs > 0 && existingTs > 0) {
          if (incomingTs >= existingTs) {
            _categories[c.name] = c;
          }
        } else if (incomingTs > 0 && existingTs == 0) {
          _categories[c.name] = c;
        } else {
          _categories[c.name] = _union(_categories[c.name]!, c);
        }
      }
      for (final e in data.events) {
        _events.putIfAbsent(e.id, () => e);
      }
      for (final st in data.stories) {
        if ((_stories[st.id]?.updatedAtMs ?? -1) < st.updatedAtMs) {
          _stories[st.id] = st;
        }
      }
      for (final se in data.storyEvents) {
        _storyEvents.putIfAbsent(se.id, () => se);
      }
      for (final gc in data.galleryCollections) {
        if ((_galleryCollections[gc.id]?.updatedAtMs ?? -1) < gc.updatedAtMs) {
          _galleryCollections[gc.id] = gc;
        }
      }

      final allImgKeys = <String>{
        ...data.galleryImageCollections.keys,
        ...data.galleryImageCollectionsUpdatedAt.keys,
      };
      for (final rawKey in allImgKeys) {
        final key = SyncDedupHelper.normalizeGalleryImageKey(rawKey);
        if (key.isEmpty) continue;
        final incomingTs = data.galleryImageCollectionsUpdatedAt[rawKey] ?? 0;
        final existingTs = _galleryImageCollectionsUpdatedAt[key] ?? 0;
        final incomingList =
            (data.galleryImageCollections[rawKey] ?? const []).toSet().toList()
              ..sort();

        if (incomingTs > 0 && existingTs > 0) {
          if (incomingTs >= existingTs) {
            _galleryImageCollections[key] = incomingList;
            _galleryImageCollectionsUpdatedAt[key] = incomingTs;
          }
        } else if (incomingTs > 0 && existingTs == 0) {
          _galleryImageCollections[key] = incomingList;
          _galleryImageCollectionsUpdatedAt[key] = incomingTs;
        } else if (incomingTs == 0 && existingTs == 0) {
          final merged = <String>{
            ...(_galleryImageCollections[key] ?? const []),
            ...incomingList,
          }.toList()..sort();
          if (merged.isNotEmpty) {
            _galleryImageCollections[key] = merged;
          }
        }
      }
    }

    // Drop remote items that a newer peer tombstone already deleted.
    _presets.removeWhere((id, p) {
      final delAt = _deletedPresets[id] ?? 0;
      return delAt > 0 && delAt >= (p.updatedAt ?? 0);
    });
    _snippets.removeWhere((id, s) {
      final delAt = _deletedSnippets[id] ?? 0;
      return delAt > 0 && delAt >= (s.updatedAt ?? 0);
    });
    _stories.removeWhere((id, s) {
      final delAt = _deletedStories[id] ?? 0;
      return delAt > 0 && delAt >= s.updatedAtMs;
    });
    _galleryCollections.removeWhere((id, gc) {
      final delAt = _deletedGalleryCollections[id] ?? 0;
      return delAt > 0 && delAt >= gc.updatedAtMs;
    });
    _categories.removeWhere((name, _) {
      final delAt = _deletedCategories[name] ?? 0;
      return delAt > 0 && delAt >= (_categoryUpdatedAt[name] ?? 0);
    });
  }

  static SnippetCategory _union(SnippetCategory a, SnippetCategory b) =>
      a.copyWith(subgroups: {...a.subgroups, ...b.subgroups}.toList());

  DriveResolution resolve(AppPersistedState local, DriveConflictPolicy policy) {
    final differences = <String, String>{};
    final changed = <String, int>{};

    ({List<T> items, Map<String, int> tombstones})
    combineWithTombstones<T extends Object>(
      String kind,
      List<T> items,
      Map<String, T> remote,
      Map<String, int> localDeleted,
      Map<String, int> remoteDeleted,
      String Function(T) key,
      Map<String, dynamic> Function(T) encode,
      T Function(T, T) merge, {
      int? Function(T)? time,
      T Function(T, int)? stamp,
    }) {
      final result = {for (final item in items) key(item): item};
      final mergedDeleted = <String, int>{...localDeleted};
      _mergeTombstones(mergedDeleted, remoteDeleted);

      // 1. Apply remote tombstones against local-only or older local items.
      if (policy != DriveConflictPolicy.local) {
        final toDeleteLocally = <String>[];
        for (final entry in result.entries) {
          final id = entry.key;
          final remoteDelAt = remoteDeleted[id] ?? 0;
          if (remoteDelAt <= 0) continue;
          final localUpdated = time?.call(entry.value) ?? 0;
          if (remoteDelAt >= localUpdated) {
            toDeleteLocally.add(id);
          } else {
            // Local edit is strictly newer than the remote tombstone.
            mergedDeleted.remove(id);
          }
        }
        for (final id in toDeleteLocally) {
          result.remove(id);
          changed[kind] = (changed[kind] ?? 0) + 1;
        }
      } else {
        for (final id in result.keys) {
          mergedDeleted.remove(id);
        }
      }

      // 2. Merge live remote records while honoring local tombstones.
      for (final entry in remote.entries) {
        final id = entry.key;
        final a = result[id];
        final b = entry.value;

        if (a == null) {
          final localDelAt = localDeleted[id] ?? 0;
          final remoteUpdated = time?.call(b) ?? 0;
          if (localDelAt > 0 &&
              localDelAt >= remoteUpdated &&
              policy != DriveConflictPolicy.remote) {
            // Local deleted this record more recently than remote's copy:
            // keep it deleted and retain tombstone so remote deletes it too!
            continue;
          }
          // Remote record is live & newer (or never deleted locally): accept it.
          mergedDeleted.remove(id);
          result[id] = b;
          changed[kind] = (changed[kind] ?? 0) + 1;
          continue;
        }

        // Present on both sides -> check for content conflict.
        mergedDeleted.remove(id);
        final left = encode(a)
          ..remove('createdAt')
          ..remove('updatedAt')
          ..remove('createdAtMs')
          ..remove('updatedAtMs');
        final right = encode(b)
          ..remove('createdAt')
          ..remove('updatedAt')
          ..remove('createdAtMs')
          ..remove('updatedAtMs');
        if (jsonEncode(left) == jsonEncode(right)) {
          result[id] = merge(a, b);
          continue;
        }
        differences['$kind/$id'] = jsonEncode([left, right]);
        var chosen = switch (policy) {
          DriveConflictPolicy.local => a,
          DriveConflictPolicy.remote => b,
          _ => merge(a, b),
        };
        // A manual override is a fresh edit. Other clients that rely on
        // updatedAt must also be able to pick the selected revision.
        if (time != null &&
            stamp != null &&
            policy != DriveConflictPolicy.ask) {
          final other = identical(chosen, a) ? b : a;
          final latest = time(other) ?? 0;
          if ((time(chosen) ?? 0) <= latest) {
            final now = DateTime.now().millisecondsSinceEpoch;
            chosen = stamp(chosen, now > latest ? now : latest + 1);
          }
        }
        if (jsonEncode(
              encode(chosen)
                ..remove('createdAt')
                ..remove('updatedAt')
                ..remove('createdAtMs')
                ..remove('updatedAtMs'),
            ) ==
            jsonEncode(left)) {
          result[id] = chosen;
          continue;
        }
        result[id] = chosen;
        changed[kind] = (changed[kind] ?? 0) + 1;
      }

      // Ensure no active item remains in the tombstone map.
      for (final id in result.keys) {
        mergedDeleted.remove(id);
      }

      return (
        items: result.values.toList(),
        tombstones: SyncDedupHelper.pruneTombstones(mergedDeleted),
      );
    }

    List<T> combineSimple<T extends Object>(
      String kind,
      List<T> items,
      Map<String, T> remote,
      String Function(T) key,
      Map<String, dynamic> Function(T) encode,
      T Function(T, T) merge,
    ) {
      return combineWithTombstones(
        kind,
        items,
        remote,
        const {},
        const {},
        key,
        encode,
        merge,
      ).items;
    }

    final config = local.drive;

    var presets = local.presets;
    var deletedPresets = Map<String, int>.from(local.deletedPresetIds);
    var snippets = local.snippets;
    var deletedSnippets = Map<String, int>.from(local.deletedSnippetIds);
    var categories = local.categories;
    var deletedCategories = Map<String, int>.from(
      local.deletedCategoryTimestamps,
    );
    var categoryUpdatedAt = Map<String, int>.from(local.categoryUpdatedAt);
    var stories = local.stories;
    var deletedStories = Map<String, int>.from(local.deletedStoryIds);
    var galleryCollections = local.galleryCollections;
    var deletedGalleryCollections = Map<String, int>.from(
      local.deletedGalleryCollectionIds,
    );
    var mergedGalleryMap = <String, List<String>>{};
    var mergedGalleryTs = <String, int>{};
    for (final e in local.galleryImageCollections.entries) {
      final norm = SyncDedupHelper.normalizeGalleryImageKey(e.key);
      if (norm.isEmpty) continue;
      mergedGalleryMap[norm] = e.value.toSet().toList()..sort();
    }
    for (final e in local.galleryImageCollectionsUpdatedAt.entries) {
      final norm = SyncDedupHelper.normalizeGalleryImageKey(e.key);
      if (norm.isEmpty || e.value <= 0) continue;
      if (e.value > (mergedGalleryTs[norm] ?? 0)) {
        mergedGalleryTs[norm] = e.value;
      }
    }

    var deduplicatedCount = 0;

    if (config.syncConfig) {
      final presetRes = combineWithTombstones(
        'preset',
        local.presets,
        _presets,
        local.deletedPresetIds,
        _deletedPresets,
        (p) => p.id,
        (p) => p.toJson(),
        (a, b) => (b.updatedAt ?? 0) > (a.updatedAt ?? 0) ? b : a,
        time: (p) => p.updatedAt,
        stamp: (p, t) => p.copyWith(updatedAt: t),
      );
      final dedupedPresets = SyncDedupHelper.deduplicatePresets(
        presetRes.items,
        existingDeletedIds: presetRes.tombstones,
      );
      presets = dedupedPresets.presets;
      deletedPresets = dedupedPresets.deletedIds;
      deduplicatedCount += dedupedPresets.removedCount;

      final snippetRes = combineWithTombstones(
        'snippet',
        local.snippets,
        _snippets,
        local.deletedSnippetIds,
        _deletedSnippets,
        (s) => s.id,
        (s) => s.toJson(),
        (a, b) => (b.updatedAt ?? 0) > (a.updatedAt ?? 0) ? b : a,
        time: (s) => s.updatedAt,
        stamp: (s, t) => s.copyWith(updatedAt: t),
      );
      final dedupedSnippets = SyncDedupHelper.deduplicateSnippets(
        snippetRes.items,
        existingDeletedIds: snippetRes.tombstones,
      );
      snippets = dedupedSnippets.snippets;
      deletedSnippets = dedupedSnippets.deletedIds;
      deduplicatedCount += dedupedSnippets.removedCount;

      _mergeTombstones(deletedCategories, _deletedCategories);
      _mergeTombstones(categoryUpdatedAt, _categoryUpdatedAt);

      categories = combineSimple(
        'category',
        local.categories,
        _categories,
        (c) => c.name,
        (c) {
          final json = c.toJson();
          final subs =
              (json['subgroups'] as List<dynamic>? ?? const [])
                  .map((e) => e.toString())
                  .toSet()
                  .toList()
                ..sort();
          json['subgroups'] = subs;
          return json;
        },
        (a, b) {
          final localTs = local.categoryUpdatedAt[a.name] ?? 0;
          final remoteTs = _categoryUpdatedAt[b.name] ?? 0;
          if (localTs > 0 && remoteTs > 0 && localTs != remoteTs) {
            return remoteTs > localTs ? b : a;
          }
          if (remoteTs > 0 && localTs == 0) return b;
          if (localTs > 0 && remoteTs == 0) return a;
          return _union(a, b);
        },
      );

      // Apply timestamped category tombstones across devices so deleted or
      // renamed categories stay deleted on every peer without resurrecting.
      final activeCategoryTombstones = <String, int>{};
      for (final entry in deletedCategories.entries) {
        final name = entry.key;
        final delAt = entry.value;
        if (delAt <= 0) continue;
        final isLocalDel = (local.deletedCategoryTimestamps[name] ?? 0) > 0;
        final isRemoteDel = (_deletedCategories[name] ?? 0) > 0;
        if (policy == DriveConflictPolicy.local && !isLocalDel) continue;
        if (policy == DriveConflictPolicy.remote && !isRemoteDel) continue;
        final latestCatTs = categoryUpdatedAt[name] ?? 0;
        if (delAt >= latestCatTs) {
          activeCategoryTombstones[name] = delAt;
        }
      }

      if (activeCategoryTombstones.isNotEmpty) {
        final revivedByNewerSnippet = <String>{};
        snippets = snippets.map((s) {
          final cat = s.category.trim();
          final delAt = activeCategoryTombstones[cat];
          if (delAt == null) return s;
          final sUpdated = s.updatedAt ?? 0;
          if (sUpdated > delAt) {
            revivedByNewerSnippet.add(cat);
            return s;
          }
          return s.copyWith(category: '', clearSubgroup: true);
        }).toList();
        for (final revived in revivedByNewerSnippet) {
          activeCategoryTombstones.remove(revived);
          deletedCategories.remove(revived);
        }
        categories.removeWhere(
          (c) => activeCategoryTombstones.containsKey(c.name.trim()),
        );
        for (final name in activeCategoryTombstones.keys) {
          categoryUpdatedAt.remove(name);
        }
      }

      // Legacy device-local fallback for untimestamped deletedCategoryNames.
      if (policy != DriveConflictPolicy.remote &&
          local.deletedCategoryNames.isNotEmpty) {
        final inUse = snippets.map((s) => s.category.trim()).toSet();
        categories.removeWhere(
          (c) =>
              local.deletedCategoryNames.contains(c.name) &&
              !inUse.contains(c.name),
        );
      }
      // Clear stale tombstones for categories that genuinely survived.
      final survivingCatNames = categories.map((c) => c.name.trim()).toSet();
      for (final name in survivingCatNames) {
        deletedCategories.remove(name);
      }
      deletedCategories = SyncDedupHelper.pruneTombstones(deletedCategories);

      final storyRes = combineWithTombstones(
        'story',
        local.stories,
        _stories,
        local.deletedStoryIds,
        _deletedStories,
        (s) => s.id,
        (s) => s.toJson(),
        (a, b) => b.updatedAtMs > a.updatedAtMs ? b : a,
        time: (s) => s.updatedAtMs,
        stamp: (s, t) => s.copyWith(updatedAtMs: t),
      );
      stories = storyRes.items
        ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
      deletedStories = storyRes.tombstones;

      final gcRes = combineWithTombstones(
        'galleryCollection',
        local.galleryCollections,
        _galleryCollections,
        local.deletedGalleryCollectionIds,
        _deletedGalleryCollections,
        (g) => g.id,
        (g) => g.toJson(),
        (a, b) => b.updatedAtMs > a.updatedAtMs ? b : a,
        time: (g) => g.updatedAtMs,
        stamp: (g, t) => g.copyWith(updatedAtMs: t),
      );

      // Merge unified gallery image classifications using per-key timestamps
      // (so both adding and removing albums sync cleanly across devices and
      // across local/Drive views).
      final allImgKeys = <String>{
        ...mergedGalleryMap.keys,
        ...mergedGalleryTs.keys,
        ..._galleryImageCollections.keys,
        ..._galleryImageCollectionsUpdatedAt.keys,
      };
      for (final key in allImgKeys) {
        final localList = mergedGalleryMap[key] ?? const <String>[];
        final remoteList = _galleryImageCollections[key] ?? const <String>[];
        final localTs = mergedGalleryTs[key] ?? 0;
        final remoteTs = _galleryImageCollectionsUpdatedAt[key] ?? 0;

        if (localTs > 0 && remoteTs > 0) {
          if (remoteTs > localTs) {
            mergedGalleryMap[key] = List<String>.from(remoteList);
            mergedGalleryTs[key] = remoteTs;
          } else if (localTs == remoteTs) {
            mergedGalleryMap[key] = <String>{
              ...localList,
              ...remoteList,
            }.toList()..sort();
          }
        } else if (remoteTs > 0 && localTs == 0) {
          mergedGalleryMap[key] = List<String>.from(remoteList);
          mergedGalleryTs[key] = remoteTs;
        } else if (localTs == 0 && remoteTs == 0) {
          mergedGalleryMap[key] = <String>{...localList, ...remoteList}.toList()
            ..sort();
        }
      }

      final dedupedGc = SyncDedupHelper.deduplicateGalleryCollections(
        gcRes.items,
        imageCollections: mergedGalleryMap,
        existingDeletedIds: gcRes.tombstones,
      );
      galleryCollections = dedupedGc.collections;
      deletedGalleryCollections = dedupedGc.deletedIds;
      deduplicatedCount += dedupedGc.removedCount;
      mergedGalleryMap = {};
      for (final e in dedupedGc.imageCollections.entries) {
        if (e.value.isNotEmpty || (mergedGalleryTs[e.key] ?? 0) > 0) {
          mergedGalleryMap[e.key] = e.value;
        }
      }
    }

    final events = config.syncStats
        ? (combineSimple(
            'usage',
            local.usageEvents,
            _events,
            (e) => e.id,
            (e) => e.toJson(),
            (a, b) => a,
          )..sort((a, b) => b.timestampMs.compareTo(a.timestampMs)))
        : local.usageEvents;
    final storyEvents = config.syncStats
        ? (combineSimple(
            'storyUsage',
            local.storyEvents,
            _storyEvents,
            (e) => e.id,
            (e) => e.toJson(),
            (a, b) => a,
          )..sort((a, b) => b.timestampMs.compareTo(a.timestampMs)))
        : local.storyEvents;

    final keys = differences.keys.toList()..sort();
    return DriveResolution(
      state: AppPersistedState(
        drive: config,
        archive: local.archive,
        presets: presets,
        snippets: snippets,
        categories: config.syncConfig
            ? SnippetTreeHelper.allCategories(snippets, categories)
            : categories,
        deletedCategoryNames: local.deletedCategoryNames,
        deletedCategoryTimestamps: deletedCategories,
        categoryUpdatedAt: categoryUpdatedAt,
        deletedSnippetIds: deletedSnippets,
        deletedPresetIds: deletedPresets,
        deletedStoryIds: deletedStories,
        deletedGalleryCollectionIds: deletedGalleryCollections,
        usageEvents: events,
        stories: stories,
        storyEvents: storyEvents,
        galleryCollections: galleryCollections,
        galleryImageCollections: mergedGalleryMap,
        galleryImageCollectionsUpdatedAt: mergedGalleryTs,
      ),
      conflicts: keys.length,
      // Remember only a digest of the unresolved pairs, never prompt text.
      fingerprint: keys.isEmpty
          ? ''
          : sha256
                .convert(
                  utf8.encode(
                    jsonEncode({for (final key in keys) key: differences[key]}),
                  ),
                )
                .toString(),
      presets: changed['preset'] ?? 0,
      snippets: changed['snippet'] ?? 0,
      events: changed['usage'] ?? 0,
      stories: changed['story'] ?? 0,
      galleryCollections: changed['galleryCollection'] ?? 0,
      deduplicatedCount: deduplicatedCount,
    );
  }
}

class DriveResolution {
  const DriveResolution({
    required this.state,
    required this.conflicts,
    required this.fingerprint,
    required this.presets,
    required this.snippets,
    required this.events,
    this.stories = 0,
    this.galleryCollections = 0,
    this.deduplicatedCount = 0,
  });
  final AppPersistedState state;
  final int conflicts;
  final String fingerprint;
  final int presets;
  final int snippets;
  final int events;
  final int stories;
  final int galleryCollections;
  final int deduplicatedCount;
}
