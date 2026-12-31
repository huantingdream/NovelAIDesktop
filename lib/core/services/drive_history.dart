import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/drive_models.dart';
import 'file_ops.dart';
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

typedef _Revision = ({File file, File? books, DriveHistoryEntry entry});

/// A local, per-account journal of portable configuration only. The filename
/// is the index, so opening the history never decodes 64 MiB of old stories.
class DriveHistory {
  DriveHistory(this._storage);

  final StorageService _storage;
  static const _maxEntries = 12;
  static const _maxBytes = 64 * 1024 * 1024;
  static const _configName = 'config.json';
  static const _booksName = 'stories.gz';
  static final _filename = RegExp(
    r'^(\d{13,15})-([ba])-(\d{1,8})-(\d{1,8})-(\d{1,8})-(\d{1,8})-([a-f0-9]{32})\.(json|revision)$',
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
    await for (final item in dir.list(followLinks: false)) {
      final match = _filename.firstMatch(p.basename(item.path));
      if (match == null) continue;
      final split = match[8] == 'revision';
      if (split ? item is! Directory : item is! File) continue;
      revisions.add((
        file: split ? File(p.join(item.path, _configName)) : File(item.path),
        books: split ? File(p.join(item.path, _booksName)) : null,
        entry: DriveHistoryEntry(
          id: p.basenameWithoutExtension(item.path),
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
    final parts = snapshot.hasStories
        ? await compute(_split, snapshot.json)
        : (config: utf8.encode(snapshot.json), books: null);
    var total = parts.config.length + (parts.books?.length ?? 0);
    if (total > _maxBytes) {
      throw const FormatException('同步历史版本过大');
    }
    await dir.create(recursive: true);
    final books = parts.books;
    if (books == null) {
      final temp = File(p.join(dir.path, '${const Uuid().v4()}.tmp'));
      try {
        await temp.writeAsBytes(parts.config, flush: true);
        await renameFileWithRetry(temp, p.join(dir.path, '$id.json'));
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    } else {
      // Rename the directory only after both files are durable. A partial
      // write or an interrupted process can never publish half a revision.
      final temp = await dir.createTemp('writing-');
      try {
        await File(p.join(temp.path, _configName))
            .writeAsBytes(parts.config, flush: true);
        await File(p.join(temp.path, _booksName))
            .writeAsBytes(books, flush: true);
        await renameDirectoryWithRetry(temp, p.join(dir.path, '$id.revision'));
      } finally {
        if (await temp.exists()) await temp.delete(recursive: true);
      }
    }

    // Only prune after the new version is committed. Keep a contiguous sequence
    // of the newest revisions even when an older one exceeds the byte budget.
    for (var i = 0; i < previous.length; i++) {
      final revision = previous[i];
      try {
        final files = await _regularFiles(revision);
        for (final file in files) {
          total += await file.length();
        }
        if (i >= _maxEntries - 1 || total > _maxBytes) {
          for (final file in files) {
            await file.delete();
          }
          // Never recursively delete unknown files in a history directory.
          if (revision.books != null) await revision.file.parent.delete();
        }
      } on FileSystemException {
        // A locked or externally removed file can be retried on the next write.
      }
    }
  }

  static Future<List<File>> _regularFiles(_Revision revision) async {
    final result = <File>[];
    for (final file in [revision.file, ?revision.books]) {
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        result.add(file);
      }
    }
    return result;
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
    final books = revision.books;
    final files = await _regularFiles(revision);
    if (files.length != (books == null ? 1 : 2) ||
        await revision.file.length() +
                (books == null ? 0 : await books.length()) >
            _maxBytes) {
      throw const FormatException('同步历史版本不存在或已损坏');
    }
    final raw = await revision.file.readAsString();
    final snapshot = books == null
        ? await _prepare(raw)
        : await compute(_join, (config: raw, books: await books.readAsBytes()));
    if (!revision.entry.id.endsWith('-${snapshot.key}')) {
      throw const FormatException('同步历史内容校验失败');
    }
    return snapshot.json;
  }
}

typedef _Snapshot = ({String json, String key, bool hasStories});

({Uint8List config, Uint8List books}) _split(String json) {
  final config = jsonDecode(json) as Map<String, dynamic>;
  final rows = utf8.encode(jsonEncode(config.remove('stories')));
  final books = Uint8List.fromList(gzip.encode(rows));
  config['historyBooks'] = {
    'bytes': rows.length,
    'sha256': sha256.convert(books).toString(),
  };
  return (config: utf8.encode(jsonEncode(config)), books: books);
}

_Snapshot _join(({String config, Uint8List books}) parts) {
  const invalid = FormatException('同步历史内容校验失败');
  final config = jsonDecode(parts.config);
  if (config is! Map<String, dynamic> || config.containsKey('stories')) {
    throw invalid;
  }
  final marker = config.remove('historyBooks');
  if (marker is! Map ||
      marker['sha256'] != sha256.convert(parts.books).toString()) {
    throw invalid;
  }
  final size = marker['bytes'];
  if (size is! int || size <= 0 || size > DriveHistory._maxBytes) throw invalid;
  final output = _BookBuffer(size);
  gzip.decoder.startChunkedConversion(output)
    ..add(parts.books)
    ..close();
  final rows = jsonDecode(utf8.decode(output.bytes.takeBytes()));
  if (rows is! List || rows.isEmpty) throw invalid;
  config['stories'] = rows;
  // Canonicalize with the original portable allowlist and field order before
  // comparing the original, combined revision digest.
  return _configuration(jsonEncode(config));
}

final class _BookBuffer implements Sink<List<int>> {
  _BookBuffer(this.expected);
  final int expected;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > expected) throw const FormatException();
    bytes.add(chunk);
  }

  @override
  void close() {
    if (bytes.length != expected) throw const FormatException();
  }
}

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
  if (utf8.encode(json).length > DriveHistory._maxBytes) {
    throw const FormatException('同步历史版本过大');
  }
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
  config.remove('updatedAt');
  final digest = sha256.convert(utf8.encode(jsonEncode(config))).toString();
  return (
    json: json,
    key: '$counts-${digest.substring(0, 32)}',
    hasStories: (config['stories'] as List?)?.isNotEmpty ?? false,
  );
}
