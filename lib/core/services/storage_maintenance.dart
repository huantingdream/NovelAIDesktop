import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'cache_budget.dart';
import 'local_archive.dart';
import 'state_journal.dart';
import 'storage_space.dart';
import 'store_codec.dart';

typedef _Preview = ({String path, Set<String> retired, CachePreview cache});

class StorageMaintenance {
  // A preview is a single-use capability bound to this StorageService.
  final _previews = Expando<_Preview>();

  Future<StorageSpace> inspect(
    File file,
    StateJournal journal,
    CacheBudget cache,
  ) async {
    final archive = LocalArchive(file);
    final root = file.parent.path;
    var failures = 0;
    Future<int> size(String path) async {
      try {
        final type = await FileSystemEntity.type(path, followLinks: false);
        if (type == FileSystemEntityType.file) return await File(path).length();
        if (type == FileSystemEntityType.directory) {
          var bytes = 0;
          await for (final item in Directory(
            path,
          ).list(recursive: true, followLinks: false)) {
            if (item is File) bytes += await item.length();
          }
          return bytes;
        }
      } on FileSystemException {
        failures++;
      }
      return 0;
    }

    var config = 0,
        usage = 0,
        stories = 0,
        backup = 0,
        retired = 0,
        count = 0,
        deletions = 0;
    final candidates = <String, int>{};
    await journal.inspect(file, (raw) async {
      config = await size(file.path);
      backup = await size(StateJournal.previous(file).path);
      if (raw != null) {
        final path = file.path;
        final stats = await Isolate.run(() => _counts(path, raw));
        count = stats.stories;
        deletions = stats.deletions;
      }
      if (!await archive.exists()) return;
      final inventory = await archive.inventory(raw);
      candidates.addAll(inventory.retired);
      await for (final f in archive.dir.list(followLinks: false)) {
        if (f is! File) continue;
        final name = p.basename(f.path);
        final length = await f.length();
        if (inventory.current.contains(name)) {
          if (name.startsWith('usage-')) {
            usage += length;
          } else {
            stories += length;
          }
        } else if (inventory.previous.contains(name) ||
            inventory.protected.contains(name)) {
          backup += length;
        } else if (StoreCodec.validName(name)) {
          retired += length;
        } else if (name == 'protected.json' || name == 'retired.json') {
          config += length;
        }
      }
    });
    final cacheFiles = CachePreview();
    final cached = await cache.scan(capture: cacheFiles);
    backup += await size(p.join(root, 'Recovery'));
    backup += await size(p.join(root, 'drive_history'));
    final report = StorageSpace(
      configBytes: config,
      storyBytes: stories,
      usageBytes: usage,
      backupBytes: backup,
      storyCount: count,
      tombstoneCount: deletions,
      assetBytes: await size(p.join(root, 'StoryAssets')),
      draftBytes: await size('${file.path}.studio-draft.json'),
      retiredBytes: retired,
      reclaimableBytes: candidates.values.fold<int>(0, (a, b) => a + b),
      cacheBytes: cached.bytes,
      failures: failures + cached.failures,
    );
    _previews[report] = (
      path: file.path,
      retired: candidates.keys.toSet(),
      cache: cacheFiles,
    );
    return report;
  }

  static Future<({int stories, int deletions})> _counts(
    String path,
    String raw,
  ) async {
    final data = jsonDecode(raw) as JsonObject;
    int deleted(Map? map, String key) => (map?[key] as Map?)?.length ?? 0;
    var count = 0;
    var nested = 0;
    void addBook(Map story) {
      count++;
      nested +=
          deleted(story, 'deletedIllustrations') +
          deleted(story['book'] as Map?, 'deletedChapters') +
          deleted(story['book'] as Map?, 'deletedVolumes');
    }

    if (data['version'] == StoreCodec.version) {
      await LocalArchive(File(path)).scanBooks(data).forEach(addBook);
    } else {
      (data['stories'] as List? ?? const []).cast<Map>().forEach(addBook);
    }
    var marks = <dynamic>{
      ...?data['deletedCategoryNames'] as List?,
      ...?(data['deletedCategoryTimestamps'] as Map?)?.keys,
    }.length;
    for (final key in [
      'deletedPresetIds',
      'deletedSnippetIds',
      'deletedStoryIds',
      'deletedGalleryCollectionIds',
    ]) {
      marks += deleted(data, key);
    }
    return (stories: count, deletions: marks + nested);
  }

  Future<StorageSpace> clean(
    File file,
    StateJournal journal,
    CacheBudget cache,
    StorageSpace preview, {
    required bool clearCache,
  }) async {
    final plan = _previews[preview];
    if (plan == null || plan.path != file.path) throw const StateConflict();
    _previews[preview] = null;
    await journal.inspect(file, (raw) async {
      await LocalArchive(file).clean(raw, plan.retired);
    });
    if (clearCache && plan.cache.isNotEmpty) {
      final result = await cache.scan(limitBytes: 0, only: plan.cache);
      if (result.failures > 0) {
        throw const FileSystemException('Cache cleanup incomplete');
      }
    }
    return inspect(file, journal, cache);
  }
}
