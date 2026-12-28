part of 'app_controller.dart';

/// A text edit saves placement only. Undoing an append also removes its new
/// pictures, without rolling back unrelated attachments made subsequently.
typedef _StoryEdit = ({
  StoryBook book,
  String chapterId,
  List<StoryIllustration> pictures,
  Set<String> appended,
  String cover,
  String layoutId,
  bool artOnly,
});

extension StoryMedia on AppController {
  /// No gallery original (or generated cloud copy) is removed until all
  /// affected stories have a verified independent copy and a durable binding.
  Future<T> _withStoryImagesPreserved<T>(
    Set<String> paths,
    Future<T> Function() remove,
  ) async {
    if (paths.isEmpty) return remove();
    final locked = paths.map(p.canonicalize).toSet();
    final failure = GoogleDriveException(
      strings.zh ? '未能安全保存故事插图或封面，已保留原图。请检查文件和剩余空间后重试。' : 'Could not safely save the story images or covers. Originals kept. Check the files and free space, then retry.',
    );
    if (locked.any(_deletingGalleryPaths.contains)) throw failure;
    _deletingGalleryPaths.addAll(locked);
    try {
      try {
        final linked = StoryAssets.linkedPaths(_stories);
        final matches = await StoryAssets.galleryReferences(paths, linked.keys);
        final aliases = matches.values
            .expand((keys) => keys)
            .map(p.canonicalize)
            .toSet()
            .difference(locked);
        if (aliases.any(_deletingGalleryPaths.contains)) throw failure;
        locked.addAll(aliases);
        _deletingGalleryPaths.addAll(aliases);
        final assets = <String, StoryAsset>{};
        final sources = <String, FileStat>{};
        for (final entry in matches.entries) {
          final digests = entry.value.map((key) => linked[key]!).toSet()
            ..remove('');
          if (digests.length > 1) throw failure;
          sources[entry.key] = await File(entry.key).stat();
          final copy = await _storyAssets.preserveGalleryImage(
            entry.key,
            digests.firstOrNull ?? '',
            effectiveSaveRootDir,
          );
          for (final key in entry.value) {
            assets[key] = copy;
          }
        }
        if (assets.isNotEmpty) {
          if (_disposed) throw failure;
          flushStoryEdits?.call();
          final before = _stories;
          final latest = StoryAssets.linkedPaths(before);
          for (final entry in assets.entries) {
            final expected = latest[entry.key] ?? '';
            if (expected.isNotEmpty && expected != entry.value.hash) {
              throw failure;
            }
          }
          final moved = StoryAssets.rebindPaths(before, assets);
          _stories = moved;
          try {
            await _persist(reportFailure: true);
          } catch (_) {
            if (identical(_stories, moved)) _stories = before;
            rethrow;
          } finally {
            _notifyIfAlive();
          }
          if (StoryAssets.linkedPaths(_stories).keys
              .any((key) => assets.containsKey(key) || paths.contains(key))) {
            throw failure;
          }
          for (final entry in sources.entries) {
            final stat = await File(entry.key).stat();
            final old = entry.value;
            if (stat.type != FileSystemEntityType.file ||
                stat.size != old.size ||
                stat.changed != old.changed ||
                stat.modified != old.modified ||
                await FileSystemEntity.type(entry.key, followLinks: false) !=
                    FileSystemEntityType.file) {
              throw failure;
            }
          }
        }
        if (_disposed || _saveFailed && !await saveNow()) throw failure;
      } catch (_) {
        throw failure;
      }
      return await remove();
    } finally {
      _deletingGalleryPaths.removeAll(locked);
    }
  }

  Future<Uint8List?> readPortrait(String storyId, String id) async {
    final doc = _stories.where((s) => s.id == storyId).firstOrNull;
    final image = doc?.illustrations
        .where((i) => i.id == id && i.isPortrait)
        .firstOrNull;
    if (image == null) return null;
    return _storyAssets.read(image);
  }

