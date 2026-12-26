import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/drive_models.dart';
import 'storage_service.dart';

class DriveHistoryEntry {
  const DriveHistoryEntry({
    required this.id,
    required this.timestampMs,
    required this.beforeSync,
    required this.snippets,
    required this.presets,
    required this.categories,
    required this.stories,
  });

  final String id;
  final int timestampMs;
  final bool beforeSync;
  final int snippets;
  final int presets;
  final int categories;
  final int stories;
}

typedef _Revision = ({File file, DriveHistoryEntry entry});

/// A local, per-account journal of portable configuration only. The filename
/// is the index, so opening the history never decodes 64 MiB of old stories.
class DriveHistory {
  DriveHistory(this._storage);

  final StorageService _storage;
  static const _maxEntries = 12;
  static const _maxBytes = 64 * 1024 * 1024;
  static final _filename = RegExp(
    r'^(\d{13,15})-([ba])-(\d{1,8})-(\d{1,8})-(\d{1,8})-(\d{1,8})-([a-f0-9]{32})\.json$',
  );
  Future<void> _writes = Future.value();

  Future<Directory?> _directory(GoogleDriveConfig drive) async {
    if (drive.rootFolderId.isEmpty) return null;
    final custom = _storage.customFilePath;
    final String base;
    if (custom != null) {
      base = p.dirname(custom);
    } else {
      try {
        base = (await getApplicationSupportDirectory()).path;
      } catch (_) {
        // In-memory storage and headless tests may not have a platform path.
        // Never put a backup in the working directory as a fallback.
        if (_storage.runtimeType == StorageService) rethrow;
        return null;
      }
    }
    final key = jsonEncode([
      if (custom != null) p.basename(custom),
      drive.accountEmail.trim().isEmpty
          ? drive.accountName.trim()
          : drive.accountEmail.trim().toLowerCase(),
      drive.rootFolderId,
    ]);
    final scope = sha256.convert(utf8.encode(key)).toString().substring(0, 32);
    return Directory(p.join(base, 'drive_history', scope));
  }

  Future<List<_Revision>> _revisions(Directory dir) async {
    if (!await dir.exists()) return const [];
    final revisions = <_Revision>[];
    await for (final file in dir.list(followLinks: false)) {
      if (file is! File) continue;
      final match = _filename.firstMatch(p.basename(file.path));
      if (match == null) continue;
      revisions.add((
        file: file,
        entry: DriveHistoryEntry(
          id: p.basenameWithoutExtension(file.path),
          timestampMs: int.parse(match[1]!),
          beforeSync: match[2] == 'b',
          snippets: int.parse(match[3]!),
          presets: int.parse(match[4]!),
          categories: int.parse(match[5]!),
          stories: int.parse(match[6]!),
        ),
      ));
    }
    revisions.sort(
      (a, b) => b.entry.timestampMs.compareTo(a.entry.timestampMs),
    );
    return revisions;
  }

  Future<List<DriveHistoryEntry>> list(GoogleDriveConfig drive) async {
    await _writes;
    final dir = await _directory(drive);
    if (dir == null) return const [];
    return (await _revisions(dir)).map((r) => r.entry).toList();
  }

  Future<void> record(
    GoogleDriveConfig drive,
    String portableJson, {
    required bool beforeSync,
  }) {
    final next = _writes.then((_) => _record(drive, portableJson, beforeSync));
    // Report this write's error to its caller, but allow the next one to run.
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> _record(
    GoogleDriveConfig drive,
    String portableJson,
    bool beforeSync,
  ) async {
    final dir = await _directory(drive);
    if (dir == null) throw const FileSystemException('无法打开本机同步历史目录');
    final snapshot = await _prepare(portableJson);
    final previous = await _revisions(dir);
    final latest = previous.firstOrNull?.entry;
    if (latest != null && latest.id.endsWith('-${snapshot.key}')) {
      // Before replacing local data, make sure the previous restore point is
      // still readable. Routine post-sync checks only need the index.
      if (!beforeSync) return;
      try {
        await _verify(previous.first);
        return;
      } on FormatException {
        // A damaged copy must not prevent saving a fresh one.
      } on FileSystemException {
        // The indexed file may have been removed since it was listed.
      }
    }
    var stamp = DateTime.now().millisecondsSinceEpoch;
    if (latest != null && latest.timestampMs >= stamp) {
      stamp = latest.timestampMs + 1;
    }
    final id = '$stamp-${beforeSync ? 'b' : 'a'}-${snapshot.key}';
    final bytes = utf8.encode(snapshot.json);
    if (bytes.length > _maxBytes) {
      throw const FormatException('同步历史版本过大');
    }
    await dir.create(recursive: true);
    final temp = File(p.join(dir.path, '${const Uuid().v4()}.tmp'));
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(p.join(dir.path, '$id.json'));
    } finally {
      if (await temp.exists()) await temp.delete();
    }

    // Only prune after the new file is committed. Keep a contiguous sequence
    // of the newest revisions even when an older one exceeds the byte budget.
    var total = bytes.length;
    for (var i = 0; i < previous.length; i++) {
      final file = previous[i].file;
      try {
        total += await file.length();
        if (i >= _maxEntries - 1 || total > _maxBytes) await file.delete();
      } on FileSystemException {
        // A locked or externally removed file can be retried on the next write.
      }
    }
  }

  Future<String> read(GoogleDriveConfig drive, DriveHistoryEntry entry) async {
    await _writes;
    final dir = await _directory(drive);
    if (dir == null) throw const FormatException('未找到同步历史版本');
    // Only open files discovered under the current Drive account and root.
    // Never turn an entry supplied by the caller into a filesystem path.
    final revision = (await _revisions(dir))
        .where((r) => r.entry.id == entry.id)
        .firstOrNull;
    if (revision == null) {
      throw const FormatException('未找到同步历史版本');
    }
    return _verify(revision);
  }

  Future<String> _verify(_Revision revision) async {
    if (await revision.file.length() > _maxBytes) {
      throw const FormatException('同步历史版本不存在或已损坏');
    }
    final snapshot = await _prepare(await revision.file.readAsString());
    if (!revision.entry.id.endsWith('-${snapshot.key}')) {
      throw const FormatException('同步历史内容校验失败');
    }
    return snapshot.json;
  }
}

typedef _Snapshot = ({String json, String key});

Future<_Snapshot> _prepare(String raw) async {
  if (raw.length < 65536) return _configuration(raw);
  return compute(_configuration, raw);
}

_Snapshot _configuration(String raw) {
  // Reuse the portable allowlist. No events, storyEvents, usageEvents, tokens,
  // or application settings belong in a configuration restore point.
  final json = StorageService.buildPartialDriveSnapshot(
    localPayloadJson: raw,
    previousPayloadJson: null,
    syncConfig: true,
  );
  final config = jsonDecode(json) as Map<String, dynamic>;
  if (config['kind'] != 'novelai-assistant' || config['version'] != 1) {
    throw const FormatException('不支持的同步历史版本');
  }
  int count(dynamic values) {
    if (values == null) return 0;
    if (values is! List || values.any((v) => v is! Map)) {
      throw const FormatException('同步历史数据格式无效');
    }
    return values.where((v) => v['deleted'] != true).length;
  }

  final counts = [
    count(config['snippets']),
    count(config['presets']),
    count(config['prefs']?['snippetCategories']),
    count(config['stories']),
  ].join('-');
  config.remove('exportedAt');
  final digest = sha256.convert(utf8.encode(jsonEncode(config))).toString();
  return (json: json, key: '$counts-${digest.substring(0, 32)}');
}
