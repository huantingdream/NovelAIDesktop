import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../platform/desktop_platform.dart';
import 'export_file.dart';
import 'image_archive.dart';

class PickedBinaryFile {
  const PickedBinaryFile({
    required this.name,
    required this.path,
    required this.bytes,
  });

  final String name;
  final String path;
  final Uint8List bytes;
}

class PickedTextFile {
  const PickedTextFile({
    required this.name,
    required this.path,
    required this.content,
  });

  final String name;
  final String path;
  final String content;
}

class SavedTextFileResult {
  const SavedTextFileResult({
    required this.path,
    required this.savedToAppStorage,
  });

  final String path;
  final bool savedToAppStorage;
}

class FileSizeExceeded implements Exception {
  const FileSizeExceeded(this.limit);
  final int limit;

  @override
  String toString() => 'File exceeds the size limit ($limit bytes).';
}

/// Uses native streaming for Android content URIs and file_selector on other
/// platforms. Mobile exports are saved in app-managed storage for sharing.
class FileTransferService {
  FileTransferService._();
  static const _channel = MethodChannel('novelai_desktop/window');
  static const _maxBatchBytes = 96 * 1024 * 1024;

  static bool exceedsAndroidImportLimit(String text) =>
      text.length > _maxBatchBytes ~/ 3 &&
      utf8.encode(text).length > _maxBatchBytes;

  static const XTypeGroup pngTypeGroup = XTypeGroup(
    label: 'PNG',
    extensions: ['png'],
    mimeTypes: ['image/png'],
    uniformTypeIdentifiers: ['public.png'],
  );

  static const XTypeGroup jsonTypeGroup = XTypeGroup(
    label: 'JSON',
    extensions: ['json'],
    mimeTypes: ['application/json', 'text/plain'],
    uniformTypeIdentifiers: ['public.json', 'public.plain-text'],
  );

  static const XTypeGroup storyTextTypeGroup = XTypeGroup(
    label: 'Markdown / Text',
    extensions: ['md', 'markdown', 'txt'],
    mimeTypes: ['text/markdown', 'text/plain'],
    uniformTypeIdentifiers: [
      'net.daringfireball.markdown',
      'public.plain-text',
      'public.utf8-plain-text',
    ],
  );

  static bool isContentUri(String path) =>
      path.trim().toLowerCase().startsWith('content://');

  static String resolveDisplayName(XFile file) {
    final name = file.name.trim();
    if (name.isNotEmpty) return name;
    final path = file.path.trim();
    if (path.isNotEmpty && !isContentUri(path)) {
      return p.basename(path);
    }
    return 'file';
  }

  /// Keeps temporary Android files alive only for [read]. Android's standard
  /// picker reads the full selection before Dart can enforce size limits.
  static Future<T> withPickedFiles<T>({
    required List<XTypeGroup> acceptedTypeGroups,
    required Future<T> Function(List<XFile> files) read,
    int maxFiles = 1,
    int? maxBytes,
    int? maxTotalBytes,
    Map<String, int> extensionLimits = const {},
  }) async {
    Future<T> checked(List<XFile> files) async {
      if (files.length > maxFiles) throw const FormatException();
      var total = 0;
      for (final file in files) {
        final ext = p.extension(resolveDisplayName(file)).toLowerCase();
        final limit =
            (ext.isEmpty ? null : extensionLimits[ext.substring(1)]) ??
            maxBytes;
        if (limit == null && maxTotalBytes == null) continue;
        final size = await file.length();
        if (limit != null && size > limit) throw FileSizeExceeded(limit);
        total += size;
        if (maxTotalBytes != null && total > maxTotalBytes) {
          throw FileSizeExceeded(maxTotalBytes);
        }
      }
      return read(files);
    }

    if (Platform.isAndroid) {
      return withAndroidDocuments(
        cache: await getTemporaryDirectory(),
        mimeTypes: {for (final group in acceptedTypeGroups) ...?group.mimeTypes}
            .toList(),
        maxFiles: maxFiles,
        maxBytes: maxBytes ?? 32 * 1024 * 1024,
        maxTotalBytes: maxTotalBytes ?? _maxBatchBytes,
        extensionLimits: extensionLimits,
        read: checked,
      );
    }
    if (maxFiles == 1) {
      final file = await openFile(acceptedTypeGroups: acceptedTypeGroups);
      return checked([?file]);
    }
    return checked(await openFiles(acceptedTypeGroups: acceptedTypeGroups));
  }

