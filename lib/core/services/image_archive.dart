import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/gallery_models.dart';
import '../models/prompt_models.dart';
import 'png_metadata.dart';

class ImageArchiveService {
  final Map<String, ({int modifiedMs, ParsedPngMeta? meta})> _metaCache = {};

  static String safeSegment(String input) {
    final cleaned = input
        .replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'^\.+|[. ]+$'), '')
        .trim()
        .replaceFirstMapped(
          RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false),
          (m) => '_${m.group(1)}${m.group(2)}',
        );
    if (cleaned.isEmpty) return '_';
    return cleaned.length > 72 ? cleaned.substring(0, 72) : cleaned;
  }

  /// Resolves relative archive path from templates like `{date}/{preset}` and
  /// `{time}_seed{seed}_{index}`.
  static String buildRelativePath({
    required String dirTemplate,
    required String fileTemplate,
    required DateTime when,
    required String presetName,
    required String batchId,
    required int index,
    required int? seed,
    String ext = 'png',
  }) {
    String pad(int v) => v.toString().padLeft(2, '0');
    final tags = <String, String>{
      'date': '${when.year}-${pad(when.month)}-${pad(when.day)}',
      'time': '${pad(when.hour)}${pad(when.minute)}${pad(when.second)}',
      'seed': seed?.toString() ?? 'NA',
      'preset': safeSegment(presetName.trim().isEmpty ? '默认' : presetName),
      'id': batchId.length > 10 ? batchId.substring(0, 10) : batchId,
      'index': pad(index + 1),
    };

    String fill(String raw) {
      final replaced = raw.replaceAllMapped(
        RegExp(r'\{(\w+)\}'),
        (m) => tags[m.group(1)] ?? '_',
      );
      return safeSegment(replaced);
    }

    final dirSegments = dirTemplate
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .map(fill)
        .toList();
    final fileName = '${fill(fileTemplate)}.$ext';
    return p.joinAll([...dirSegments, fileName]);
  }

  Future<String> resolveDefaultRootDir() async {
    if (Platform.isAndroid) {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        return p.join(ext.path, 'NovelAI', 'Output');
      }
    }
    final docs = await getApplicationDocumentsDirectory();
    if (Platform.isIOS) {
      return p.join(docs.path, 'NovelAI', 'Output');
    }
    return p.join(docs.path, 'NovelAIDesktop', 'Output');
  }

  Future<String> savePng({
    required Uint8List bytes,
    required ArchiveConfig config,
    required DateTime when,
    required String presetName,
    required String batchId,
    required int index,
    required int? seed,
    String? overrideDirTemplate,
    String? overrideFileTemplate,
  }) async {
    final root = config.saveRootDir.trim().isEmpty
        ? await resolveDefaultRootDir()
        : config.saveRootDir.trim();

    final rel = buildRelativePath(
      dirTemplate: overrideDirTemplate ?? config.dirTemplate,
      fileTemplate: overrideFileTemplate ?? config.fileTemplate,
      when: when,
      presetName: presetName,
      batchId: batchId,
      index: index,
      seed: seed,
    );

    var targetPath = p.join(root, rel);
    final dir = Directory(p.dirname(targetPath));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    var suffixIdx = 1;
    while (true) {
      try {
        // Reserve the filename atomically. A manual save can overlap a batch
        // save using the same template, even within the same isolate.
        await File(targetPath).create(exclusive: true);
        break;
      } on PathExistsException {
        final base = p.withoutExtension(p.join(root, rel));
        final ext = p.extension(targetPath);
        targetPath = '${base}_$suffixIdx$ext';
        suffixIdx++;
      }
    }

    await File(targetPath).writeAsBytes(bytes, flush: true);
    return targetPath;
  }

  void forgetMetadata(String path) => _metaCache.remove(path);
  void clearMetadataCache() => _metaCache.clear();

  /// Fast phase-1 scan: lists image files without blocking on full PNG reads,
  /// reusing cached metadata where available for instant gallery rendering.
  Future<List<GalleryItem>> scanGallery({
    required String rootDir,
    required Set<String> favoritePaths,
    int limit = 600,
  }) async {
    final dir = Directory(rootDir);
    if (!await dir.exists()) return const [];

    final files = <File>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final ext = p.extension(entity.path).toLowerCase();
        if (ext == '.png' ||
            ext == '.webp' ||
            ext == '.jpg' ||
            ext == '.jpeg') {
          files.add(entity);
        }
      }
    }

    final stats = <({File file, FileStat stat})>[];
    for (final f in files) {
      try {
        final s = await f.stat();
        stats.add((file: f, stat: s));
      } catch (_) {}
    }
    stats.sort((a, b) => b.stat.modified.compareTo(a.stat.modified));

    return stats.take(limit).map((entry) {
      final filePath = entry.file.path;
      final relDir = p.relative(p.dirname(filePath), from: rootDir);
      final modMs = entry.stat.modified.millisecondsSinceEpoch;
      final cached = _metaCache[filePath];
      final meta = (cached != null && cached.modifiedMs == modMs)
          ? cached.meta
          : null;

      return GalleryItem(
        path: filePath,
        fileName: p.basename(filePath),
        folderName: relDir == '.' ? '根目录' : relDir,
        modifiedAt: entry.stat.modified,
        fileSize: entry.stat.size,
        isFavorite: favoritePaths.contains(filePath),
        meta: meta,
      );
    }).toList();
  }

  /// Phase-2 lazy loader: parses and caches PNG metadata on demand.
  Future<ParsedPngMeta?> loadMetadataLazy(String filePath) async {
    if (p.extension(filePath).toLowerCase() != '.png') return null;
    final file = File(filePath);
    if (!await file.exists()) return null;
    final stat = await file.stat();
    final modMs = stat.modified.millisecondsSinceEpoch;
    final cached = _metaCache[filePath];
    if (cached != null && cached.modifiedMs == modMs) {
      return cached.meta;
    }
    if (stat.size > 32 * 1024 * 1024) return null;
    try {
      final bytes = await file.readAsBytes();
      final parsed = await compute(PngMetadataParser.tryParse, bytes);
      _metaCache[filePath] = (modifiedMs: modMs, meta: parsed);
      return parsed;
    } catch (_) {
      return null;
    }
  }
}
