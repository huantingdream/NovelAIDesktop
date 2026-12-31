import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'file_ops.dart';
import 'state_journal.dart';
import 'store_codec.dart';

typedef ArchiveInventory = ({
  Set<String> current,
  Set<String> previous,
  Set<String> protected,
  Map<String, int> retired,
});

/// A per-state directory. Titles, IDs, remote paths and user filenames are
/// never part of an object path. All mutations run under StateJournal's lock.
class LocalArchive {
  LocalArchive(this.file) : dir = Directory('${file.path}.stores');
  final File file;
  final Directory dir;
  File get _ledger => File(p.join(dir.path, 'retired.json'));
  File get _pins => File(p.join(dir.path, 'protected.json'));
  static const _maxFileBytes = 270 * 1024 * 1024;

  Future<bool> exists() async {
    final type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.directory) throw const FormatException();
    return true;
  }

  File _path(String name) {
    if (!StoreCodec.validName(name)) throw const FormatException();
    return File(p.join(dir.path, name));
  }

  static Future<FileSystemEntityType> _type(File f) =>
      FileSystemEntity.type(f.path, followLinks: false);

  static Future<void> _regular(File f) async {
    if (await _type(f) != FileSystemEntityType.file ||
        await f.length() > _maxFileBytes) {
      throw const FormatException();
    }
  }

  Future<void> _verify(String name) async {
    final f = _path(name);
    await _regular(f);
    if (!name.contains(StoreCodec.digest(await f.readAsBytes()))) {
      throw const FormatException('Archive checksum mismatch');
    }
  }

  Future<JsonObject> _read(String kind, String name) async {
    if (!name.startsWith('$kind-')) throw const FormatException();
    final f = _path(name);
    await _regular(f);
    final bytes = await f.readAsBytes();
    if (name != '$kind-${StoreCodec.digest(bytes)}.gz') {
      throw const FormatException('Archive checksum mismatch');
    }
    return StoreCodec.inflate(bytes);
  }

  /// Statistics must not hold a second copy of the entire collection or
  /// inflate the usage log just to count chapter deletion records.
  Stream<JsonObject> scanBooks(JsonObject config) async* {
    StoreCodec.validateConfig(config);
    if (!await exists()) throw const FormatException();
    final index = await _read('shelf', config[StoreCodec.shelf] as String);
    final names = StoreCodec.bookNames(index);
    StoreCodec.join(config, index, [], null);
    for (final name in names) {
      yield await _read('book', name);
    }
  }

  /// Expand after verifying the whole shelf. A missing chapter or book is
  /// never interpreted as an intentional deletion.
  Future<List<String>> hydrate(JsonObject config) async {
    StoreCodec.validateConfig(config);
    if (!await exists()) throw const FormatException();
    final index = await _read('shelf', config[StoreCodec.shelf] as String);
    final names = StoreCodec.bookNames(index);
    final stories = <JsonObject>[];
    for (final name in names) {
      stories.add(await _read('book', name));
    }
    final usage = config[StoreCodec.usage] as String?;
    StoreCodec.join(
      config,
      index,
      stories,
      usage == null ? null : await _read('usage', usage),
    );
    return names;
  }

  Future<Set<String>> _refs(String? raw) async {
    if (raw == null) return {};
    final config = jsonDecode(raw) as JsonObject;
    final version = int.tryParse((config['version'] ?? 1).toString());
    if (version != null &&
        version < 3 &&
        !config.containsKey(StoreCodec.shelf)) {
      return {};
    }
    StoreCodec.validateConfig(config);
    final shelf = config[StoreCodec.shelf] as String;
    final index = await _read('shelf', shelf);
    final usage = config[StoreCodec.usage] as String?;
    if (usage != null &&
        (!StoreCodec.validName(usage) || !usage.startsWith('usage-'))) {
      throw const FormatException();
    }
    return {shelf, ...StoreCodec.bookNames(index), ?usage};
  }

  Future<Set<String>> _previous() async {
    final f = StateJournal.previous(file);
    if (await _type(f) == FileSystemEntityType.notFound) return {};
    await _regular(f);
    return _refs(await f.readAsString());
  }

  Future<Set<String>> _list(File f) async {
    if (await _type(f) == FileSystemEntityType.notFound) return {};
    await _regular(f);
    final names = (jsonDecode(await f.readAsString()) as List)
        .cast<String>()
        .toSet();
    if (!names.every(StoreCodec.validName)) throw const FormatException();
    return names;
  }

  Future<void> _publish(
    String name,
    Uint8List bytes, {
    required bool recovery,
  }) async {
    final target = _path(name);
    final type = await _type(target);
    final repair = type == FileSystemEntityType.file && recovery;
    if (type != FileSystemEntityType.notFound) {
      try {
        await _verify(name);
        return;
      } on FormatException {
        // A legacy rollback may still have the full text for an object
        // damaged after migration. Only explicit recovery can replace it.
        if (!repair || !name.contains(StoreCodec.digest(bytes))) rethrow;
      }
    }
    final tmp = File(p.join(dir.path, '.${const Uuid().v4()}.tmp'));
    try {
      await tmp.create(exclusive: true);
      await tmp.writeAsBytes(bytes, flush: true);
      if (repair) {
        if (!name.contains(StoreCodec.digest(await tmp.readAsBytes()))) {
          throw const FormatException('Recovery checksum mismatch');
        }
        final quarantine = await StateJournal.quarantinePath(file, name);
        if (await _type(target) != FileSystemEntityType.file) {
          throw const StateConflict();
        }
        await renameFileWithRetry(target, quarantine);
      }
      await renameFileWithRetry(tmp, target.path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
    await _verify(name);
  }

  Future<void> _pinOriginals() async {
    // A quarantined manifest may be truncated, so keep every possible
    // dependency. New saves can still retire later generations normally.
    // A damaged protected.json must not lock out startup recovery.
    final keep = <String>{};
    try {
      keep.addAll(await _list(_pins));
    } on FormatException {
      // Rebuild the pin list from the valid objects still on disk.
    }
    await for (final entry in dir.list(followLinks: false)) {
      final name = p.basename(entry.path);
      if (entry is File && StoreCodec.validName(name)) keep.add(name);
    }
    await StateJournal.replace(_pins, jsonEncode(keep.toList()));
  }

  Future<void> commit(
    StateJournal journal,
    StoreBatch batch, {
    bool recovery = false,
    bool migration = false,
  }) async {
    final encoded = jsonEncode(batch.config);
    final retiring = <String>{};
    await journal.write(
      file,
      encoded,
      recovery: recovery,
      prepare: (current) async {
        if (!await exists()) await dir.create();
        if (recovery) await _pinOriginals();
        // Publish all data first. The last rename of the small configuration
        // is the only point that changes which generation readers see.
        for (final entry in batch.objects.entries) {
          await _publish(entry.key, entry.value, recovery: recovery);
        }
        for (final name in batch.books.toSet().difference(
          batch.objects.keys.toSet(),
        )) {
          await _verify(name);
        }
        final usage = batch.config[StoreCodec.usage] as String?;
        if (usage != null && !batch.objects.containsKey(usage)) {
          await _verify(usage);
        }
        if (migration) {
          final check = jsonDecode(encoded) as JsonObject;
          await hydrate(check);
          // Compare exact logical JSON with the pre-split configuration.
          final expected = jsonDecode(current!) as JsonObject;
          for (final key in [
            'stories',
            'storyProgress',
            'activeStoryId',
            'storyScripts',
            'deletedStoryIds',
            'storyEvents',
            'usageEvents',
            'deletedSnippetIds',
            'deletedCategoryNames',
            'deletedPresetIds',
            'deletedCategoryTimestamps',
            'deletedGalleryCollectionIds',
          ]) {
            if (expected[key] is List &&
                (expected[key] as List).isEmpty &&
                check[key] == null) {
              continue;
            }
            if (key == 'stories' &&
                expected[key] == null &&
                (check[key] as List).isEmpty) {
              continue;
            }
            if (jsonEncode(check[key]) != jsonEncode(expected[key])) {
              throw const FormatException('Migration verification failed');
            }
          }
        }
        if (current == null || current == encoded || recovery || migration) {
          return;
        }
        // Only a superseded, previously committed generation may be retired.
        // Unexpected objects, interrupted writes and foreign files stay put.
        try {
          final next = {...batch.books, ...batch.objects.keys, ?usage};
          final prior = await _refs(current);
          final older = await _previous();
          retiring.addAll(older.difference(prior).difference(next));
        } catch (_) {
          retiring.clear();
        }
      },
      committed: () async {
        if (retiring.isEmpty) return;
        final ledger = await _list(_ledger)
          ..addAll(retiring);
        ledger.removeAll(await _list(_pins));
        await StateJournal.replace(_ledger, jsonEncode(ledger.toList()));
        // A long writing session cannot leave a full copy per keystroke.
        if (ledger.length >= 24 ||
            batch.objects.values.fold<int>(
                  0,
                  (sum, bytes) => sum + bytes.length,
                ) >
                2 * 1024 * 1024) {
          await clean(encoded, ledger);
        }
      },
    );
  }

  Future<ArchiveInventory> inventory(String? raw) async {
    if (!await exists()) throw const FormatException();
    final current = await _refs(raw);
    final previous = await _previous();
    final retired = <String, int>{};
    final protected = await _list(_pins);
    if (current.isNotEmpty) {
      final ledger = await _list(_ledger);
      for (final name
          in ledger
              .difference(current)
              .difference(previous)
              .difference(protected)) {
        final f = _path(name);
        if (await _type(f) != FileSystemEntityType.file) continue;
        await _verify(name);
        retired[name] = await f.length();
      }
    }
    return (
      current: current,
      previous: previous,
      protected: protected,
      retired: retired,
    );
  }

  Future<void> clean(String? raw, Set<String> preview) async {
    if (preview.isEmpty) return;
    // Revalidate references after confirmation, while holding the write
    // lock. If any live or backup object is damaged, refuse the entire pass.
    final inventory = await this.inventory(raw);
    if (inventory.current.isEmpty) throw const StateConflict();
    for (final name in {...inventory.current, ...inventory.previous}) {
      await _verify(name);
    }
    final ledger = await _list(_ledger);
    for (final name in inventory.retired.keys.where(preview.contains)) {
      await _verify(name);
      await _path(name).delete();
      ledger.remove(name);
    }
    ledger.removeAll(inventory.current);
    ledger.removeAll(inventory.previous);
    ledger.removeAll(inventory.protected);
    await StateJournal.replace(_ledger, jsonEncode(ledger.toList()));
  }
}