  static Future<T> withAndroidDocuments<T>({
    required Directory cache,
    required List<String> mimeTypes,
    required int maxFiles,
    required int maxBytes,
    required int maxTotalBytes,
    required Map<String, int> extensionLimits,
    required Future<T> Function(List<XFile>) read,
  }) async {
    final dir = await cache.createTemp('nai-import-');
    try {
      final paths = await _channel.invokeListMethod<String>('pickDocuments', {
        'directory': dir.path,
        'mimeTypes': mimeTypes,
        'maxFiles': maxFiles,
        'maxBytes': maxBytes,
        'maxTotalBytes': maxTotalBytes,
        'extensionLimits': extensionLimits,
      });
      return await read([
        for (final path in paths ?? const <String>[]) XFile(path),
      ]);
    } on PlatformException catch (error) {
      if (error.code == 'too_large' && error.details is int) {
        throw FileSizeExceeded(error.details as int);
      }
      rethrow;
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }

  static Future<PickedBinaryFile?> pickBinaryFile({
    required List<XTypeGroup> acceptedTypeGroups,
    int? maxBytes,
    Map<String, int> extensionLimits = const {},
  }) => withPickedFiles(
    acceptedTypeGroups: acceptedTypeGroups,
    maxBytes: maxBytes,
    extensionLimits: extensionLimits,
    read: (files) async {
      if (files.isEmpty) return null;
      final file = files.single;
      return PickedBinaryFile(
        name: resolveDisplayName(file),
        path: file.path,
        bytes: await file.readAsBytes(),
      );
    },
  );

  static Future<PickedTextFile?> pickTextFile({
    required List<XTypeGroup> acceptedTypeGroups,
    bool strictUtf8 = false,
  }) async {
    final file = await pickBinaryFile(
      acceptedTypeGroups: acceptedTypeGroups,
      maxBytes: Platform.isAndroid ? _maxBatchBytes : null,
    );
    if (file == null) return null;
    return PickedTextFile(
      name: file.name,
      path: file.path,
      content: utf8.decode(file.bytes, allowMalformed: !strictUtf8),
    );
  }

  /// Sends a path to the platform share sheet, never the document body.
  static Future<bool> shareExport(String path) async {
    if (!DesktopPlatform.isMobile) return false;
    try {
      return await _channel.invokeMethod<bool>('shareExport', path) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Picks a writable POSIX directory on desktop platforms.
  /// Returns `null` on mobile or if the OS returns a non-POSIX `content://` URI.
  static Future<String?> pickWritableDirectory() async {
    if (DesktopPlatform.isMobile) return null;
    try {
      final path = await getDirectoryPath();
      if (path == null || path.trim().isEmpty || isContentUri(path)) {
        return null;
      }
      return path.trim();
    } on UnimplementedError {
      return null;
    } on UnsupportedError {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Saves a UTF-8 text file via native Save Dialog on desktop, or directly
  /// into `<fallbackRootDir>/<mobileSubdir>/<suggestedName>` on mobile (and as
  /// fallback if `getSaveLocation` is unimplemented).
  static Future<SavedTextFileResult?> saveTextFile({
    required String suggestedName,
    required List<XTypeGroup> acceptedTypeGroups,
    required String content,
    required String fallbackRootDir,
    String mobileSubdir = 'Exports',
  }) async {
    if (!DesktopPlatform.isMobile) {
      try {
        final location = await getSaveLocation(
          suggestedName: suggestedName,
          acceptedTypeGroups: acceptedTypeGroups,
        );
        if (location == null) return null;
        await ExportFile.selected(location.path, utf8.encode(content));
        return SavedTextFileResult(
          path: location.path,
          savedToAppStorage: false,
        );
      } on UnimplementedError {
        // Fall through to app-managed export directory below.
      } on UnsupportedError {
        // Fall through to app-managed export directory below.
      } on MissingPluginException {
        // Fall through to app-managed export directory below.
      }
    }

    final ext = p.extension(suggestedName);
    final rawBase = p.basenameWithoutExtension(suggestedName);
    final safeBase = ImageArchiveService.safeSegment(rawBase);
    final safeFileName = '$safeBase${ext.isEmpty ? "" : ext}';
    var root = fallbackRootDir;
    if (Platform.isAndroid && await getExternalStorageDirectory() == null) {
      root = p.join((await getApplicationSupportDirectory()).path, 'Books');
    }
    final targetDir = Directory(p.join(root, mobileSubdir));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final file = await ExportFile.create(
      p.join(targetDir.path, safeFileName),
      utf8.encode(content),
    );
    return SavedTextFileResult(path: file.path, savedToAppStorage: true);
  }

  /// Opens the native mobile share sheet for a file previously saved under the
  /// app-managed `Books/` export folder.
  static Future<bool> shareBookFile(String fileName) async {
    if (!DesktopPlatform.isMobile || fileName.isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('shareBook', fileName) ?? false;
    } catch (_) {
      return false;
    }
  }
}
