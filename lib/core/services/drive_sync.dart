import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../models/account_models.dart';
import '../models/drive_models.dart';
import '../models/gallery_models.dart';
import '../models/generation_defaults.dart';
import '../models/workflow_preferences.dart';
import '../models/prompt_models.dart';
import '../models/story_models.dart';
import 'drive_story_fields.dart';
import 'snippet_dedup.dart';
import 'snippet_tree.dart';
import 'storage_service.dart';

part 'drive_book_sync.dart';

/// Combine peer snapshots first, so a stale peer can never win merely by
/// being downloaded last. Honors `{ id, deleted: true, updatedAt }` tombstones
/// across peers, merges unified gallery image classifications by timestamp,
/// and collapses duplicate snippets / presets / albums deterministically so
/// repeated syncs converge cleanly without accumulation.
class DriveSyncPlan {
  var _defaults = const GenerationDefaults();
  var _workflow = const WorkflowPreferences();
  final Map<String, String> _baseline;
  final _presets = <String, Preset>{};
  final _snippets = <String, Snippet>{};
  final _categories = <String, SnippetCategory>{};
  final _remoteSnippetCategoryNames = <String>{};
  final _events = <String, UsageEvent>{};
  final _stories = <String, StoryDocument>{};
  final _retiredRows = <String, _RetiredBookRows>{};
  final _multipleEditions = <String, List<StoryDocument>>{};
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

