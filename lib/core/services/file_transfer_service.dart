import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../platform/desktop_platform.dart';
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

/// Cross-platform file selection & saving helper that avoids mobile pitfalls:
/// 1. Supplies `extensions`, `mimeTypes`, AND `uniformTypeIdentifiers` on every
///    [XTypeGroup] so `file_selector_ios` never throws `ArgumentError` and
///    `file_selector_android` matches MIME filters reliably.
/// 2. Reads content through `XFile.readAsBytes()` / `XFile.readAsString()`
///    instead of `File(xfile.path)` which fails on Android `content://` URIs.
/// 3. Falls back cleanly to app-managed storage on mobile where
///    `getSaveLocation()` / `getDirectoryPath()` are unimplemented or return
///    non-POSIX SAF URIs.
class FileTransferService {
  FileTransferService._();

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

  static Future<PickedBinaryFile?> pickBinaryFile({
    required List<XTypeGroup> acceptedTypeGroups,
  }) async {
    final file = await openFile(acceptedTypeGroups: acceptedTypeGroups);
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    return PickedBinaryFile(
      name: resolveDisplayName(file),
      path: file.path,
      bytes: bytes,
    );
  }

  static Future<PickedTextFile?> pickTextFile({
    required List<XTypeGroup> acceptedTypeGroups,
  }) async {
    final file = await openFile(acceptedTypeGroups: acceptedTypeGroups);
    if (file == null) return null;
    String content;
    try {
      content = await file.readAsString();
    } catch (_) {
      final bytes = await file.readAsBytes();
      content = utf8.decode(bytes, allowMalformed: true);
    }
    return PickedTextFile(
      name: resolveDisplayName(file),
      path: file.path,
      content: content,
    );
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
        await File(location.path).writeAsString(content, flush: true);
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
    final targetDir = Directory(p.join(fallbackRootDir, mobileSubdir));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    var targetPath = p.join(targetDir.path, safeFileName);
    var suffix = 1;
    while (await File(targetPath).exists()) {
      targetPath = p.join(
        targetDir.path,
        '${safeBase}_$suffix${ext.isEmpty ? "" : ext}',
      );
      suffix++;
    }
    await File(targetPath).writeAsString(content, flush: true);
    return SavedTextFileResult(path: targetPath, savedToAppStorage: true);
  }
}
