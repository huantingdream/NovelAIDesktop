import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

typedef CachePreview =
    Map<String, ({int size, DateTime modified, DateTime changed})>;

/// Owns only regenerable Drive thumbnails and encoded Vibe vectors. Never
/// traverse a nested folder, a link, or any user-selected archive directory.
class CacheBudget {
  CacheBudget({this.temporary, this.applicationCache});
  final Directory? temporary;
  final Directory? applicationCache;
  static final _vector = RegExp(r'^[0-9a-f]{64}\.bin$');
  static final _thumb = RegExp(r'^[A-Za-z0-9_-]+\.thumb$');

  Future<({int bytes, int failures})> scan({
    int? limitBytes,
    CachePreview? capture,
    CachePreview? only,
  }) async {
    final files = <({File file, int bytes, DateTime modified, bool isThumb})>[];
    var bytes = 0;
    var failures = 0;
    for (final thumbs in [true, false]) {
      try {
        final root = thumbs
            ? temporary ?? await getTemporaryDirectory()
            : applicationCache ?? await getApplicationCacheDirectory();
        final dir = Directory(
          p.join(root.path, thumbs ? 'novelai_drive_thumbs' : 'vibes-v1'),
        );
        if (await FileSystemEntity.type(dir.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          continue;
        }
        final pattern = thumbs ? _thumb : _vector;
        await for (final item in dir.list(followLinks: false)) {
          if (item is! File || !pattern.hasMatch(p.basename(item.path))) {
            continue;
          }
          final stat = await item.stat();
          if (stat.type != FileSystemEntityType.file) continue;
          final identity = (
            size: stat.size,
            modified: stat.modified,
            changed: stat.changed,
          );
          capture?[item.path] = identity;
          if (only != null && only[item.path] != identity) continue;
          files.add((
            file: item,
            bytes: stat.size,
            modified: stat.modified,
            isThumb: thumbs,
          ));
          bytes += stat.size;
        }
      } catch (_) {
        failures++;
      }
    }
    if (limitBytes != null && bytes > limitBytes) {
      // Evict regenerable Drive thumbnails before paid encoded Vibe vectors.
      files.sort((a, b) {
        if (a.isThumb != b.isThumb) return a.isThumb ? -1 : 1;
        return a.modified.compareTo(b.modified);
      });
      for (final f in files) {
        if (bytes <= limitBytes) break;
        try {
          if (await FileSystemEntity.type(f.file.path, followLinks: false) !=
              FileSystemEntityType.file) {
            continue;
          }
          if (await FileSystemEntity.type(
                f.file.parent.path,
                followLinks: false,
              ) !=
              FileSystemEntityType.directory) {
            continue;
          }
          if (only != null) {
            final current = await f.file.stat();
            if (only[f.file.path] !=
                (
                  size: current.size,
                  modified: current.modified,
                  changed: current.changed,
                )) {
              continue;
            }
          }
          await f.file.delete();
          bytes -= f.bytes;
        } on FileSystemException {
          failures++;
        }
      }
    }
    return (bytes: bytes, failures: failures);
  }
}
