import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'file_ops.dart';

import '../models/drive_models.dart';
import 'google_drive_service.dart';
import 'image_archive.dart';

typedef DriveImageSave = ({String path, bool created});

/// One mirror per Drive connection. File names alone do not identify an image:
/// Drive allows duplicates, and Windows-safe names can map to the same path.
class DriveImageArchive {
  final _remoteDigests = <String, String>{};
  final _localDigests = <String, ({FileStat stat, String digest})>{};
  final _pending = <(String, String), Future<DriveImageSave>>{};

  static String _digest(Uint8List bytes) => sha256.convert(bytes).toString();
  static Future<String> _fileDigest(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();

  static String _target(String root, DriveCloudImage image) {
    final dirs = image.folderPath
        .replaceAll(r'\', '/')
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '根目录')
        .map(ImageArchiveService.safeSegment);
    // A Drive name is one component even when it contains slashes.
    final name = image.name.replaceAll(RegExp(r'[\\/]'), '_');
    final stem = ImageArchiveService.safeSegment(
      p.posix.basenameWithoutExtension(name),
    );
    final ext = p.posix.extension(name);
    final suffix =
        const {'.png', '.jpeg', '.jpg', '.webp'}.contains(ext.toLowerCase())
        ? ext
        : '.png';
    return p.joinAll([root, 'Drive', ...dirs, '$stem$suffix']);
  }

  Future<DriveImageSave> save({
    required String root,
    required DriveCloudImage image,
    required Future<Uint8List> Function() download,
    required void Function() checkSession,
    required bool zh,
  }) {
    final target = _target(root, image);
    final key = (target, image.thumbCacheKey);
    return _pending.putIfAbsent(
      key,
      () => _save(target, image, download, checkSession, zh).whenComplete(() {
        _pending.remove(key);
      }),
    );
  }

  Future<String> _localDigest(String path, FileStat stat) async {
    final cached = _localDigests[path];
    if (cached != null &&
        cached.stat.size == stat.size &&
        cached.stat.modified == stat.modified &&
        cached.stat.changed == stat.changed) {
      return cached.digest;
    }
    final digest = await compute(_fileDigest, path);
    _localDigests[path] = (stat: stat, digest: digest);
    return digest;
  }

  Future<DriveImageSave> _save(
    String target,
    DriveCloudImage image,
    Future<Uint8List> Function() download,
    void Function() checkSession,
    bool zh,
  ) async {
    final revision = image.thumbCacheKey;
    var expected =
        image.sha256Checksum?.toLowerCase() ?? _remoteDigests[revision];
    Uint8List? bytes;
    Future<void> fetch() async {
      if (bytes != null) return;
      checkSession();
      final data = await download();
      checkSession();
      final digest = data.length <= 65536
          ? _digest(data)
          : await compute(_digest, data);
      if (data.isEmpty ||
          (image.size > 0 && data.length != image.size) ||
          (expected != null && expected != digest)) {
        throw GoogleDriveException(
          zh ? '云端图片大小或校验值不符，请刷新画廊后重试。' : 'Image size or checksum mismatch. Refresh the gallery and retry.',
        );
      }
      bytes = data;
      expected = _remoteDigests[revision] = digest;
    }

    final id = sha256
        .convert(utf8.encode(image.id))
        .toString()
        .substring(0, 12);
    final stem = p.withoutExtension(target);
    final ext = p.extension(target);
    // Check a previous collision copy first, even if the original has moved.
    final alternate = '${stem}_$id$ext';
    for (var i = -1; ; i++) {
      checkSession();
      final path = switch (i) {
        -1 => alternate,
        0 => target,
        1 => alternate,
        _ => '${stem}_${id}_$i$ext',
      };
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        final stat = await File(path).stat();
        if (stat.size > 0 && (image.size <= 0 || stat.size == image.size)) {
          if (expected == null) await fetch();
          if (await _localDigest(path, stat) == expected) {
            checkSession();
            return (path: path, created: false);
          }
        }
      }
      if (i < 0 || type != FileSystemEntityType.notFound) continue;
      await fetch();
      checkSession();
      final file = File(path);
      await file.parent.create(recursive: true);
      final partial = File(
        p.join(file.parent.path, '.nai-${const Uuid().v4()}.part'),
      );
      await partial.create(exclusive: true);
      try {
        await partial.writeAsBytes(bytes!, flush: true);
        checkSession();
        // Keep the reservation and the rename in one event. A racing writer
        // must never have its file silently replaced by rename().
        try {
          file.createSync(exclusive: true);
        } on PathExistsException {
          i--;
          continue;
        }
        try {
          renameFileSyncWithRetry(partial, path);
        } catch (_) {
          try {
            if (file.existsSync() && file.lengthSync() == 0) file.deleteSync();
          } catch (_) {}
          rethrow;
        }
        _localDigests[path] = (stat: await file.stat(), digest: expected!);
        return (path: path, created: true);
      } finally {
        if (await partial.exists()) await partial.delete();
      }
    }
  }
}
