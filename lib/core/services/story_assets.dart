import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/story_models.dart';
import '../platform/desktop_platform.dart';
import 'file_ops.dart';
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
    if (await FileSystemEntity.type(path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const FileSystemException('Invalid story asset link');
    }
    final temporary = File(p.join(root.path, '${const Uuid().v4()}.tmp'));
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await renameFileWithRetry(temporary, path);
    } on FileSystemException {
      // Another import may have just stored the very same original.
      if (await _read(path, digest) == null) rethrow;
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
    await _remember(path);
    return result;
  }

  /// Include old covers that predate illustration IDs. Never identify a
  /// gallery file by its basename or by its gallery / Drive collection key.
  /// Keep each original spelling for rebinding on case-sensitive volumes.
  static Map<String, String> linkedPaths(List<StoryDocument> stories) {
    final paths = <String, String>{};
    for (final doc in stories) {
      if (doc.coverImagePath.isNotEmpty) {
        paths.putIfAbsent(doc.coverImagePath, () => '');
      }
      for (final image in doc.illustrations.where((i) => i.isLocal)) {
        final key = image.imagePath;
        final previous = paths[key] ?? '';
        if (previous.isNotEmpty &&
            image.assetHash.isNotEmpty &&
            previous != image.assetHash) {
          // A conflicting digest must never match a file or be discarded.
          paths[key] = 'conflict';
        } else {
          paths[key] = previous.isEmpty ? image.assetHash : previous;
        }
      }
    }
    return paths;
  }

  /// Match aliases by the actual filesystem path, never by folding case.
  /// Resolve each distinct path once. The original deletion path still has
  /// to pass preserveGalleryImage's checks against linked files and parents.
  static Future<Map<String, Set<String>>> galleryReferences(
    Set<String> targets,
    Iterable<String> linked,
  ) async {
    if (linked.isEmpty) return const {};
    Future<String> resolve(String path) async {
      try {
        return await File(path).resolveSymbolicLinks();
      } on FileSystemException {
        // A missing legacy reference must still match its exact path.
        return path;
      }
    }

    final groups = <String, Set<String>>{};
    final matches = <String, Set<String>>{};
    for (final path in targets) {
      final real = await resolve(path);
      matches[path] = groups.putIfAbsent(real, () => <String>{});
    }
    for (final path in linked) {
      final group = matches[path] ?? groups[await resolve(path)];
      group?.add(path);
    }
    matches.removeWhere((_, paths) => paths.isEmpty);
    return matches;
  }

  /// Rebinding is local bookkeeping. Preserve edit timestamps, anchor, cover
  /// identity and any existing cloud receipt.
  static List<StoryDocument> rebindPaths(
    List<StoryDocument> stories,
    Map<String, StoryAsset> replacements,
  ) {
    if (replacements.isEmpty) return stories;
    StoryAsset? find(String path) => path.isEmpty ? null : replacements[path];
    return [
      for (final doc in stories)
        if (find(doc.coverImagePath) != null ||
            doc.illustrations.any((i) => find(i.imagePath) != null))
          doc.copyWith(
            coverImagePath: find(doc.coverImagePath)?.path,
            illustrations: [
              for (final image in doc.illustrations)
                if (find(image.imagePath) case final asset?)
                  image.copyWith(imagePath: asset.path, assetHash: asset.hash)
                else
                  image,
            ],
          )
        else
          doc,
    ];
  }

  // Reject linked subdirectories as well as a linked file. The system may
  // alias /var outside the app container, so stop at the app-owned root.
  static Future<bool> _plainParents(String path, String root) async {
    if (p.split(path).contains('..')) return false;
    var dir = p.dirname(path);
    final within = root.isNotEmpty && p.isWithin(root, path);
    while (true) {
      if (await FileSystemEntity.type(dir, followLinks: false) !=
          FileSystemEntityType.directory) {
        return false;
      }
      if (!within || p.equals(dir, root)) return true;
      final parent = p.dirname(dir);
      if (dir == parent) return false;
      dir = parent;
    }
  }

  /// Before removing a gallery original, make sure the story can be read
  /// independently from the newly written, content-addressed file.
  Future<StoryAsset> preserveGalleryImage(
    String path,
    String expected,
    String galleryRoot,
  ) async {
    final root = await storage.storyAssetDirectory();
    if (!await _plainParents(path, galleryRoot) ||
        p.isWithin(root.path, path)) {
      throw const FileSystemException('Invalid gallery source');
    }
    final bytes = await _read(path, expected);
    if (bytes == null) throw const FileSystemException('Missing story image');
    final asset = await save(bytes);
    if (await FileSystemEntity.identical(path, asset.path) ||
        await _read(asset.path, asset.hash) == null) {
      throw const FileSystemException('Story image copy failed');
    }
    return asset;
  }

  static final _iosGallery = RegExp(
    r'/Containers/Data/Application/[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}/Documents/NovelAI/Output/',
  );

  /// iOS may change the sandbox UUID on update. Only rebase the full
  /// app-relative path or a verified, content-addressed story original.
  Future<List<StoryDocument>> restoreImagePaths(
    List<StoryDocument> stories,
    String galleryRoot,
  ) async {
    if (!DesktopPlatform.isIOS) return stories;
    final changes = <String, StoryAsset>{};
    String? managedRoot;
    for (final entry in linkedPaths(stories).entries) {
      final old = entry.key;
      var expected = entry.value;
      String path;
      String root;
      try {
        if (p.basename(p.dirname(old)) == 'StoryAssets') {
          final hash = p.basenameWithoutExtension(old);
          if (!_digest.hasMatch(hash) ||
              expected.isNotEmpty && hash != expected) {
            continue;
          }
          expected = hash;
          root = managedRoot ??= (await storage.storyAssetDirectory()).path;
          path = p.join(root, p.basename(old));
        } else {
          final match = _iosGallery.firstMatch(old);
          if (match == null ||
              _iosGallery.firstMatch('$galleryRoot/')?.end !=
                  galleryRoot.length + 1) {
            continue;
          }
          root = galleryRoot;
          path = p.join(root, old.substring(match.end));
        }
        if (old == path ||
            p.extension(path).isEmpty ||
            !p.isWithin(root, path) ||
            await FileSystemEntity.type(old, followLinks: false) !=
                FileSystemEntityType.notFound ||
            !await _plainParents(path, root)) {
          continue;
        }
        if (await _read(path, expected) == null) continue;
        changes[old] = (
          path: path,
          hash: expected,
          extension: p.extension(path).substring(1),
        );
      } on Exception {
        // A missing or unreadable picture must never block opening the book.
      }
    }
    return rebindPaths(stories, changes);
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
