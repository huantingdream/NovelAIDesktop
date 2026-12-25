import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/account_models.dart';
import '../models/drive_models.dart';
import '../models/prompt_models.dart';
import 'snippet_tree.dart';
import 'storage_service.dart';

/// Combine peer snapshots first, so a stale peer can never win merely by
/// being downloaded last. Only records present on both sides can conflict.
class DriveSyncPlan {
  final _presets = <String, Preset>{};
  final _snippets = <String, Snippet>{};
  final _categories = <String, SnippetCategory>{};
  final _events = <String, UsageEvent>{};

  DriveSyncPlan(StorageService storage, List<String> payloads) {
    for (final raw in payloads) {
      final ({
        List<Preset> presets,
        List<Snippet> snippets,
        List<SnippetCategory> categories,
        List<UsageEvent> events,
        BackupImportSummary summary,
      })
      data;
      try {
        data = storage.parseBackupJson(raw);
      } catch (_) {
        continue;
      }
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
        _categories.update(c.name, (old) => _union(old, c), ifAbsent: () => c);
      }
      for (final e in data.events) {
        _events.putIfAbsent(e.id, () => e);
      }
    }
  }

  static SnippetCategory _union(SnippetCategory a, SnippetCategory b) =>
      a.copyWith(subgroups: {...a.subgroups, ...b.subgroups}.toList());

  DriveResolution resolve(AppPersistedState local, DriveConflictPolicy policy) {
    final differences = <String, String>{};
    final changed = <String, int>{};
    List<T> combine<T extends Object>(
      String kind,
      List<T> items,
      Map<String, T> remote,
      String Function(T) key,
      Map<String, dynamic> Function(T) encode,
      T Function(T, T) merge, {
      int? Function(T)? time,
      T Function(T, int)? stamp,
    }) {
      final result = {for (final item in items) key(item): item};
      for (final entry in remote.entries) {
        final a = result[entry.key];
        final b = entry.value;
        var chosen = b;
        if (a != null) {
          final left = encode(a)
            ..remove('createdAt')
            ..remove('updatedAt');
          final right = encode(b)
            ..remove('createdAt')
            ..remove('updatedAt');
          if (jsonEncode(left) == jsonEncode(right)) {
            result[entry.key] = merge(a, b);
            continue;
          }
          differences['$kind/${entry.key}'] = jsonEncode([left, right]);
          chosen = switch (policy) {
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
                  ..remove('updatedAt'),
              ) ==
              jsonEncode(left)) {
            result[entry.key] = chosen;
            continue;
          }
        }
        result[entry.key] = chosen;
        changed[kind] = (changed[kind] ?? 0) + 1;
      }
      return result.values.toList();
    }

    final config = local.drive;
    final presets = config.syncConfig
        ? combine(
            'preset',
            local.presets,
            _presets,
            (p) => p.id,
            (p) => p.toJson(),
            (a, b) => (b.updatedAt ?? 0) > (a.updatedAt ?? 0) ? b : a,
            time: (p) => p.updatedAt,
            stamp: (p, t) => p.copyWith(updatedAt: t),
          )
        : local.presets;
    final snippets = config.syncConfig
        ? combine(
            'snippet',
            local.snippets,
            _snippets,
            (s) => s.id,
            (s) => s.toJson(),
            (a, b) => (b.updatedAt ?? 0) > (a.updatedAt ?? 0) ? b : a,
            time: (s) => s.updatedAt,
            stamp: (s, t) => s.copyWith(updatedAt: t),
          )
        : local.snippets;
    final categories = config.syncConfig
        ? combine('category', local.categories, _categories, (c) => c.name, (
            c,
          ) {
            final json = c.toJson();
            final subs =
                (json['subgroups'] as List<dynamic>? ?? const [])
                    .map((e) => e.toString())
                    .toSet()
                    .toList()
                  ..sort();
            json['subgroups'] = subs;
            return json;
          }, _union)
        : local.categories;
    // An old peer may still advertise a category that was removed locally.
    // Keep incoming snippets (and their categories) and explicit remote choices.
    if (config.syncConfig &&
        policy != DriveConflictPolicy.remote &&
        local.deletedCategoryNames.isNotEmpty) {
      final inUse = snippets.map((s) => s.category).toSet();
      categories.removeWhere(
        (c) =>
            local.deletedCategoryNames.contains(c.name) &&
            !inUse.contains(c.name),
      );
    }
    final events = config.syncStats
        ? (combine(
            'usage',
            local.usageEvents,
            _events,
            (e) => e.id,
            (e) => e.toJson(),
            (a, b) => a,
          )..sort((a, b) => b.timestampMs.compareTo(a.timestampMs)))
        : local.usageEvents;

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
        usageEvents: events,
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
  });
  final AppPersistedState state;
  final int conflicts;
  final String fingerprint;
  final int presets;
  final int snippets;
  final int events;
}
