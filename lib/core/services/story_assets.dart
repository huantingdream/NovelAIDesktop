import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/story_models.dart';
import 'storage_service.dart';
import 'story_book_files.dart';

typedef StoryAsset = ({String hash, String path, String extension});

/// Managed originals live alongside the database, outside thumbnail and
/// gallery caches. Only a locally calculated digest becomes a file name.
class StoryAssets {
  StoryAssets(this.storage);
  final StorageService storage;

  static final _digest = RegExp(r'^[a-f0-9]{64}$');
  static String hash(Uint8List bytes) => sha256.convert(bytes).toString();
  static Future<String> _hash(Uint8List bytes) => bytes.length >= 512 * 1024
      ? compute(hash, bytes)
      : Future.value(hash(bytes));

  // Avoid re-reading a large illustrated library at every automatic sync.
  // Export still verifies the bytes, even if the file timestamp is unchanged.
  final _verified = <String, FileStat>{};

  Future<StoryAsset?> unchanged(StoryIllustration image) async {
    if (!image.isCloud ||
        !image.isLocal ||
        !_digest.hasMatch(image.assetHash)) {
      return null;
    }
    final prev = _verified[image.imagePath];
    if (prev == null) return null;
    final ext = p.extension(image.imagePath);
    if (!const {'.png', '.jpg', '.webp', '.gif'}.contains(ext) ||
        p.basename(image.imagePath) != '${image.assetHash}$ext') {
      return null;
    }
    final stat = await File(image.imagePath).stat();
    if (stat.type != FileSystemEntityType.file ||
        stat.size != prev.size ||
        stat.changed != prev.changed ||
        stat.modified != prev.modified) {
      _verified.remove(image.imagePath);
      return null;
    }
    return (
      hash: image.assetHash,
      path: image.imagePath,
      extension: ext.substring(1),
    );
  }

  Future<void> _remember(String path) async {
    if (_verified.length >= 4096) _verified.remove(_verified.keys.first);
    _verified[path] = await File(path).stat();
  }

  Future<Directory> _root() async {
    final dir = await storage.storyAssetDirectory();
    if (await FileSystemEntity.type(dir.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      await dir.create(recursive: true);
    }
    if (await FileSystemEntity.type(dir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('Invalid story asset folder');
    }
    return dir;
  }

  static Future<Uint8List?> _read(String path, String expected) async {
    if (path.isEmpty) return null;
    try {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final file = File(path);
      final size = await file.length();
      if (size <= 0 || size > StoryBookFiles.maxPictureBytes) return null;
      final data = BytesBuilder(copy: false);
      await for (final block in file.openRead(0, size)) {
        data.add(block);
      }
      final bytes = data.takeBytes();
      if (bytes.length != size ||
          expected.isNotEmpty && await _hash(bytes) != expected) {
        return null;
      }
      BookPicture.validate(bytes);
      return bytes;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<Uint8List?> read(StoryIllustration image) async {
    final expected = image.assetHash;
    if (expected.isNotEmpty && !_digest.hasMatch(expected)) return null;
    final direct = await _read(image.imagePath, expected);
    if (direct != null || expected.isEmpty) return direct;
    final root = await _root();
    for (final ext in const ['png', 'jpg', 'webp', 'gif']) {
      final file = p.join(root.path, '$expected.$ext');
      if (file == image.imagePath) continue;
      final found = await _read(file, expected);
      if (found != null) return found;
    }
    return null;
  }

  Future<StoryAsset> save(Uint8List bytes, {String expected = ''}) async {
    final extension = BookPicture.validate(bytes);
    final digest = await _hash(bytes);
    if (expected.isNotEmpty && digest != expected) {
      throw const FormatException('Mismatched story image');
    }
    final root = await _root();
    final path = p.join(root.path, '$digest.$extension');
    final result = (hash: digest, path: path, extension: extension);
    if (await _read(path, digest) != null) {
      await _remember(path);
      return result;
    }
    final temporary = File(p.join(root.path, '${const Uuid().v4()}.tmp'));
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(path);
    } on FileSystemException {
      // Another import may have just stored the very same original.
      if (await _read(path, digest) == null) rethrow;
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    await _remember(path);
    return result;
  }
}

/// Maintain chapter-local UTF-16 anchors when text moves. For a repartition
/// of unchanged prose the absolute position unambiguously identifies the new
/// chapter. Moving a chapter intact leaves all its local offsets alone.
List<StoryIllustration> reanchorStoryImages(
  StoryBook before,
  StoryBook after,
  List<StoryIllustration> images,
  int stamp,
) {
  if (images.isEmpty ||
      identical(before.chapters, after.chapters) ||
      after.chapters.isEmpty) {
    return images;
  }
  final original = {for (final c in before.chapters) c.id: c};
  final chapters = {for (final c in after.chapters) c.id: c};
  late final repartitioned =
      before.chapters.length != after.chapters.length ||
      chapters.keys.any((key) => !original.containsKey(key));
  late final sameText = repartitioned && before.content == after.content;
  final shifts = <String, ({int start, int end, int delta})>{};
  ({int start, int end, int delta}) change(String a, String b) {
    var start = 0;
    while (start < a.length &&
        start < b.length &&
        a.codeUnitAt(start) == b.codeUnitAt(start)) {
      start++;
    }
    var end = a.length, tail = b.length;
    while (end > start &&
        tail > start &&
        a.codeUnitAt(end - 1) == b.codeUnitAt(tail - 1)) {
      end--;
      tail--;
    }
    return (start: start, end: end, delta: b.length - a.length);
  }

  StoryIllustration move(StoryIllustration image) {
    final source = original[image.chapterId];
    if (image.coverOnly || source == null) return image;
    var target = chapters[source.id];
    var offset = image.offset;
    if (target?.text == source.text) return image;
    if (sameText) {
      final absolute =
          before.startOf(source.id) +
          (offset < 0
              ? source.text.length
              : offset.clamp(0, source.text.length));
      target = after.atOffset(
        absolute > 0 &&
                (offset < 0 || offset == source.text.length && offset > 0)
            ? absolute - 1
            : absolute,
      );
      final relative = absolute - after.startOf(target.id);
      offset = offset < 0 && relative == target.text.length ? -1 : relative;
    } else if (target == null) {
      // Keep detached art available from the book after chapter deletion.
      offset = -1;
    } else if (offset >= 0) {
      final edit = shifts.putIfAbsent(
        source.id,
        () => change(source.text, target!.text),
      );
      if (offset > edit.start) {
        offset = offset >= edit.end
            ? offset + edit.delta
            : edit.end + edit.delta;
      }
      offset = offset.clamp(0, target.text.length);
    }
    final id = target?.id ?? '';
    if (id == image.chapterId && offset == image.offset) return image;
    return image.copyWith(
      chapterId: id,
      offset: offset,
      updatedAtMs: stamp > image.updatedAtMs ? stamp : image.updatedAtMs + 1,
    );
  }

  return images.map(move).toList();
}
