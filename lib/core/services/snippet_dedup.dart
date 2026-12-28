import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/gallery_models.dart';
import '../models/prompt_models.dart';
import '../models/story_models.dart';
import 'prompt_tools.dart';

/// Deterministic deduplication, fallback ID derivation, tombstone retention,
/// and unified local/cloud gallery key normalization for cross-device sync.
abstract final class SyncDedupHelper {
  static String _shortHash(List<Object?> parts) {
    final digest = sha256.convert(utf8.encode(jsonEncode(parts)));
    return digest.toString().substring(0, 16);
  }

  /// Deterministic ID for a snippet imported from a backup lacking `id`,
  /// preventing repeated syncs from inventing a brand-new random UUID each run.
  static String stableFallbackSnippetId(Snippet s) {
    return 's-${_shortHash([s.name.trim(), s.category.trim(), (s.subgroup ?? '').trim(), s.target.name, PromptTools.normalizePromptLines(s.content).trim(), (s.parentId ?? '').trim(), (s.branchGroup ?? '').trim()])}';
  }

  static String stableFallbackPresetId(Preset p) {
    return 'p-${_shortHash(_presetIdentity(p))}';
  }

  static String stableFallbackStoryId(StoryDocument st) {
    return 'st-${_shortHash([st.title.trim(), st.content.trim()])}';
  }

  static String stableFallbackCollectionId(GalleryCollection gc) {
    return 'gc-${_shortHash([gc.name.trim().toLowerCase()])}';
  }

  /// A peer may return after any number of edits. Neither age nor count
  /// proves that all devices have observed a deletion.
  static Map<String, int> pruneTombstones(Map<String, int> raw) {
    final valid = <String, int>{};
    for (final entry in raw.entries) {
      final id = entry.key.trim();
      if (id.isNotEmpty && entry.value > (valid[id] ?? 0)) {
        valid[id] = entry.value;
      }
    }
    return valid;
  }

  // During startup a stale live row in an older save must not be selected
  // as the canonical ID of a duplicate and retire the surviving record.
  static bool _retired(Map<String, int> deleted, String id, int? stamp) {
    final time = deleted[id] ?? 0;
    return time > 0 && time >= (stamp ?? 0);
  }

  static int _compareCanonicalCandidate({
    required String idA,
    required int? createdA,
    required String idB,
    required int? createdB,
  }) {
    final aStarter = idA.startsWith('starter-');
    final bStarter = idB.startsWith('starter-');
    if (aStarter != bStarter) return aStarter ? -1 : 1;

    final ca = (createdA ?? 0) > 0 ? createdA! : 1 << 62;
    final cb = (createdB ?? 0) > 0 ? createdB! : 1 << 62;
    if (ca != cb) return ca.compareTo(cb);

    return idA.compareTo(idB);
  }

  static String _normContent(String content) =>
      PromptTools.normalizePromptLines(content)
          .replaceAll(RegExp(r'[ \t]+'), ' ')
          .trim();

  static String _rootSnippetSignature(Snippet s) {
    return jsonEncode([
      s.name.trim(),
      s.category.trim(),
      (s.subgroup ?? '').trim(),
      s.target.name,
      _normContent(s.content),
    ]);
  }

  static String _branchSnippetSignature(Snippet s, String effectiveParentId) {
    return jsonEncode([
      effectiveParentId,
      (s.branchGroup ?? '').trim(),
      s.name.trim(),
      s.category.trim(),
      (s.subgroup ?? '').trim(),
      s.target.name,
      _normContent(s.content),
    ]);
  }

