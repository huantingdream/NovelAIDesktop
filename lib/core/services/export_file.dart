import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'file_ops.dart';

/// Finish writing before publishing any user-visible file. Only a name
/// explicitly selected through Save As can replace an existing regular file.
abstract final class ExportFile {
  static Future<File> create(String path, Uint8List bytes) =>
      _write(path, bytes, replace: false);

  static Future<File> selected(String path, Uint8List bytes) async {
    try {
      return await _write(path, bytes, replace: true);
    } on FileSystemException catch (e) {
      // NSSavePanel may grant access only to the chosen file. Let Foundation
      // obtain its own replacement directory in this sandbox case.
      if (!Platform.isMacOS || !{1, 13}.contains(e.osError?.errorCode)) {
        rethrow;
      }
      await const MethodChannel(
        'novelai_desktop/window',
      ).invokeMethod<void>('writeAtomicExport', {'path': path, 'bytes': bytes});
      return File(path);
    }
  }

  static Future<File> _write(
    String path,
    Uint8List bytes, {
    required bool replace,
  }) async {
    final tmp = File(p.join(p.dirname(path), '.nai-${const Uuid().v4()}.part'));
    await tmp.create(exclusive: true);
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      if (replace) {
        final type = await FileSystemEntity.type(path, followLinks: false);
        if (type != FileSystemEntityType.file &&
            type != FileSystemEntityType.notFound) {
          throw const FileSystemException('Invalid export destination');
        }
        return await renameFileWithRetry(tmp, path);
      }
      final stem = p.withoutExtension(path);
      final extension = p.extension(path);
      for (var i = 0; i < 10000; i++) {
        final file = File(i == 0 ? path : '${stem}_$i$extension');
        // Reserve and publish in the same turn, even if two export dialogs
        // complete at the same time.
        try {
          file.createSync(exclusive: true);
        } on PathExistsException {
          continue;
        }
        try {
          return renameFileSyncWithRetry(tmp, file.path);
        } catch (_) {
          try {
            if (file.existsSync() && file.lengthSync() == 0) file.deleteSync();
          } catch (_) {}
          rethrow;
        }
      }
      throw const FileSystemException('No available export filename');
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }
}