  /// Portraits share the book's verified asset store and Drive transfer path.
  /// Both IDs matter: a duplicated book can have the same lore entry IDs.
  Future<StoryIllustration?> attachLorePortrait({
    required String storyId,
    required String entryId,
    Uint8List? bytes,
    String imagePath = '',
    String cloudFileId = '',
  }) async {
    LorebookEntry? findEntry() => _stories
        .where((s) => s.id == storyId)
        .firstOrNull
        ?.lorebook
        .where((e) => e.id == entryId)
        .firstOrNull;
    if (entryId.isEmpty || findEntry() == null || _disposed) return null;
    final store = _storyAssets;
    final source = StoryIllustration(
      id: '',
      imagePath: imagePath,
      cloudFileId: cloudFileId,
    );
    final session = _drive;
    final original =
        bytes ??
        await store.read(source) ??
        await _getStoryOriginal(source, session);
    final asset = await store.save(original);
    final entry = findEntry();
    if (_disposed ||
        entry == null ||
        source.isCloud && !_sameSyncSession(session)) {
      return null;
    }
    final index = _stories.indexWhere((s) => s.id == storyId);
    final story = _stories[index];
    final duplicate = story
        .portraitsFor(entryId)
        .where((i) => i.assetHash == asset.hash)
        .firstOrNull;
    if (duplicate != null && duplicate.imagePath == asset.path) {
      return duplicate;
    }
    final stamp = AppController._nextEdit(story.updatedAtMs);
    final portrait = StoryIllustration(
      id: duplicate?.id ?? AppController._uuid.v4(),
      loreEntryId: entryId,
      imagePath: asset.path,
      assetHash: asset.hash,
      cloudFileId: duplicate?.cloudFileId ?? cloudFileId,
      caption: entry.name,
      createdAtMs: duplicate?.createdAtMs ?? stamp,
      updatedAtMs: stamp,
    );
    _replaceStoryArt(
      index,
      story.copyWith(
        illustrations: [
          portrait,
          ...story.illustrations.where((i) => i.id != portrait.id),
        ],
        updatedAtMs: stamp,
      ),
    );
    return portrait;
  }

  _StoryEdit _bookEdit(
    StoryBook book,
    Set<String> appended,
    String layoutId,
    bool artOnly,
  ) => (
    book: book,
    chapterId: activeChapterId,
    pictures: activeStory.illustrations,
    appended: appended,
    cover: activeStory.coverIllustrationId,
    layoutId: layoutId,
    artOnly: artOnly,
  );

  StoryDocument _restoreEdit(_StoryEdit edit) {
    final doc = activeStory;
    final book = edit.artOnly ? doc.book : _restoreBook(edit.book);
    if (!edit.artOnly &&
        activeChapterId.isNotEmpty &&
        book.chapters.length != doc.book.chapters.length &&
        book.chapter(edit.chapterId) != null) {
      _storyProgress[doc.id] = storyProgress.select(edit.chapterId);
    }
    final now = AppController._nextEdit(doc.updatedAtMs);
    final original = {for (final image in edit.pictures) image.id: image};
    final deleted = {...doc.deletedIllustrations};
    final images = <StoryIllustration>[];
    for (final image in reanchorStoryImages(
      doc.book,
      book,
      doc.illustrations,
      now,
    )) {
      final saved = original[image.id];
      if (saved == null && edit.appended.contains(image.id)) {
        deleted[image.id] = max(now, image.updatedAtMs + 1);
        continue;
      }
      if (saved != null && edit.layoutId == image.id) {
        images.add(
          image.copyWith(
            chapterId: saved.chapterId,
            offset: saved.offset,
            widthPercent: saved.widthPercent,
            alignment: saved.alignment,
            coverOnly: saved.coverOnly,
            caption: saved.caption,
            updatedAtMs: max(now, image.updatedAtMs + 1),
          ),
        );
        continue;
      }
      images.add(
        saved == null ||
                saved.chapterId == image.chapterId &&
                    saved.offset == image.offset
            ? image
            : image.copyWith(
                chapterId: saved.chapterId,
                offset: saved.offset,
                updatedAtMs: max(now, image.updatedAtMs + 1),
              ),
      );
    }
    final restored = <StoryIllustration>[];
    for (final image in edit.pictures) {
      if (edit.appended.contains(image.id) && deleted.containsKey(image.id)) {
        restored.add(
          image.copyWith(updatedAtMs: max(now, deleted.remove(image.id)! + 1)),
        );
      }
    }
    images.insertAll(edit.artOnly ? 0 : images.length, restored);
    final id =
        edit.appended.contains(doc.coverIllustrationId) ||
            doc.coverIllustrationId.isEmpty
        ? edit.cover
        : doc.coverIllustrationId;
    final cover = images.where((image) => image.id == id).firstOrNull;
    return doc.copyWith(
      book: book,
      illustrations: images,
      deletedIllustrations: deleted,
      coverIllustrationId: cover?.id ?? '',
      coverImagePath: cover?.imagePath ?? '',
      updatedAtMs: now,
    );
  }