  /// Collapses duplicate snippets (including starter seeds with random legacy
  /// UUIDs and duplicate master/branch trees), remaps child `parentId` links
  /// onto the canonical survivor, and emits deletion tombstones for every
  /// dropped duplicate ID so peers converge to a single copy on sync.
  static ({
    List<Snippet> snippets,
    Map<String, int> deletedIds,
    int removedCount,
  })
  deduplicateSnippets(
    List<Snippet> input, {
    Map<String, int> existingDeletedIds = const {},
    int? nowMs,
  }) {
    if (input.isEmpty ||
        input.length == 1 && !existingDeletedIds.containsKey(input.single.id)) {
      return (
        snippets: List<Snippet>.from(input),
        deletedIds: pruneTombstones(existingDeletedIds),
        removedCount: 0,
      );
    }

    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final deleted = Map<String, int>.from(existingDeletedIds);
    var removedCount = 0;

    // 1. First collapse exact duplicate IDs (defensive).
    final byId = <String, Snippet>{};
    for (final s in input) {
      if (s.id.isEmpty) continue;
      if (_retired(existingDeletedIds, s.id, s.updatedAt)) {
        removedCount++;
        continue;
      }
      deleted.remove(s.id);
      final prev = byId[s.id];
      if (prev == null || (s.updatedAt ?? 0) >= (prev.updatedAt ?? 0)) {
        byId[s.id] = s;
      }
    }
    final uniqueById = byId.values.toList();

    // 2. Deduplicate root snippets by normalized semantic content.
    final roots = <Snippet>[];
    final branches = <Snippet>[];
    for (final s in uniqueById) {
      final parentId = (s.parentId ?? '').trim();
      final hasLiveParent =
          parentId.isNotEmpty && parentId != s.id && byId.containsKey(parentId);
      if (!hasLiveParent) {
        roots.add(s);
      } else {
        branches.add(s);
      }
    }

    final rootGroups = <String, List<Snippet>>{};
    for (final r in roots) {
      rootGroups.putIfAbsent(_rootSnippetSignature(r), () => []).add(r);
    }

    final parentRemap = <String, String>{};
    final keptRoots = <Snippet>[];
    for (final group in rootGroups.values) {
      if (group.length == 1) {
        keptRoots.add(group.first);
        continue;
      }
      group.sort(
        (a, b) => _compareCanonicalCandidate(
          idA: a.id,
          createdA: a.createdAt,
          idB: b.id,
          createdB: b.createdAt,
        ),
      );
      var winner = group.first;
      final mergedModes = <String, BranchMode>{...winner.branchModes};
      var pinned = winner.pinned;
      int? sortOrder = winner.sortOrder;
      var maxUpdated = winner.updatedAt ?? 0;
      for (final dup in group.skip(1)) {
        parentRemap[dup.id] = winner.id;
        pinned = pinned || dup.pinned;
        sortOrder ??= dup.sortOrder;
        for (final entry in dup.branchModes.entries) {
          mergedModes.putIfAbsent(entry.key, () => entry.value);
        }
        if ((dup.updatedAt ?? 0) > maxUpdated) {
          maxUpdated = dup.updatedAt!;
        }
        final tombstoneAt = (dup.updatedAt ?? 0) >= now
            ? (dup.updatedAt! + 1)
            : now;
        if ((deleted[dup.id] ?? 0) < tombstoneAt) {
          deleted[dup.id] = tombstoneAt;
        }
        removedCount++;
      }
      winner = winner.copyWith(
        pinned: pinned,
        branchModes: mergedModes,
        sortOrder: sortOrder,
        updatedAt: maxUpdated > 0 ? maxUpdated : winner.updatedAt,
      );
      deleted.remove(winner.id);
      keptRoots.add(winner);
    }

    // 3. Remap branch `parentId` links and deduplicate identical branches under
    //    the same canonical parent.
    final branchGroups = <String, List<Snippet>>{};
    for (final b in branches) {
      final rawParent = b.parentId!.trim();
      final mappedParent = parentRemap[rawParent] ?? rawParent;
      final remappedAt = (b.updatedAt ?? 0) >= now ? (b.updatedAt! + 1) : now;
      final normalized = mappedParent == rawParent
          ? b
          : b.copyWith(parentId: mappedParent, updatedAt: remappedAt);
      branchGroups
          .putIfAbsent(
            _branchSnippetSignature(normalized, mappedParent),
            () => [],
          )
          .add(normalized);
    }

    final keptBranches = <Snippet>[];
    for (final group in branchGroups.values) {
      if (group.length == 1) {
        keptBranches.add(group.first);
        continue;
      }
      group.sort(
        (a, b) => _compareCanonicalCandidate(
          idA: a.id,
          createdA: a.createdAt,
          idB: b.id,
          createdB: b.createdAt,
        ),
      );
      var winner = group.first;
      var branchDefault = winner.branchDefault;
      var pinned = winner.pinned;
      int? sortOrder = winner.sortOrder;
      var maxUpdated = winner.updatedAt ?? 0;
      for (final dup in group.skip(1)) {
        branchDefault = branchDefault || dup.branchDefault;
        pinned = pinned || dup.pinned;
        sortOrder ??= dup.sortOrder;
        if ((dup.updatedAt ?? 0) > maxUpdated) {
          maxUpdated = dup.updatedAt!;
        }
        final tombstoneAt = (dup.updatedAt ?? 0) >= now
            ? (dup.updatedAt! + 1)
            : now;
        if ((deleted[dup.id] ?? 0) < tombstoneAt) {
          deleted[dup.id] = tombstoneAt;
        }
        removedCount++;
      }
      winner = winner.copyWith(
        branchDefault: branchDefault,
        pinned: pinned,
        sortOrder: sortOrder,
        updatedAt: maxUpdated > 0 ? maxUpdated : winner.updatedAt,
      );
      deleted.remove(winner.id);
      keptBranches.add(winner);
    }

    // Preserve original relative order of surviving items.
    final survivingById = <String, Snippet>{
      for (final s in keptRoots) s.id: s,
      for (final s in keptBranches) s.id: s,
    };
    final ordered = <Snippet>[];
    final emitted = <String>{};
    for (final original in input) {
      final kept = survivingById[original.id];
      if (kept != null && emitted.add(kept.id)) {
        ordered.add(kept);
      }
    }
    for (final kept in survivingById.values) {
      if (emitted.add(kept.id)) {
        ordered.add(kept);
      }
    }

    return (
      snippets: ordered,
      deletedIds: pruneTombstones(deleted),
      removedCount: removedCount,
    );
  }

