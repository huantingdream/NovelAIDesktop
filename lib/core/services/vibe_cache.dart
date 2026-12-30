import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'file_ops.dart';

import 'package:path_provider/path_provider.dart';

import '../models/generation_models.dart';
import '../models/studio_images.dart';

/// Only encoded vectors are cached. Source pixels, names and credentials
/// never become part of the filename or cache contents.
class VibeCache {
  VibeCache({this.directory});
  final Directory? directory;
  final _memory = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List>>{};
  final _digests = Expando<String>();
  int _newEncodings = 0;
  int get newEncodings => _newEncodings;
  bool diskEnabled = true;
  void Function()? onWrite;
  void clearMemory() => _memory.clear();

  /// A conservative preview until matching disk entries have been loaded.
  int pendingCount(StudioImages images, NaiModel model, String endpoint) {
    if (!model.isV4Family || model.isV5) return 0;
    final keys = <String>{
      for (final image in images.vibes)
        if (image.encodedFor == null) _key(image, model, endpoint),
    };
    return keys.where((key) => !_memory.containsKey(key)).length;
  }

  String _key(StudioImage item, NaiModel model, String endpoint) {
    final digest = _digests[item.bytes] ??= sha256
        .convert(item.bytes)
        .toString();
    return sha256
        .convert(
          utf8.encode(
            '$endpoint|${model.id}|$digest|${item.information.toStringAsFixed(6)}',
          ),
        )
        .toString();
  }

  Future<File> _file(String key) async {
    final dir = directory ?? await getApplicationCacheDirectory();
    return File(p.join(dir.path, 'vibes-v1', '$key.bin'));
  }

  Uint8List _remember(String key, Uint8List bytes) {
    if (_memory.length >= 32) _memory.remove(_memory.keys.first);
    return _memory[key] = bytes;
  }

  Future<Uint8List?> read(
    StudioImage image,
    NaiModel model,
    String endpoint,
  ) async {
    if (image.encodedFor != null) {
      return image.encodedFor == model ? image.bytes : null;
    }
    final key = _key(image, model, endpoint);
    final hit = _memory[key];
    if (hit != null) return hit;
    if (!diskEnabled) return null;
    try {
      final file = await _file(key);
      if (!await file.exists()) return null;
      final data = await file.readAsBytes();
      if (data.length <= 32) return null;
      final vector = Uint8List.sublistView(data, 32);
      final hash = sha256.convert(vector).bytes;
      for (var i = 0; i < hash.length; i++) {
        if (hash[i] != data[i]) return null;
      }
      // Best-effort LRU touch when older than 1 hour so active paid Vibes stay
      // warm without causing excessive metadata writes.
      unawaited(
        file
            .stat()
            .then((stat) {
              final now = DateTime.now();
              if (now.difference(stat.modified) > const Duration(hours: 1)) {
                return file.setLastModified(now);
              }
              return Future<void>.value();
            })
            .catchError((_) {}),
      );
      return _remember(key, vector);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> resolve(
    StudioImage item,
    NaiModel model,
    String endpoint,
    Future<Uint8List> Function() encode,
  ) async {
    final key = _key(item, model, endpoint);
    if (item.encodedFor != null) {
      if (item.encodedFor != model) throw const FormatException();
      return item.bytes;
    }
    return _pending[key] ??= _load(item, model, endpoint, key, encode)
        .whenComplete(() {
          _pending.remove(key);
        });
  }

  Future<Uint8List> _load(
    StudioImage item,
    NaiModel model,
    String endpoint,
    String key,
    Future<Uint8List> Function() encode,
  ) async {
    final previous = await read(item, model, endpoint);
    if (previous != null) return previous;
    final vector = await encode();
    _newEncodings++;
    _remember(key, vector);
    if (!diskEnabled) return vector;
    try {
      final file = await _file(key);
      await file.parent.create(recursive: true);
      final data = BytesBuilder(copy: false)
        ..add(sha256.convert(vector).bytes)
        ..add(vector);
      final tmp = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      try {
        await tmp.writeAsBytes(data.takeBytes(), flush: true);
        await renameFileWithRetry(tmp, file.path);
      } finally {
        if (await tmp.exists()) {
          try {
            await tmp.delete();
          } catch (_) {}
        }
      }
      onWrite?.call();
    } catch (_) {
      // Keep the paid result in memory even if local storage is unavailable.
    }
    return vector;
  }
}