  /// Change only this placement, even when several placements share a file.
  bool updateStoryIllustration(
    String storyId,
    String illustrationId, {
    String? chapterId,
    int? offset,
    int? widthPercent,
    String? alignment,
    String? caption,
  }) {
    if (_isGeneratingStory || activeStory.id != storyId) return false;
    final story = activeStory;
    final i = story.illustrations.indexWhere((e) => e.id == illustrationId);
    if (i < 0) return false;
    final image = story.illustrations[i];
    if (image.isPortrait) return false;
    final moving = chapterId != null || offset != null;
    final chapter = story.book.chapter(chapterId ?? image.chapterId);
    if (moving && chapter == null) return false;
    final stamp = AppController._nextEdit(
      max(image.updatedAtMs, story.updatedAtMs),
    );
    final next = image.copyWith(
      widthPercent: widthPercent,
      alignment: alignment,
      caption: caption,
      chapterId: chapterId,
      offset: moving
          ? (offset ?? image.offset).clamp(-1, chapter!.text.length)
          : null,
      coverOnly: moving ? false : null,
      updatedAtMs: stamp,
    );
    if (next.chapterId == image.chapterId &&
        next.offset == image.offset &&
        next.widthPercent == image.widthPercent &&
        next.alignment == image.alignment &&
        next.coverOnly == image.coverOnly &&
        next.caption == image.caption) {
      return true;
    }
    _pushStoryUndo(story.book, layoutId: image.id, artOnly: true);
    _lastStoryContinuationPrevContent = null;
    updateActiveStory(
      story.copyWith(
        illustrations: List.of(story.illustrations)..[i] = next,
        updatedAtMs: stamp,
      ),
      immediatePersist: true,
    );
    return true;
  }