  // Share identity across imports and deduplication. Omit the optional block
  // for simple legacy presets so their existing fallback IDs stay unchanged.
  static List<Object?> _presetIdentity(Preset p) {
    final extra = p.extraValues;
    return [
      p.name.trim(),
      (p.group ?? '').trim(),
      p.style.trim(),
      p.prompt.trim(),
      p.quality.trim(),
      p.negative.trim(),
      p.model.trim(),
      p.width,
      p.height,
      p.steps,
      p.guidance,
      p.sampler.trim(),
      p.seed,
      if (p.qualityToggle != null ||
          p.ucPreset != null ||
          p.useCoords ||
          p.roles.isNotEmpty ||
          p.customDirTemplate != null ||
          p.customFileTemplate != null) ...[
        p.qualityToggle,
        p.ucPreset,
        p.useCoords,
        p.roles.map((r) => r.toJson()).toList(),
        if (p.customDirTemplate != null || p.customFileTemplate != null)
          p.toJson()['archive'],
      ],
      if (extra.isNotEmpty) extra,
      // Keep old fallback IDs stable and distinguish otherwise identical
      // presets saved under different subcategories.
      if (p.subgroup case final subgroup?) {'subgroup': subgroup},
    ];
  }

  /// Collapses identical presets (e.g. duplicate starter presets across devices)
  /// into one canonical survivor and tombstones dropped duplicate IDs.
  static ({List<Preset> presets, Map<String, int> deletedIds, int removedCount})
  deduplicatePresets(
    List<Preset> input, {
    Map<String, int> existingDeletedIds = const {},
    int? nowMs,
  }) {
    if (input.isEmpty ||
        input.length == 1 && !existingDeletedIds.containsKey(input.single.id)) {
      return (
        presets: List<Preset>.from(input),
        deletedIds: pruneTombstones(existingDeletedIds),
        removedCount: 0,
      );
    }
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final deleted = Map<String, int>.from(existingDeletedIds);
    var removedCount = 0;

    final groups = <String, List<Preset>>{};
    for (final p in input) {
      if (p.id.isEmpty) continue;
      if (_retired(existingDeletedIds, p.id, p.updatedAt)) {
        removedCount++;
        continue;
      }
      deleted.remove(p.id);
      groups.putIfAbsent(jsonEncode(_presetIdentity(p)), () => []).add(p);
    }

    final survivingById = <String, Preset>{};
    for (final group in groups.values) {
      if (group.length == 1) {
        survivingById[group.first.id] = group.first;
        continue;
      }
      group.sort(
        (a, b) => _compareCanonicalCandidate(
          idA: a.id,
          createdA: a.createdAt,
          idB: b.id,
          createdB: b.createdAt,
        ),
      );
      var winner = group.first;
      var pinned = winner.pinned;
      var maxUpdated = winner.updatedAt ?? 0;
      for (final dup in group.skip(1)) {
        pinned = pinned || dup.pinned;
        if ((dup.updatedAt ?? 0) > maxUpdated) {
          maxUpdated = dup.updatedAt!;
        }
        final tombstoneAt = (dup.updatedAt ?? 0) >= now
            ? (dup.updatedAt! + 1)
            : now;
        if ((deleted[dup.id] ?? 0) < tombstoneAt) {
          deleted[dup.id] = tombstoneAt;
        }
        removedCount++;
      }
      winner = winner.copyWith(
        pinned: pinned,
        updatedAt: maxUpdated > 0 ? maxUpdated : winner.updatedAt,
      );
      deleted.remove(winner.id);
      survivingById[winner.id] = winner;
    }

    final ordered = <Preset>[];
    final emitted = <String>{};
    for (final original in input) {
      final kept = survivingById[original.id];
      if (kept != null && emitted.add(kept.id)) {
        ordered.add(kept);
      }
    }
    return (
      presets: ordered,
      deletedIds: pruneTombstones(deleted),
      removedCount: removedCount,
    );
  }