  DriveSyncPlan(
    StorageService storage,
    List<String> payloads, {
    this._baseline = const {},
    bool strict = false,
  }) {
    final storyPeers = <String, List<StoryDocument>>{};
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
        GenerationDefaults generationDefaults,
        WorkflowPreferences workflow,
        BackupImportSummary summary,
      })
      data;
      try {
        data = storage.parseBackupJson(raw);
      } catch (_) {
        if (strict) throw const FormatException('无法读取同步快照');
        continue;
      }

      _defaults = _latestDefaults(_defaults, data.generationDefaults);
      _workflow = WorkflowPreferences.latest(_workflow, data.workflow);
      _mergeTombstones(_deletedPresets, data.deletedPresetIds);
      _mergeTombstones(_deletedSnippets, data.deletedSnippetIds);
      _mergeTombstones(_deletedStories, data.deletedStoryIds);
      _mergeTombstones(
        _deletedGalleryCollections,
        data.deletedGalleryCollectionIds,
      );
      _mergeTombstones(_deletedCategories, data.deletedCategoryTimestamps);

      for (final p in data.presets) {
        if ((_presets[p.id]?.updatedAt ?? -1) < (p.updatedAt ?? 0)) {
          _presets[p.id] = p;
        }
      }
      for (final s in data.snippets) {
        final rawCat = s.category.trim();
        if (rawCat.isNotEmpty) _remoteSnippetCategoryNames.add(rawCat);
        if ((_snippets[s.id]?.updatedAt ?? -1) < (s.updatedAt ?? 0)) {
          _snippets[s.id] = s;
        }
      }
      for (final c in data.categories) {
        final name = c.name.trim();
        if (name.isEmpty) continue;
        final normalized = c.name == name ? c : c.copyWith(name: name);
        final incomingTs = data.categoryUpdatedAt[name] ?? 0;
        final existingTs = _categoryUpdatedAt[name] ?? 0;
        if (!_categories.containsKey(name) || incomingTs > existingTs) {
          _categories[name] = normalized;
          if (incomingTs > 0) _categoryUpdatedAt[name] = incomingTs;
        } else if (incomingTs == existingTs) {
          _categories[name] = _union(_categories[name]!, normalized);
        }
      }
      for (final e in data.events) {
        _events.putIfAbsent(e.id, () => e);
      }
      for (final st in data.stories) {
        if (st.priorDeletionMs > (_deletedStories[st.id] ?? 0)) {
          _deletedStories[st.id] = st.priorDeletionMs;
        }
        (storyPeers[st.id] ??= []).add(driveRemoteStory(st));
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
    for (final MapEntry(:key, :value) in storyPeers.entries) {
      final deleted = _deletedStories[key];
      if (deleted != null) {
        value.removeWhere((s) {
          if (s.updatedAtMs > deleted) return false;
          (_retiredRows[key] ??= _RetiredBookRows()).add(s);
          return true;
        });
      }
      if (value.length > 1) _multipleEditions[key] = value;
      if (value.isNotEmpty) _stories[key] = _BookMerge.aggregate(value);
    }
    _galleryCollections.removeWhere((id, gc) {
      final delAt = _deletedGalleryCollections[id] ?? 0;
      return delAt > 0 && delAt >= gc.updatedAtMs;
    });
    // Retain the peer's character metadata until we know the local library.
    final peerFixedName = SnippetCategory.fixedNameFor(_categories.values);
    _categories.removeWhere((name, _) {
      if (name == peerFixedName) return false;
      final delAt = _deletedCategories[name] ?? 0;
      return delAt > 0 && delAt >= (_categoryUpdatedAt[name] ?? 0);
    });
  }

  static SnippetCategory _union(SnippetCategory a, SnippetCategory b) =>
      a.copyWith(subgroups: {...a.subgroups, ...b.subgroups}.toList());

  static Map<String, dynamic> _categoryContent(SnippetCategory category) => {
    ...category.toJson(),
    'subgroups': category.subgroups.toSet().toList()..sort(),
  };

  static Map<String, dynamic> _fields(Map<String, dynamic> json) => json
    ..remove('createdAt')
    ..remove('updatedAt')
    ..remove('createdAtMs')
    ..remove('updatedAtMs');

  static String _content(Map<String, dynamic> json) =>
      jsonEncode(_fields(json));

  static GenerationDefaults _latestDefaults(
    GenerationDefaults a,
    GenerationDefaults b,
  ) {
    if (a.updatedAt == b.updatedAt) {
      return jsonEncode(a.toJson()).compareTo(jsonEncode(b.toJson())) >= 0
          ? a
          : b;
    }
    return a.updatedAt > b.updatedAt ? a : b;
  }

  static String _digest(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  static int _nextRevisionAfter(int time) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return now > time ? now : time + 1;
  }

  // Related properties must travel together. Taking a category from one
  // device and a subgroup from another would manufacture a new assignment.
  static const _snippetSections = {
    'name': ['name'],
    'text': ['content'],
    'placement': ['category', 'subgroup'],
    'branch': [
      'target',
      'parentId',
      'branchGroup',
      'branchDefault',
      'branchModes',
    ],
    'order': ['pinned', 'sortOrder'],
  };

  static String _section(Map<String, dynamic> json, List<String> fields) =>
      jsonEncode([for (final key in fields) json[key]]);

  Snippet? _mergeSnippetFields(Snippet a, Snippet b) {
    final local = a.toJson();
    final peer = b.toJson();
    final merged = Map.of(local);
    for (final group in _snippetSections.entries) {
      final left = _section(local, group.value);
      final right = _section(peer, group.value);
      if (left == right) continue;
      final base = _baseline['section/${group.key}/${a.id}'];
      if (base == null) return null;
      if (_digest(right) == base) continue;
      if (_digest(left) != base) return null;
      for (final field in group.value) {
        if (peer.containsKey(field)) {
          merged[field] = peer[field];
        } else {
          merged.remove(field);
        }
      }
    }
    final latest = (a.updatedAt ?? 0) > (b.updatedAt ?? 0) ? a : b;
    merged['updatedAt'] = _nextRevisionAfter(latest.updatedAt ?? 0);
    return Snippet.fromJson(merged);
  }

  /// Save only after a successful upload. An offline device can keep returning
  /// its old copy across multiple local edits. Remember that exact peer version
  /// until it catches up, without storing a second copy of the user's data.
  Map<String, String> syncedRevisionDigests(AppPersistedState state) {
    final output = <String, String>{};
    void remember(
      String key,
      Map<String, dynamic> local,
      Map<String, dynamic>? peer, {
      int? peerTime,
      int? deletedAt,
    }) {
      final value = _content(local);
      output[key] = _digest(value);
      if (peer == null) {
        if (deletedAt != null) output['peer/$key'] = _digest('$deletedAt/null');
        return;
      }
      final time = peerTime ?? peer['updatedAt'] ?? peer['updatedAtMs'] ?? 0;
      final remote = _content(peer);
      if (remote != value) {
        output['peer/$key'] = _digest('$time/$remote');
      }
    }

    if (state.drive.syncConfig && state.workflow.updatedAt > 0) {
      remember(
        'workflow/controls',
        state.workflow.toJson(),
        _workflow.updatedAt > 0 ? _workflow.toJson() : null,
      );
    }
    if (state.drive.syncConfig && state.generationDefaults.updatedAt > 0) {
      remember(
        'settings/generationDefaults',
        state.generationDefaults.toJson(),
        _defaults.updatedAt > 0 ? _defaults.toJson() : null,
      );
    }
    for (final p in state.presets) {
      remember(
        'preset/${p.id}',
        p.toJson(),
        _presets[p.id]?.toJson(),
        deletedAt: _deletedPresets[p.id],
      );
    }
    for (final s in state.snippets) {
      final fields = s.toJson();
      for (final group in _snippetSections.entries) {
        output['section/${group.key}/${s.id}'] = _digest(
          _section(fields, group.value),
        );
      }
      remember(
        'snippet/${s.id}',
        s.toJson(),
        _snippets[s.id]?.toJson(),
        deletedAt: _deletedSnippets[s.id],
      );
    }
    if (state.drive.syncConfig) {
      for (final s in state.stories) {
        final peer = _stories[s.id];
        remember(
          'story/${s.id}',
          driveStoryFields(s),
          peer == null ? null : driveStoryFields(peer),
          peerTime: peer?.updatedAtMs,
          deletedAt: _deletedStories[s.id],
        );
        _BookMerge.remember(output, s, peer);
      }
    }
    for (final g in state.galleryCollections) {
      remember(
        'galleryCollection/${g.id}',
        g.toJson(),
        _galleryCollections[g.id]?.toJson(),
        deletedAt: _deletedGalleryCollections[g.id],
      );
    }
    for (final c in state.categories) {
      final peer = _categories[c.name];
      remember(
        'category/${c.name}',
        _categoryContent(c),
        peer == null ? null : _categoryContent(peer),
        peerTime: _categoryUpdatedAt[c.name],
        deletedAt: _deletedCategories[c.name],
      );
    }
    for (final event in state.usageEvents) {
      if (_events.containsKey(event.id)) {
        remember(
          'usage/${event.id}',
          event.toJson(),
          _events[event.id]!.toJson(),
        );
      }
    }
    for (final event in state.storyEvents) {
      if (_storyEvents.containsKey(event.id)) {
        remember(
          'storyUsage/${event.id}',
          event.toJson(),
          _storyEvents[event.id]!.toJson(),
        );
      }
    }
    return output;
  }

  /// Set [conflictsOnly] for an answer to the ask dialog. A fixed local or
  /// remote preference instead applies to every difference as before.
  DriveResolution resolve(
    AppPersistedState local,
    DriveConflictPolicy policy, {
    bool conflictsOnly = false,
    Map<String, DriveConflictPolicy> choices = const {},
  }) {
    final differences = <String, String>{};
    final details = <String, DriveConflict>{};
    final changed = <String, int>{};
    final revisions = local.drive.syncConfig
        ? _BookMerge.upgradeBaseline(_baseline, local.stories, _stories.values)
        : _baseline;
    final useBaseline =
        conflictsOnly ||
        policy == DriveConflictPolicy.ask ||
        policy == DriveConflictPolicy.merge;

    bool unchangedPeer(String revision, String content, int time) {
      final prior = revisions['peer/$revision'];
      return (prior != null && _digest('$time/$content') == prior) ||
          (content != 'null' && _digest(content) == revisions[revision]);
    }

    DriveConflictPolicy registerConflict(
      String kind,
      String id,
      Map<String, dynamic>? left,
      Map<String, dynamic>? right, {
      String? label,
    }) {
      final key = '$kind/$id';
      final name =
          (label ??
                  left?['name'] ??
                  left?['title'] ??
                  right?['name'] ??
                  right?['title'] ??
                  id)
              .toString()
              .trim();
      differences[key] = jsonEncode([left, right]);
      details[key] = DriveConflict(
        key: key,
        kind: kind,
        name: name.isEmpty ? id : name,
        local: left,
        remote: right,
      );
      return choices[key] ?? policy;
    }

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
      T Function(T, T)? mergeParts,
    }) {
      final result = <String, T>{};
      final mergedDeleted = SyncDedupHelper.pruneTombstones(localDeleted);
      for (final item in items) {
        final id = key(item);
        final deletedAt = mergedDeleted[id];
        if (deletedAt == null || (time?.call(item) ?? 0) > deletedAt) {
          result[id] = item;
        }
      }
      _mergeTombstones(mergedDeleted, remoteDeleted);

      // A deletion is a change only when the peer actually published a
      // tombstone. Missing records in a partial snapshot are never deletions.
      void resolveDeletion(
        String id,
        T item,
        int deletedAt, {
        required bool deletedLocally,
      }) {
        final revision = '$kind/$id';
        final previous = revisions[revision];
        final updatedAt = time?.call(item) ?? 0;
        var remove = deletedAt >= updatedAt;
        var decision =
            choices[revision] ??
            (conflictsOnly ? DriveConflictPolicy.merge : policy);
        if (previous != null) {
          final live = _fields(encode(item));
          final content = jsonEncode(live);
          final peer = deletedLocally
              ? '$updatedAt/$content'
              : '$deletedAt/null';
          if (revisions['peer/$revision'] == _digest(peer)) {
            // A rejected peer can keep returning its exact version. A
            // later restore of the same content has a different clock.
            remove = deletedLocally;
          } else if (_digest(content) != previous) {
            decision = registerConflict(
              kind,
              id,
              deletedLocally ? null : live,
              deletedLocally ? live : null,
            );
          }
        }

        // On a first sync with automatic merge, a newer live edit survives an
        // older deletion. Explicit full-side Keep Local / Use Remote always
        // honors the user's chosen side and bumps timestamps so peers converge.
        final explicitChoice =
            decision == DriveConflictPolicy.local ||
            decision == DriveConflictPolicy.remote;
        if (decision == DriveConflictPolicy.local) {
          remove = deletedLocally;
        } else if (decision == DriveConflictPolicy.remote) {
          remove = !deletedLocally;
        }
        if (remove) {
          result.remove(id);
          if (deletedAt < updatedAt) {
            mergedDeleted[id] = _nextRevisionAfter(updatedAt);
          }
        } else {
          mergedDeleted.remove(id);
          result[id] =
              (previous != null || explicitChoice) &&
                  stamp != null &&
                  updatedAt <= deletedAt
              ? stamp(item, _nextRevisionAfter(deletedAt))
              : item;
        }
        if (remove != deletedLocally) {
          changed[kind] = (changed[kind] ?? 0) + 1;
        }
      }

      for (final entry in remoteDeleted.entries) {
        final id = entry.key;
        final item = result[id];
        if (item == null || entry.value <= 0) continue;
        if (remote.containsKey(id)) {
          // A deleted and then recreated book starts a new set of rows.
          // Never merge unchanged chapters from before the whole-book
          // deletion into it. A concurrent edit still gets a live comparison.
          final base = revisions['$kind/$id'];
          if ((time?.call(item) ?? 0) > entry.value ||
              (base != null && _digest(_content(encode(item))) != base)) {
            continue;
          }
        }
        resolveDeletion(id, item, entry.value, deletedLocally: false);
      }

      // 2. Merge live remote records while honoring local tombstones.
      for (final entry in remote.entries) {
        final id = entry.key;
        final a = result[id];
        final b = entry.value;

        if (a == null) {
          final localDelAt = localDeleted[id] ?? 0;
          if (localDelAt > 0) {
            resolveDeletion(id, b, localDelAt, deletedLocally: true);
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
        if (mergeParts != null) {
          final combined = mergeParts(a, b);
          if (_content(encode(combined)) != _content(encode(a))) {
            changed[kind] = (changed[kind] ?? 0) + 1;
          }
          result[id] = combined;
          continue;
        }
        final localFields = _fields(encode(a));
        final remoteFields = _fields(encode(b));
        final left = jsonEncode(localFields);
        final right = jsonEncode(remoteFields);
        if (left == right) {
          result[id] = merge(a, b);
          continue;
        }
        final revision = '$kind/$id';
        final previous = useBaseline ? _baseline[revision] : null;
        T? automatic;
        if (previous != null) {
          final localTime =
              time?.call(a) ??
              (kind == 'category' ? local.categoryUpdatedAt[id] : null) ??
              0;
          final remoteTime =
              time?.call(b) ??
              (kind == 'category' ? _categoryUpdatedAt[id] : null) ??
              0;
          if (unchangedPeer(revision, right, remoteTime)) {
            automatic = a;
          } else if (_digest(left) == previous) {
            // A peer snapshot older than our last published revision
            // must not undo it. Equal timestamps can occur on older clients.
            automatic = remoteTime < localTime ? a : b;
          } else if (a is Snippet && b is Snippet) {
            automatic = _mergeSnippetFields(a, b) as T?;
          } else if (a is SnippetCategory &&
              b is SnippetCategory &&
              a.target == b.target &&
              a.singleCharacter == b.singleCharacter &&
              a.selectionMode == b.selectionMode &&
              a.dedicatedCharacterSlot == b.dedicatedCharacterSlot) {
            // Different new subgroups can be combined when the intersection
            // exactly matches the last shared version. Never infer a removal.
            final shared = a.copyWith(
              subgroups: a.subgroups
                  .toSet()
                  .intersection(b.subgroups.toSet())
                  .toList(),
            );
            if (_digest(jsonEncode(_categoryContent(shared))) == previous) {
              automatic = _union(a, b) as T;
            }
          }
        }
        final decision = automatic == null
            ? registerConflict(kind, id, localFields, remoteFields)
            : policy;
        var chosen =
            automatic ??
            switch (decision) {
              DriveConflictPolicy.local => a,
              DriveConflictPolicy.remote => b,
              _ => merge(a, b),
            };
        // Publish the chosen edit with a newer timestamp when needed so
        // clients that only compare timestamps also pick that revision.
        if (time != null &&
            stamp != null &&
            (automatic != null || decision != DriveConflictPolicy.ask)) {
          final other = identical(chosen, a) ? b : a;
          final latest = time(other) ?? 0;
          if ((time(chosen) ?? 0) <= latest) {
            chosen = stamp(chosen, _nextRevisionAfter(latest));
          }
        }
        if (identical(chosen, a) || _content(encode(chosen)) == left) {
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

      return (items: result.values.toList(), tombstones: mergedDeleted);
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
    var defaults = local.generationDefaults;
    var workflow = local.workflow;
    var deletedPresets = Map<String, int>.from(local.deletedPresetIds);
    var snippets = local.snippets;
    var deletedSnippets = Map<String, int>.from(local.deletedSnippetIds);
    var categories = local.categories;
    final hiddenCategoryNames = Set.of(local.deletedCategoryNames);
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
      if (_workflow.updatedAt > 0) {
        workflow = combineWithTombstones<WorkflowPreferences>(
          'workflow',
          [if (workflow.updatedAt > 0) workflow],
          {'controls': _workflow},
          const {},
          const {},
          (_) => 'controls',
          (p) => p.toJson(),
          WorkflowPreferences.latest,
          time: (p) => p.updatedAt,
          stamp: (p, t) => p.copyWith(updatedAt: t),
        ).items.single;
      }
      if (_defaults.updatedAt > 0) {
        defaults = combineWithTombstones<GenerationDefaults>(
          'settings',
          [if (defaults.updatedAt > 0) defaults],
          {'generationDefaults': _defaults},
          const {},
          const {},
          (_) => 'generationDefaults',
          (d) => d.toJson(),
          _latestDefaults,
          time: (d) => d.updatedAt,
          stamp: (d, t) => d.withUpdatedAt(t),
        ).items.single;
      }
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

      // Legacy snapshots may have only snippets, or a category deletion
      // that would otherwise detach those snippets from their subgroups.
      final fixedName = SnippetCategory.fixedNameFor(
        SnippetTreeHelper.allCategories(snippets, [
          ...local.categories,
          ..._categories.values,
        ]),
      );
      deletedCategories.remove(fixedName);
      final localByName = <String, SnippetCategory>{};
      for (final c in local.categories) {
        final name = c.name.trim();
        final removed = local.deletedCategoryTimestamps[name] ?? 0;
        if (name.isEmpty ||
            (name != fixedName &&
                removed > 0 &&
                removed >= (local.categoryUpdatedAt[name] ?? 0))) {
          continue;
        }
        localByName[name] = c.name == name ? c : c.copyWith(name: name);
      }
      final localRoots = SnippetTreeHelper.buildTree(local.snippets).roots;
      final localNames = {
        ...localByName.keys,
        for (final s in localRoots) s.category.trim(),
      };

      categories = combineSimple(
        'category',
        localByName.values.toList(),
        _categories,
        (c) => c.name.trim(),
        _categoryContent,
        (a, b) {
          final name = a.name.trim();
          final localTs = local.categoryUpdatedAt[name] ?? 0;
          final remoteTs = _categoryUpdatedAt[name] ?? 0;
          if (localTs > 0 && remoteTs > 0 && localTs != remoteTs) {
            return remoteTs > localTs ? b : a;
          }
          if (remoteTs > 0 && localTs == 0) return b;
          if (localTs > 0 && remoteTs == 0) return a;
          return _union(a, b);
        },
      );

      // Keep category timestamps attached to the chosen version. A manual
      // decision against a newer peer must win on that peer's next merge.
      for (final c in categories) {
        final a = localByName[c.name];
        final b = _categories[c.name];
        if (a == null || b == null) continue;
        final left = _categoryContent(a);
        final right = _categoryContent(b);
        if (jsonEncode(left) == jsonEncode(right)) continue;
        final localTs = local.categoryUpdatedAt[c.name] ?? 0;
        final remoteTs = _categoryUpdatedAt[c.name] ?? 0;
        if ((identical(c, a) && localTs <= remoteTs) ||
            (identical(c, b) && remoteTs <= localTs) ||
            (!identical(c, a) && !identical(c, b))) {
          categoryUpdatedAt[c.name] = _nextRevisionAfter(
            categoryUpdatedAt[c.name] ?? 0,
          );
        }
      }

      // A category rename is a deletion of the old name. Keep that deletion
      // even when a stale device's clock is ahead and it still uses the name.
      final keepLocal = !conflictsOnly && policy == DriveConflictPolicy.local;
      final useRemote = policy == DriveConflictPolicy.remote;
      final rejectedAssignments = <String>{
        for (final s in _snippets.values)
          if (choices['snippet/${s.id}'] == DriveConflictPolicy.local)
            s.category.trim(),
      };
      final newest = Map.of(_categoryUpdatedAt);
      for (final s in _snippets.values.followedBy(snippets)) {
        final name = s.category.trim();
        if ((s.updatedAt ?? 0) > (newest[name] ?? 0)) {
          newest[name] = s.updatedAt!;
        }
      }
      final activeCategoryTombstones = <String, int>{};
      final restored = <String>{};
      for (final name in deletedCategories.keys.toList()) {
        var delAt = deletedCategories[name]!;
        if (delAt <= 0) continue;
        final a = localByName[name];
        final b = _categories[name];
        final revision = 'category/$name';
        final previous = _baseline[revision];
        final localDeletion =
            (local.deletedCategoryTimestamps[name] ?? 0) > 0 && a == null;
        final peerDeletion = (_deletedCategories[name] ?? 0) > 0 && b == null;
        final catTs = categoryUpdatedAt[name] ?? 0;
        var decision =
            choices[revision] ??
            (conflictsOnly ? DriveConflictPolicy.merge : policy);
        // A first-sync move has only a snippet conflict, since the old name
        // is already gone locally. Its explicit deletion belongs to that
        // decision as well. Otherwise it loses to the same peer on the next
        // unattended sync, even though the snippet itself stayed moved.
        if (localDeletion && rejectedAssignments.contains(name)) {
          decision = DriveConflictPolicy.local;
        }
        if (previous != null &&
            (localDeletion && b != null || peerDeletion && a != null)) {
          final left = a == null ? null : _categoryContent(a);
          final right = b == null ? null : _categoryContent(b);
          final peerTime = peerDeletion ? delAt : _categoryUpdatedAt[name] ?? 0;
          final peer = _digest('$peerTime/${jsonEncode(right)}');
          if (revisions['peer/$revision'] == peer) {
            if (useBaseline && !choices.containsKey(revision)) {
              decision = DriveConflictPolicy.local;
            }
          } else if (_digest(jsonEncode(left ?? right)) != previous) {
            decision = registerConflict('category', name, left, right);
          }
        }
        final preferLocal = decision == DriveConflictPolicy.local;
        final preferRemote = decision == DriveConflictPolicy.remote;
        if ((preferLocal && !localDeletion && localNames.contains(name)) ||
            (preferRemote && !peerDeletion && b != null)) {
          if (catTs <= delAt) {
            categoryUpdatedAt[name] = _nextRevisionAfter(delAt);
          }
          restored.add(name);
          continue;
        }
        final latest = newest[name] ?? 0;
        if ((preferLocal && localDeletion) || (preferRemote && peerDeletion)) {
          final conflictingTime = latest > catTs ? latest : catTs;
          if (conflictingTime >= delAt) {
            delAt = _nextRevisionAfter(conflictingTime);
            deletedCategories[name] = delAt;
          }
        }
        if (delAt >= catTs) activeCategoryTombstones[name] = delAt;
      }

      if (activeCategoryTombstones.isNotEmpty) {
        final revivedByNewerSnippet = <String, int>{};
        snippets = snippets.map((s) {
          final cat = s.category.trim();
          final delAt = activeCategoryTombstones[cat];
          if (delAt == null) return s;
          final sUpdated = s.updatedAt ?? 0;
          // A text edit, pin, or reordering can advance a snippet's clock
          // while still carrying the placement from before a category delete.
          final placement = revisions['section/placement/${s.id}'];
          final moved = placement == null
              ? (categoryUpdatedAt[cat] ?? 0) == 0
              : placement !=
                    _digest(
                      _section(s.toJson(), _snippetSections['placement']!),
                    );
          if (sUpdated > delAt && moved) {
            revivedByNewerSnippet[cat] = math.max(
              sUpdated,
              revivedByNewerSnippet[cat] ?? 0,
            );
            return s;
          }
          return s.copyWith(
            category: '',
            clearSubgroup: true,
            updatedAt: sUpdated >= delAt ? _nextRevisionAfter(sUpdated) : delAt,
          );
        }).toList();
        for (final revived in revivedByNewerSnippet.keys) {
          activeCategoryTombstones.remove(revived);
          deletedCategories.remove(revived);
          categoryUpdatedAt[revived] = revivedByNewerSnippet[revived]!;
        }
        categories.removeWhere(
          (c) => activeCategoryTombstones.containsKey(c.name.trim()),
        );
        for (final name in activeCategoryTombstones.keys) {
          categoryUpdatedAt.remove(name);
        }
      }

      // Category names are not stable IDs. Once a moved snippet has won,
      // the old name from another snapshot otherwise looks like an addition.
      // Suppress unused remote-only names on this device, without publishing
      // a deletion for a possibly intentional empty folder on a peer.
      final inUse = SnippetTreeHelper.buildTree(snippets).roots
          .map((s) => s.category.trim())
          .toSet();
      categories.removeWhere((c) {
        final name = c.name.trim();
        if (fixedName == SnippetCategory.roleName &&
            c.isUnusedStarter(snippets)) {
          categoryUpdatedAt.remove(name);
          return true;
        }
        if (name == fixedName ||
            inUse.contains(name) ||
            restored.contains(name)) {
          return false;
        }
        if (useRemote && !conflictsOnly) {
          // Under Use Remote, drop stale empty local-only categories absent from remote.
          return !_categories.containsKey(name);
        }
        final newerRecreation =
            (local.deletedCategoryTimestamps[name] ?? 0) > 0 &&
            (categoryUpdatedAt[name] ?? 0) >
                local.deletedCategoryTimestamps[name]!;
        if (((keepLocal || rejectedAssignments.contains(name)) &&
                !localNames.contains(name)) ||
            (hiddenCategoryNames.contains(name) && !newerRecreation)) {
          hiddenCategoryNames.add(name);
          categoryUpdatedAt.remove(name);
          return true;
        }
        // Under Merge, if a remote-only category originally held snippets on
        // remote and became empty after snippet merging (legacy pre-tombstone
        // rename/move), hide the emptied ghost shell locally.
        if (!localNames.contains(name) &&
            _remoteSnippetCategoryNames.contains(name) &&
            !newerRecreation) {
          hiddenCategoryNames.add(name);
          categoryUpdatedAt.remove(name);
          return true;
        }
        return false;
      });
      // Clear stale tombstones for categories that genuinely survived.
      final survivingCatNames = {
        ...inUse,
        for (final c in categories) c.name.trim(),
      };
      hiddenCategoryNames.removeAll(survivingCatNames);
      for (final name in survivingCatNames) {
        deletedCategories.remove(name);
      }
      deletedCategories = SyncDedupHelper.pruneTombstones(deletedCategories);

      // The only evidence of a whole-book deletion may be on this device.
      // Rebuild mixed peer results without rows from before that deletion.
      // If *all* peers are older, keep the usual deletion conflict handling.
      final lastDeletion = Map.of(local.deletedStoryIds);
      for (final story in local.stories) {
        if (story.priorDeletionMs > (lastDeletion[story.id] ?? 0)) {
          lastDeletion[story.id] = story.priorDeletionMs;
        }
      }
      final remoteBooks = Map.of(_stories);
      for (final entry in _multipleEditions.entries) {
        final removed = lastDeletion[entry.key];
        if (removed == null || removed <= 0) continue;
        final newer = <StoryDocument>[];
        final retired = _RetiredBookRows();
        for (final edition in entry.value) {
          if (edition.updatedAtMs > removed) {
            newer.add(edition);
          } else {
            retired.add(edition);
          }
        }
        if (newer.isNotEmpty && newer.length < entry.value.length) {
          remoteBooks[entry.key] = retired.protect(
            _BookMerge.aggregate(newer),
            removed,
          );
        }
      }
      final storyRes = combineWithTombstones(
        'story',
        local.stories.map(_BookMerge.normalize).toList(),
        remoteBooks,
        local.deletedStoryIds,
        _deletedStories,
        (s) => s.id,
        driveStoryFields,
        (a, b) => b.updatedAtMs > a.updatedAtMs ? b : a,
        time: (s) => s.updatedAtMs,
        stamp: (s, t) => s.copyWith(updatedAtMs: t),
        mergeParts: (a, b) {
          if (a.priorDeletionMs > 0 && b.updatedAtMs <= a.priorDeletionMs) {
            return (_RetiredBookRows()..add(b)).protect(a, a.priorDeletionMs);
          }
          return _BookMerge(
            a,
            b,
            baseline: revisions,
            useBaseline: useBaseline,
            conflict: registerConflict,
            choices: choices,
          ).merge();
        },
      );
      final replaced = {
        for (final s in local.stories)
          if ((_deletedStories[s.id] ?? 0) > 0 &&
              s.updatedAtMs <= _deletedStories[s.id]!)
            s.id: s,
      };
      stories = storyRes.items.map((story) {
        final time = math.max(
          lastDeletion[story.id] ?? 0,
          _deletedStories[story.id] ?? 0,
        );
        if (time > 0) {
          // Persist the boundary even if the first sync saw no retired rows.
          // A device joining much later can still carry an entire old book.
          if (story.updatedAtMs > time && story.priorDeletionMs < time) {
            story = story.copyWith(priorDeletionMs: time);
          }
          story = _retiredRows[story.id]?.protect(story, time) ?? story;
          final old = replaced[story.id];
          if (old != null) {
            story = (_RetiredBookRows()..add(old)).protect(story, time);
          }
        }
        return _BookMerge.validatePortraits(story);
      }).toList()..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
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
        final localHas =
            mergedGalleryMap.containsKey(key) ||
            (mergedGalleryTs[key] ?? 0) > 0;
        final remoteHas =
            _galleryImageCollections.containsKey(key) ||
            (_galleryImageCollectionsUpdatedAt[key] ?? 0) > 0;
        final localList = mergedGalleryMap[key] ?? const <String>[];
        final remoteList = _galleryImageCollections[key] ?? const <String>[];
        final localTs = mergedGalleryTs[key] ?? 0;
        final remoteTs = _galleryImageCollectionsUpdatedAt[key] ?? 0;

        if (!conflictsOnly && localHas && remoteHas) {
          if (policy == DriveConflictPolicy.local) {
            if (jsonEncode(localList) != jsonEncode(remoteList) &&
                localTs <= remoteTs) {
              mergedGalleryTs[key] = _nextRevisionAfter(remoteTs);
            }
            continue;
          }
          if (policy == DriveConflictPolicy.remote) {
            mergedGalleryMap[key] = List<String>.from(remoteList);
            if (jsonEncode(localList) != jsonEncode(remoteList) &&
                remoteTs <= localTs) {
              mergedGalleryTs[key] = _nextRevisionAfter(localTs);
            } else if (remoteTs > localTs) {
              mergedGalleryTs[key] = remoteTs;
            }
            continue;
          }
        }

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
        generationDefaults: defaults,
        workflow: workflow,
        archive: local.archive,
        presets: presets,
        snippets: snippets,
        categories: config.syncConfig
            ? SnippetTreeHelper.allCategories(snippets, categories)
            : categories,
        deletedCategoryNames: hiddenCategoryNames,
        deletedCategoryTimestamps: deletedCategories,
        categoryUpdatedAt: categoryUpdatedAt,
        deletedSnippetIds: deletedSnippets,
        deletedPresetIds: deletedPresets,
        deletedStoryIds: deletedStories,
        deletedGalleryCollectionIds: deletedGalleryCollections,
        usageEvents: events,
        // Bind local illustration paths and Drive IDs before applying the
        // plan without replacing entries in the original local state.
        stories: List.of(stories),
        storyEvents: storyEvents,
        galleryCollections: galleryCollections,
        galleryImageCollections: mergedGalleryMap,
        galleryImageCollectionsUpdatedAt: mergedGalleryTs,
      ),
      conflicts: keys.length,
      details: [for (final key in keys) details[key]!],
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
    this.details = const [],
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
  final List<DriveConflict> details;
  final String fingerprint;
  final int presets;
  final int snippets;
  final int events;
  final int stories;
  final int galleryCollections;
  final int deduplicatedCount;
}