  /// Complete all disk writes before adding the book. Reject a stale append
  /// target if the user typed or switched stories while the images were saved.
  Future<bool> importBookWithPictures(
    ImportedBook incoming,
    List<BookPicture> pictures, {
    StoryDocument? appendTo,
  }) async {
    if (incoming.book.chapters.isEmpty ||
        pictures.length > StoryBookFiles.maxPictures) {
      throw const FormatException();
    }
    final store = _storyAssets;
    final saved = <Uint8List, StoryAsset>{};
    final book = appendTo == null
        ? incoming.book
        : StoryBookFiles.append(appendTo.book, incoming);
    final first = book.chapters.length - incoming.book.chapters.length;
    final indices = {
      for (final (i, c) in incoming.book.chapters.indexed) c.id: i,
    };
    final now = AppController._nextEdit(appendTo?.updatedAtMs);
    final images = <StoryIllustration>[];
    StoryIllustration? cover = appendTo?.coverIllustration;
    for (final (i, picture) in pictures.indexed) {
      final asset = saved[picture.bytes] ??= await store.save(picture.bytes);
      final index = indices[picture.chapterId] ?? 0;
      final chapter = book.chapters[first + index];
      final prefix =
          chapter.text.length - incoming.book.chapters[index].text.length;
      final useCover = (picture.cover || picture.coverOnly) && cover == null;
      final only = picture.coverOnly && useCover;
      final image = StoryIllustration(
        id: AppController._uuid.v4(),
        imagePath: asset.path,
        assetHash: asset.hash,
        caption: picture.caption,
        chapterId: only ? '' : chapter.id,
        offset: only
            ? -1
            : picture.coverOnly
            ? prefix
            : picture.offset < 0
            ? -1
            : (picture.offset + prefix).clamp(0, chapter.text.length),
        coverOnly: only,
        widthPercent: picture.widthPercent,
        alignment: picture.alignment,
        createdAtMs: now - i,
        updatedAtMs: now,
      );
      if (useCover) cover = image;
      images.add(image);
    }
    if (_disposed || isGeneratingStory) return false;
    flushStoryEdits?.call();
    if (appendTo == null) {
      importStoryText(
        title: incoming.title,
        content: '',
        book: book,
        illustrations: images,
        cover: cover,
      );
    } else {
      if (!identical(appendTo, activeStory)) return false;
      _pushStoryUndo(appendTo.book, appended: images.map((e) => e.id).toSet());
      _lastStoryContinuationPrevContent = null;
      _storyProgress[appendTo.id] = storyProgress.select(
        book.chapters[first].id,
      );
      updateActiveStory(
        appendTo.copyWith(
          book: book,
          illustrations: [...appendTo.illustrations, ...images],
          coverIllustrationId: cover?.id ?? '',
          coverImagePath: cover?.imagePath ?? '',
          updatedAtMs: now,
        ),
        bumpContentVersion: true,
        immediatePersist: true,
      );
    }
    return true;
  }

  Future<Uint8List> _getStoryOriginal(
    StoryIllustration image,
    GoogleDriveConfig session,
  ) async {
    if (!image.isCloud || !_sameSyncSession(session)) {
      throw const FormatException();
    }
    final result = await _driveService.downloadStoryAsset(
      config: _drive,
      fileId: image.cloudFileId,
    );
    if (!_sameSyncSession(session) ||
        !_acceptDriveToken(result.updatedConfig)) {
      throw const FormatException();
    }
    return result.bytes;
  }

  Future<({List<BookPicture> pictures, int missing})> picturesForExport(
    StoryDocument doc, {
    String? chapterId,
  }) async {
    final store = _storyAssets;
    final session = _drive;
    final pictures = <BookPicture>[];
    final originals = <String, Uint8List>{};
    final chapters = {for (final c in doc.book.chapters) c.id: c};
    var missing = 0, total = 0;
    for (final image in doc.illustrations) {
      if (image.isPortrait) continue;
      final cover = doc.isCover(image);
      if (image.coverOnly && !cover) continue;
      final target = chapters[image.chapterId] ?? doc.book.chapters.last;
      if (!cover && chapterId != null && target.id != chapterId) continue;
      final key = image.assetHash.isNotEmpty
          ? 'hash:${image.assetHash}'
          : image.isLocal
          ? 'local:${image.imagePath}'
          : 'cloud:${image.cloudFileId}';
      var bytes = originals[key];
      if (bytes == null) {
        try {
          bytes = await store.read(image);
          if (bytes == null) {
            bytes = await _getStoryOriginal(image, session);
            await store.save(bytes, expected: image.assetHash);
          }
        } on Exception {
          missing++;
          continue;
        }
        total += bytes.length;
        if (total > StoryBookFiles.maxEpubBytes) {
          throw const FormatException('Book images too large');
        }
        originals[key] = bytes;
      }
      pictures.add(
        BookPicture(
          bytes: bytes,
          chapterId: target.id,
          offset: image.offset,
          caption: image.caption,
          cover: cover,
          coverOnly: image.coverOnly,
          widthPercent: image.widthPercent,
          alignment: image.alignment,
        ),
      );
    }
    return (pictures: pictures, missing: missing);
  }