  /// Merges duplicate gallery albums with the same name created independently
  /// on different devices, remapping image assignments to the canonical album.
  static ({
    List<GalleryCollection> collections,
    Map<String, List<String>> imageCollections,
    Map<String, int> deletedIds,
    int removedCount,
  })
  deduplicateGalleryCollections(
    List<GalleryCollection> input, {
    required Map<String, List<String>> imageCollections,
    Map<String, int> existingDeletedIds = const {},
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final deleted = Map<String, int>.from(existingDeletedIds);
    var removedCount = 0;

    final groups = <String, List<GalleryCollection>>{};
    for (final gc in input) {
      final key = gc.name.trim().toLowerCase();
      if (gc.id.isEmpty || key.isEmpty) continue;
      if (_retired(existingDeletedIds, gc.id, gc.updatedAtMs)) {
        removedCount++;
        continue;
      }
      deleted.remove(gc.id);
      groups.putIfAbsent(key, () => []).add(gc);
    }

    final idRemap = <String, String>{};
    final survivingById = <String, GalleryCollection>{};
    for (final group in groups.values) {
      if (group.length == 1) {
        survivingById[group.first.id] = group.first;
        continue;
      }
      group.sort(
        (a, b) => _compareCanonicalCandidate(
          idA: a.id,
          createdA: a.createdAtMs,
          idB: b.id,
          createdB: b.createdAtMs,
        ),
      );
      var winner = group.first;
      var maxUpdated = winner.updatedAtMs;
      for (final dup in group.skip(1)) {
        idRemap[dup.id] = winner.id;
        if (dup.updatedAtMs > maxUpdated) maxUpdated = dup.updatedAtMs;
        final tombstoneAt = dup.updatedAtMs >= now
            ? (dup.updatedAtMs + 1)
            : now;
        if ((deleted[dup.id] ?? 0) < tombstoneAt) {
          deleted[dup.id] = tombstoneAt;
        }
        removedCount++;
      }
      winner = winner.copyWith(updatedAtMs: maxUpdated);
      deleted.remove(winner.id);
      survivingById[winner.id] = winner;
    }

    final ordered = <GalleryCollection>[];
    final emitted = <String>{};
    for (final original in input) {
      final kept = survivingById[original.id];
      if (kept != null && emitted.add(kept.id)) {
        ordered.add(kept);
      }
    }

    final validIds = survivingById.keys.toSet();
    final remappedMap = <String, List<String>>{};
    for (final entry in imageCollections.entries) {
      final mapped =
          entry.value
              .map((cid) => idRemap[cid] ?? cid)
              .where(validIds.contains)
              .toSet()
              .toList()
            ..sort();
      remappedMap[entry.key] = mapped;
    }

    return (
      collections: ordered,
      imageCollections: remappedMap,
      deletedIds: pruneTombstones(deleted),
      removedCount: removedCount,
    );
  }

  static final RegExp _legacyAccountFolderRe = RegExp(r'^[a-f0-9]{12}$');

  static List<String> _stripMirrorPrefixes(List<String> segments) {
    final out = List<String>.from(segments);
    while (out.length >= 2) {
      final first = out.first;
      if (first.toLowerCase() == 'drive' ||
          _legacyAccountFolderRe.hasMatch(first)) {
        out.removeAt(0);
      } else {
        break;
      }
    }
    return out;
  }

  /// Strips leading slashes, optional `Drive/` mirror prefix, and optional
  /// legacy 12-hex account prefix so that:
  /// - Local auto-save: `2026-12-26/默认/091234_seed123_01.png`
  /// - Drive upload:    `2026-12-26/默认/091234_seed123_01.png`
  /// - Legacy Drive:    `a1b2c3d4e5f6/2026-12-26/默认/091234_seed123_01.png`
  /// - Drive download:  `Drive/2026-12-26/默认/091234_seed123_01.png`
  /// all resolve to the exact same canonical key `path:2026-12-26/默认/091234_seed123_01.png`.
  static String galleryPathKeyFromRelative(String relativePath) {
    final rawSegments = relativePath
        .replaceAll(r'\', '/')
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.')
        .toList();
    final segments = _stripMirrorPrefixes(rawSegments);
    if (segments.isEmpty) return '';
    return 'path:${segments.join('/')}';
  }

  /// Canonical unified gallery key for a Google Drive image.
  static String galleryPathKeyForCloud({
    required String folderPath,
    required String fileName,
  }) {
    final cleanName = fileName.trim();
    if (cleanName.isEmpty) return '';
    final folderSegs = folderPath
        .replaceAll(r'\', '/')
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.' && s != '根目录')
        .toList();
    final segments = _stripMirrorPrefixes([...folderSegs, cleanName]);
    if (segments.isEmpty) return '';
    return 'path:${segments.join('/')}';
  }

  /// Normalizes legacy `local:<rel>` or `path:Drive/<rel>` gallery keys into
  /// the unified `path:<rel>` format. Leaves absolute `local:/...` and
  /// `cloud:<id>` keys intact so they can still be resolved against loaded items.
  static String normalizeGalleryImageKey(String rawKey) {
    final key = rawKey.trim();
    if (key.isEmpty) return '';
    if (key.startsWith('path:')) {
      final norm = galleryPathKeyFromRelative(key.substring(5));
      return norm.isEmpty ? key : norm;
    }
    if (key.startsWith('local:')) {
      final body = key.substring(6).replaceAll(r'\', '/').trim();
      final isAbsolute =
          body.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(body);
      if (!isAbsolute && body.isNotEmpty) {
        final norm = galleryPathKeyFromRelative(body);
        if (norm.isNotEmpty) return norm;
      }
      return 'local:$body';
    }
    return key;
  }
}