  /// Resolve originals only after any conflicts have been reviewed. Work on
  /// the plan's private list until the snapshot commits. A failed transfer
  /// leaves the reference intact for retry and never blocks syncing prose.
  Future<int> _syncStoryPictures(
    List<StoryDocument> stories,
    GoogleDriveConfig session,
  ) async {
    final total = stories.fold<int>(
      0,
      (n, doc) => n + doc.illustrations.length,
    );
    if (total == 0) return 0;
    var processed = 0;
    _reportDriveProgress(phase: DriveSyncPhase.pictures, storyTotal: total);
    final store = _storyAssets;
    final byHash = <String, ({StoryAsset asset, String fileId})>{};
    final byId = <String, StoryAsset>{};
    // A new placement is prepended. Look up previously verified originals
    // before visiting it, independently of the ordering of the other rows.
    final syncedFiles = {
      for (final doc in _stories)
        for (final image in doc.illustrations)
          if (image.isCloud &&
              image.isLocal &&
              image.assetHash.isNotEmpty &&
              session.syncBaseline.containsKey(
                'illustration/${Uri.encodeComponent(doc.id)}/${Uri.encodeComponent(image.id)}',
              ))
            image.assetHash: image.cloudFileId,
    };
    var missing = 0;
    for (final (index, doc) in stories.indexed) {
      if (doc.illustrations.isEmpty) continue;
      final images = <StoryIllustration>[];
      for (final image in doc.illustrations) {
        if (!_sameSyncSession(session)) return missing;
        try {
          final hit = byHash[image.assetHash];
          var fileId = image.cloudFileId;
          var asset =
              hit?.asset ?? byId[fileId] ?? await store.unchanged(image);
          if (asset != null &&
              image.assetHash.isNotEmpty &&
              asset.hash != image.assetHash) {
            throw const FormatException();
          }
          if (asset == null) {
            var bytes = await store.read(image);
            bytes ??= await _getStoryOriginal(image, session);
            asset = await store.save(bytes, expected: image.assetHash);
            if (fileId.isEmpty) {
              fileId =
                  byHash[asset.hash]?.fileId ?? syncedFiles[asset.hash] ?? '';
              if (fileId.isEmpty) {
                if (!_sameSyncSession(session)) return missing;
                // Only upload a locally attached original. A remote hash by
                // itself must never authorize publishing a cached file.
                if (!image.isLocal) throw const FormatException();
                final uploaded = await _driveService.uploadStoryAsset(
                  config: _drive,
                  sha256: asset.hash,
                  bytes: bytes,
                  extension: asset.extension,
                );
                if (!_sameSyncSession(session) ||
                    !_acceptDriveToken(uploaded.updatedConfig)) {
                  return missing;
                }
                fileId = uploaded.fileId;
              }
            }
          }
          if (fileId.isEmpty) fileId = hit?.fileId ?? '';
          if (fileId.isEmpty) throw const FormatException();
          byHash[asset.hash] = (asset: asset, fileId: fileId);
          byId[fileId] = asset;
          images.add(
            image.copyWith(
              imagePath: asset.path,
              assetHash: asset.hash,
              cloudFileId: fileId,
            ),
          );
        } on Exception {
          missing++;
          images.add(image);
        }
        _reportDriveProgress(storyProcessed: ++processed);
      }
      stories[index] = doc.copyWith(
        illustrations: images,
        coverImagePath: images.where(doc.isCover).firstOrNull?.imagePath ?? '',
      );
    }
    return missing;
  }
}
