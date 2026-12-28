part of 'drive_sync.dart';

typedef _BookConflict = DriveConflictPolicy Function(
  String kind,
  String id,
  Map<String, dynamic>? local,
  Map<String, dynamic>? peer, {
  String? label,
});

/// A missing revision means "not in this snapshot". An explicit null value
/// means "deleted", and competes with a live revision of this same ID only.
class _BookRevision {
  _BookRevision(this.fields, this.time);

  final Map<String, dynamic>? fields;
  final int time;
  late final String content = jsonEncode(fields);
  late final String digest = DriveSyncPlan._digest(content);
  late final String peerDigest = DriveSyncPlan._digest('$time/$content');
}

class _BookSide {
  _BookSide(this.story) : book = story.book;

  final StoryDocument story;
  final StoryBook book;
  late final String id = Uri.encodeComponent(story.id);
  // An offline edit can advance the book clock without touching an old
  // chapter, volume or illustration. Only infer a deletion for a missing
  // dated row from a book that has not already seen the same restore.
  _BookRevision? missingAfterRestore(_BookSide other, _BookRevision? row) {
    final removed = story.priorDeletionMs;
    if (removed <= other.story.priorDeletionMs ||
        !story.hasExplicitBook ||
        !other.story.hasExplicitBook ||
        row == null ||
        row.fields == null ||
        row.time <= 0 ||
        row.time > removed) {
      return null;
    }
    return _BookRevision(null, removed);
  }

  late final metadata = _BookRevision(
    driveStoryMetadata(story),
    book.metadataUpdatedAtMs,
  );
  late final order = _BookRevision(
    driveStoryOrder(book),
    book.orderUpdatedAtMs,
  );
  late final body = _BookRevision({
    'content': story.content,
  }, story.updatedAtMs);
  // Older snapshots can carry both a stale live row and its deletion.
  // Compare the row clocks, never the clock of an unrelated book edit.
  static Map<String, _BookRevision> _withDeletions(
    Map<String, int> deleted,
    Map<String, _BookRevision> rows,
  ) {
    for (final e in deleted.entries) {
      if (e.key.trim().isNotEmpty &&
          e.value > 0 &&
          e.value >= (rows[e.key]?.time ?? 0)) {
        rows[e.key] = _BookRevision(null, e.value);
      }
    }
    return rows;
  }

  late final chapters = _withDeletions(book.deletedChapters, {
    for (final c in book.chapters)
      c.id: _BookRevision(DriveSyncPlan._fields(c.toJson()), c.updatedAtMs),
  });
  late final volumes = _withDeletions(book.deletedVolumes, {
    for (final v in book.volumes)
      v.id: _BookRevision(DriveSyncPlan._fields(v.toJson()), v.updatedAtMs),
  });
  late final images = {
    for (final image in story.illustrations) image.id: image,
  };
  late final illustrations = _withDeletions(story.deletedIllustrations, {
    for (final image in images.values)
      image.id: _BookRevision(
        driveIllustrationFields(image),
        image.updatedAtMs > 0 ? image.updatedAtMs : image.createdAtMs,
      ),
  });
  // A legacy or invalid reference to a portrait must never win over an
  // actual cover, nor supply a character's caption to the cover preview.
  late final invalidCover = _portraitAsCover(story);
  late final coverId = invalidCover ? '' : driveCoverId(story);
  Map<String, dynamic> get coverPreview {
    final image = images[coverId];
    return {
      'coverIllustrationId': coverId,
      if (image != null && image.caption.isNotEmpty) 'caption': image.caption,
    };
  }

  void completeOriginals(_BookSide other) {
    for (final id in images.keys) {
      if (illustrations[id]?.fields == null ||
          other.illustrations[id]?.fields == null) {
        continue;
      }
      final original = images[id]!;
      final enriched = completeDriveOriginal(original, other.images[id]);
      if (identical(original, enriched)) continue;
      images[id] = enriched;
      illustrations[id] = _BookRevision(
        driveIllustrationFields(enriched),
        illustrations[id]!.time,
      );
    }
  }

  late final cover = _BookRevision(
    {'coverIllustrationId': coverId},
    invalidCover
        ? 0
        : story.coverUpdatedAtMs > 0
        ? story.coverUpdatedAtMs
        : (coverId.isEmpty ? 0 : illustrations[coverId]?.time ?? 0),
  );
  late final lastEdit = [
    book.metadataUpdatedAtMs,
    book.orderUpdatedAtMs,
    for (final c in chapters.values) c.time,
    for (final v in volumes.values) v.time,
    for (final i in illustrations.values) i.time,
    cover.time,
  ].reduce(math.max);

  Map<String, _BookRevision> revisions() => {
    'bookInfo/$id': metadata,
    'bookOrder/$id': order,
    'bookBody/$id': body,
    'cover/$id': cover,
    for (final e in illustrations.entries)
      'illustration/$id/${Uri.encodeComponent(e.key)}': e.value,
    for (final e in chapters.entries)
      'chapter/$id/${Uri.encodeComponent(e.key)}': e.value,
    for (final e in volumes.entries)
      'volume/$id/${Uri.encodeComponent(e.key)}': e.value,
  };
}

bool _portraitAsCover(StoryDocument story) {
  if (story.coverIllustrationId.isNotEmpty) {
    return story.illustrations.any(
      (i) => i.isPortrait && i.id == story.coverIllustrationId,
    );
  }
  // A legitimate illustration can share its local file with a portrait.
  return story.coverImagePath.isNotEmpty &&
      story.coverIllustration == null &&
      story.illustrations.any(
        (i) => i.isPortrait && i.imagePath == story.coverImagePath,
      );
}

/// If a whole book is restored after deletion, an even older device may
/// later offer rows omitted from the restored copy. Keep the IDs only, never
/// a second copy of the discarded manuscript.
class _RetiredBookRows {
  final _chapters = <String>{}, _volumes = <String>{}, _pictures = <String>{};

  void add(StoryDocument old) {
    if (old.hasExplicitBook) {
      _chapters.addAll(old.book.chapters.map((c) => c.id));
      _chapters.addAll(old.book.deletedChapters.keys);
      _volumes.addAll(old.book.volumes.map((v) => v.id));
      _volumes.addAll(old.book.deletedVolumes.keys);
    }
    _pictures.addAll(old.illustrations.map((i) => i.id));
    _pictures.addAll(old.deletedIllustrations.keys);
  }

  StoryDocument protect(StoryDocument restored, int time) {
    Map<String, int> missing(
      Set<String> retired,
      Iterable<String> live,
      Map<String, int> existing,
    ) {
      final ids = live.toSet();
      return {
        ...existing,
        for (final id in retired)
          if (!ids.contains(id)) id: math.max(time, existing[id] ?? 0),
      };
    }

    final book = restored.book;
    return restored.copyWith(
      book: book.copyWith(
        deletedChapters: missing(
          _chapters,
          book.chapters.map((c) => c.id),
          book.deletedChapters,
        ),
        deletedVolumes: missing(
          _volumes,
          book.volumes.map((v) => v.id),
          book.deletedVolumes,
        ),
      ),
      deletedIllustrations: missing(
        _pictures,
        restored.illustrations.map((i) => i.id),
        restored.deletedIllustrations,
      ),
    );
  }
}

/// First fold all peer snapshots by the clocks of the individual records.
/// Then compare this projection with the local book and its last synced
/// digests. No extra Drive files or copies of the prose are needed.
class _BookMerge {
  _BookMerge(
    StoryDocument left,
    StoryDocument right, {
    this.baseline = const {},
    this.useBaseline = true,
    this.conflict,
    this.choices = const {},
  }) : a = _BookSide(left),
       b = _BookSide(right);

  final _BookSide a, b;
  final Map<String, String> baseline;
  final bool useBaseline;
  final _BookConflict? conflict;
  final Map<String, DriveConflictPolicy> choices;
  late int latest = math.max(a.story.updatedAtMs, b.story.updatedAtMs);

  // Only the final lorebook determines which bindings still exist. An
  // intermediate merge may be missing a role restored by another peer.
  static StoryDocument validatePortraits(StoryDocument story) {
    if (!story.illustrations.any((i) => i.isPortrait)) return story;
    final entries = {for (final entry in story.lorebook) entry.id};
    final stale = {
      for (final image in story.illustrations)
        if (image.isPortrait && !entries.contains(image.loreEntryId))
          image.id: math.max(
            story.book.metadataUpdatedAtMs,
            math.max(image.updatedAtMs, image.createdAtMs) + 1,
          ),
    };
    final invalidCover = _portraitAsCover(story);
    if (stale.isEmpty && !invalidCover) return story;
    return story.copyWith(
      illustrations: story.illustrations
          .where((i) => !stale.containsKey(i.id))
          .toList(),
      deletedIllustrations: {...story.deletedIllustrations, ...stale},
      updatedAtMs: stale.values.fold<int>(story.updatedAtMs, math.max),
      coverIllustrationId: invalidCover ? '' : null,
      coverImagePath: invalidCover ? '' : null,
      coverUpdatedAtMs: invalidCover ? 0 : null,
    );
  }

  // A lone book can be imported without a local counterpart. Resolve
  // duplicate live/deleted IDs even when no second book will be merged.
  static StoryDocument normalize(StoryDocument story) {
    if (!story.hasExplicitBook && story.deletedIllustrations.isEmpty) {
      return story;
    }
    final book = story.book;
    if (book.deletedChapters.isNotEmpty &&
            book.chapters.any((c) => book.deletedChapters.containsKey(c.id)) ||
        book.deletedVolumes.isNotEmpty &&
            book.volumes.any((v) => book.deletedVolumes.containsKey(v.id)) ||
        story.deletedIllustrations.isNotEmpty &&
            story.illustrations.any(
              (i) => story.deletedIllustrations.containsKey(i.id),
            )) {
      return _BookMerge(story, story).merge();
    }
    return story;
  }

  static StoryDocument aggregate(List<StoryDocument> peers) {
    if (peers.length == 1) return normalize(peers.single);
    // Deterministic tie breaking also makes insertions at the same position
    // independent of the order in which Drive listed the files.
    final ties = <StoryDocument, String>{};
    String tie(StoryDocument doc) =>
        ties[doc] ??= DriveSyncPlan._digest(jsonEncode(doc.toJson()));
    peers.sort((a, b) {
      final time = a.updatedAtMs.compareTo(b.updatedAtMs);
      return time != 0 ? time : tie(a).compareTo(tie(b));
    });
    final structured = peers.where((s) => s.hasExplicitBook);
    if (structured.isEmpty) {
      // Preserve the fact that the prose has no durable chapter IDs.
      return peers.reduce((left, right) {
        final merged = _BookMerge(left, right).merge();
        return StoryDocument.fromJson(merged.toPortableJson()..remove('book'));
      });
    }
    var combined = structured.reduce(
      (left, right) => _BookMerge(left, right).merge(),
    );
    for (final legacy in peers.where((s) => !s.hasExplicitBook)) {
      combined = _BookMerge(combined, legacy).merge();
    }
    return combined;
  }

  /// On the first run after upgrading, an old digest covers the flat story
  /// only. Recover its per-part baselines if that exact story is still here.
  /// If neither side matches, keep the normal first-sync conflict checks.
  static Map<String, String> upgradeBaseline(
    Map<String, String> saved,
    List<StoryDocument> local,
    Iterable<StoryDocument> peers,
  ) {
    if (saved.isEmpty) return saved;
    final additions = <String, String>{};
    for (final docs in [local, peers]) {
      for (final doc in docs) {
        final key = 'story/${doc.id}';
        if (!saved.containsKey(key) ||
            additions.containsKey(key) ||
            saved.containsKey('bookInfo/${Uri.encodeComponent(doc.id)}')) {
          continue;
        }
        final old = DriveSyncPlan._content(doc.toJson()..remove('book'));
        if (DriveSyncPlan._digest(old) != saved[key]) continue;
        additions[key] = DriveSyncPlan._digest(
          DriveSyncPlan._content(driveStoryFields(doc)),
        );
        remember(additions, doc, null);
      }
    }
    return additions.isEmpty ? saved : {...saved, ...additions};
  }

  static void remember(
    Map<String, String> output,
    StoryDocument local,
    StoryDocument? peer,
  ) {
    final side = _BookSide(local);
    final other = peer == null ? null : _BookSide(peer).revisions();
    for (final e in side.revisions().entries) {
      output[e.key] = e.value.digest;
      final remote = other?[e.key];
      if (remote != null && remote.content != e.value.content) {
        output['peer/${e.key}'] = remote.peerDigest;
      }
    }
    for (final e in side.metadata.fields!.entries) {
      output['bookField/${side.id}/${e.key}'] = DriveSyncPlan._digest(
        jsonEncode(e.value),
      );
    }
  }

  _BookRevision _select(
    String key,
    _BookRevision left,
    _BookRevision right, {
    required String kind,
    required String id,
    String? label,
    bool compatible = false,
    Map<String, dynamic>? showLeft,
    Map<String, dynamic>? showRight,
  }) {
    final newer =
        left.time > right.time ||
            (left.time == right.time &&
                (left.fields == null ||
                    (right.fields != null &&
                        left.content.compareTo(right.content) >= 0)))
        ? left
        : right;
    if (conflict == null || compatible || left.content == right.content) {
      return newer;
    }

    // A preference for local or remote wins a genuine chapter conflict. It
    // must not discard changes to other chapters made only on one device.
    final previous = useBaseline || kind != 'story' ? baseline[key] : null;
    _BookRevision? choice;
    final hasDeletion = left.fields == null || right.fields == null;
    final reviewed = choices.containsKey(key);
    if (!reviewed && previous != null) {
      if (baseline['peer/$key'] == right.peerDigest) {
        choice = left;
      } else if (right.digest == previous) {
        // A deliberate restore can reproduce the exact pre-delete content.
        // Its newer clock distinguishes it from a stale copy of the row.
        choice = hasDeletion ? newer : left;
      } else if (left.digest == previous) {
        choice =
            right.time < left.time ||
                (right.time == left.time && left.fields == null)
            ? left
            : right;
      }
    } else if (!reviewed &&
        (kind == 'chapter' || kind == 'volume' || kind == 'illustration')) {
      // A first sync has no common digest. A deletion has an explicit clock,
      // as does an older chapter carried through a later edit elsewhere.
      if (hasDeletion ||
          (left.time != right.time &&
              (left.time < a.lastEdit || right.time < b.lastEdit))) {
        return newer;
      }
    }
    if (choice == null) {
      final decision = conflict!(
        kind,
        id,
        showLeft ?? left.fields,
        showRight ?? right.fields,
        label: label,
      );
      if (decision == DriveConflictPolicy.ask) return newer;
      choice = switch (decision) {
        DriveConflictPolicy.local => left,
        DriveConflictPolicy.remote => right,
        _ => newer,
      };
    }
    final other = choice == left ? right : left;
    if (choice.time <= other.time) {
      // An explicit preference, including a deletion, must outlive the
      // rejected snapshot even when it reappears on an offline device.
      choice = _BookRevision(
        choice.fields,
        DriveSyncPlan._nextRevisionAfter(other.time),
      );
    }
    return choice;
  }

  _BookRevision _metadata() {
    final key = 'bookInfo/${a.id}';
    // Before outlines existed an absent outline was never a request to clear it.
    _BookRevision metadata(_BookSide side, _BookSide other) =>
        side.story.hasExplicitBook || other.book.outline.isEmpty
        ? side.metadata
        : _BookRevision({
            ...side.metadata.fields!,
            'outline': other.book.outline,
          }, side.metadata.time);
    final l = metadata(a, b), r = metadata(b, a);
    if (useBaseline &&
        baseline.containsKey(key) &&
        l.digest != r.digest &&
        l.digest != baseline[key] &&
        r.digest != baseline[key] &&
        baseline['peer/$key'] != r.peerDigest) {
      final left = l.fields!, right = r.fields!;
      final combined = <String, dynamic>{};
      final localChanges = <String, dynamic>{},
          remoteChanges = <String, dynamic>{};
      for (final name in {...left.keys, ...right.keys}) {
        final old =
            baseline['bookField/${a.id}/$name'] ??
            DriveSyncPlan._digest('null');
        final mine = DriveSyncPlan._digest(jsonEncode(left[name]));
        final theirs = DriveSyncPlan._digest(jsonEncode(right[name]));
        if (mine != theirs && mine != old && theirs != old) {
          localChanges[name] = left[name];
          remoteChanges[name] = right[name];
        } else {
          final source = mine == old ? right : left;
          if (source.containsKey(name)) combined[name] = source[name];
        }
      }
      if (localChanges.isNotEmpty) {
        final handler = conflict;
        final decision = handler == null
            ? DriveConflictPolicy.merge
            : handler(
                'story',
                a.story.id,
                localChanges,
                remoteChanges,
                label: a.story.title,
              );
        final local =
            decision == DriveConflictPolicy.local ||
            (decision != DriveConflictPolicy.remote && l.time >= r.time);
        combined.addAll(local ? localChanges : remoteChanges);
        combined.removeWhere((_, value) => value == null);
      }
      return _BookRevision(
        combined,
        DriveSyncPlan._nextRevisionAfter(math.max(l.time, r.time)),
      );
    }
    return _select(key, l, r, kind: 'story', id: a.story.id);
  }

  Map<String, _BookRevision> _rows(
    String kind,
    Map<String, _BookRevision> left,
    Map<String, _BookRevision> right,
  ) {
    final result = <String, _BookRevision>{};
    for (final id in {...left.keys, ...right.keys}.toList()..sort()) {
      final l = left[id] ?? a.missingAfterRestore(b, right[id]);
      final r = right[id] ?? b.missingAfterRestore(a, left[id]);
      final rowId = '${a.id}/${Uri.encodeComponent(id)}';
      final title =
          (l?.fields?['title'] ??
                  r?.fields?['title'] ??
                  l?.fields?['caption'] ??
                  r?.fields?['caption'] ??
                  '')
              .toString();
      final winner = l == null || r == null
          ? (l ?? r)!
          : _select(
              '$kind/$rowId',
              l,
              r,
              kind: kind,
              id: rowId,
              label: '${a.story.title} · ${title.isEmpty ? id : title}',
            );
      latest = math.max(latest, winner.time);
      result[id] = winner;
    }
    return result;
  }

  StoryBook _structure() {
    final chapters = _rows('chapter', a.chapters, b.chapters);
    final volumes = _rows('volume', a.volumes, b.volumes);
    final keptChapters = {
      for (final e in chapters.entries)
        if (e.value.fields != null) e.key,
    };
    final keptVolumes = {
      for (final e in volumes.entries)
        if (e.value.fields != null) e.key,
    };
    final left = driveStoryOrder(a.book), right = driveStoryOrder(b.book);
    bool compatible(String group, Set<String> kept) {
      final shared = kept
          .intersection(left[group]!.toSet())
          .intersection(right[group]!.toSet());
      return jsonEncode(left[group]!.where(shared.contains).toList()) ==
          jsonEncode(right[group]!.where(shared.contains).toList());
    }

    Map<String, dynamic> titles(StoryBook book) => {
      'chapters': [
        for (final c in book.chapters) c.title.isEmpty ? c.id : c.title,
      ],
      'volumes': [
        for (final v in book.volumes) v.title.isEmpty ? v.id : v.title,
      ],
    };
    final order = _select(
      'bookOrder/${a.id}',
      a.order,
      b.order,
      kind: 'bookOrder',
      id: a.id,
      label: a.story.title,
      compatible:
          compatible('chapters', keptChapters) &&
          compatible('volumes', keptVolumes),
      showLeft: titles(a.book),
      showRight: titles(b.book),
    );
    latest = math.max(latest, order.time);
    final localOrder = identical(order.fields, a.order.fields);
    List<String> sorted(String group, Set<String> live) {
      final primary = (localOrder ? left : right)[group]!.where(live.contains);
      final secondary = (localOrder ? right : left)[group]!.where(
        live.contains,
      );
      final fixed = primary.toSet();
      // Insert additions next to their nearest surviving predecessor without
      // disturbing relative order on either side of a simultaneous insertion.
      final after = <String?, List<String>>{};
      String? prior;
      for (final id in secondary) {
        if (fixed.contains(id)) {
          prior = id;
        } else {
          (after[prior] ??= []).add(id);
        }
      }
      return [
        ...?after[null],
        for (final id in fixed) ...[id, ...?after[id]],
      ];
    }

    final ordered = <StoryChapter>[];
    for (final id in sorted('chapters', keptChapters)) {
      final item = chapters[id]!;
      final c = StoryChapter.fromJson({
        ...item.fields!,
        'updatedAtMs': item.time,
      });
      if (c.volumeId.isNotEmpty && !keptVolumes.contains(c.volumeId)) {
        ordered.add(
          c.copyWith(
            volumeId: '',
            updatedAtMs: math.max(item.time, volumes[c.volumeId]?.time ?? 0),
          ),
        );
      } else {
        ordered.add(c);
      }
    }
    if (ordered.isEmpty) {
      // Two devices can independently delete each other's last chapter.
      final identity = DriveSyncPlan._digest(
        jsonEncode(chapters.keys.toList()),
      );
      var id = 'empty-${identity.substring(0, 24)}';
      while (chapters.containsKey(id)) {
        id += '-';
      }
      ordered.add(
        StoryChapter(id: id, title: '', text: '', updatedAtMs: latest),
      );
    }
    return StoryBook(
      orderUpdatedAtMs: order.time,
      chapters: ordered,
      volumes: [
        for (final id in sorted('volumes', keptVolumes))
          StoryVolume.fromJson({
            ...volumes[id]!.fields!,
            'updatedAtMs': volumes[id]!.time,
          }),
      ],
      deletedChapters: {
        for (final e in chapters.entries)
          if (e.value.fields == null) e.key: e.value.time,
      },
      deletedVolumes: {
        for (final e in volumes.entries)
          if (e.value.fields == null) e.key: e.value.time,
      },
    );
  }

  StoryBook _legacy() {
    // Plain-text clients have no reliable IDs. Applying a text replacement
    // keeps manual chapter boundaries outside the changed range and avoids
    // appending a second copy of the manuscript with auto-detected IDs.
    final structured = a.story.hasExplicitBook ? a : b;
    final selected = _select(
      'bookBody/${a.id}',
      a.body,
      b.body,
      kind: 'bookBody',
      id: a.id,
      label: a.story.title,
    );
    latest = math.max(latest, selected.time);
    if (!a.story.hasExplicitBook && !b.story.hasExplicitBook) {
      return identical(selected.fields, a.body.fields) ? a.book : b.book;
    }
    final text = selected.fields!['content'] as String;
    if (structured.story.content == text) return structured.book;
    final result = structured.book.editFull(text, selected.time);
    // editFull normally creates UUIDs. A newly discovered heading in the
    // same old snapshot needs the same ID on every machine instead.
    final prefix = 'legacy-${selected.digest.substring(0, 24)}';
    final volumeIds = <String, String>{
      for (final (i, v) in result.volumes.indexed)
        if (!structured.volumes.containsKey(v.id)) v.id: '$prefix-v$i',
    };
    return result.copyWith(
      volumes: [
        for (final v in result.volumes) v.copyWith(id: volumeIds[v.id]),
      ],
      chapters: [
        for (final (i, c) in result.chapters.indexed)
          c.copyWith(
            id: structured.chapters.containsKey(c.id) ? c.id : '$prefix-c$i',
            volumeId: volumeIds[c.volumeId],
          ),
      ],
    );
  }

  StoryDocument _withIllustrations(StoryDocument story) {
    a.completeOriginals(b);
    b.completeOriginals(a);
    final images = _rows('illustration', a.illustrations, b.illustrations);
    final kept = <StoryIllustration>[];
    final deleted = <String, int>{};
    final chapters = {for (final c in story.book.chapters) c.id: c};
    for (final MapEntry(:key, :value) in images.entries) {
      if (value.fields == null) {
        deleted[key] = value.time;
        continue;
      }
      final local = a.images[key], remote = b.images[key];
      final left = identical(value.fields, a.illustrations[key]?.fields);
      final image = (left ? local : remote)!;
      final other = left ? remote : local;
      final same = other != null && sameDriveOriginal(image, other);
      // A device may have uploaded the same original under a different ID.
      // Preserve the selected content and retain a usable link to that copy.
      var fileId = image.cloudFileId;
      if (same &&
          other.isCloud &&
          (fileId.isEmpty ||
              (a.illustrations[key]?.time == b.illustrations[key]?.time &&
                  other.cloudFileId.compareTo(fileId) < 0))) {
        fileId = other.cloudFileId;
      }
      final chapter = chapters[image.chapterId];
      final orphan = image.chapterId.isNotEmpty && chapter == null;
      final offset = image.offset < 0 || orphan
          ? -1
          : (chapter == null
                ? image.offset
                : math.min(image.offset, chapter.text.length));
      kept.add(
        image.copyWith(
          imagePath: local != null && sameDriveOriginal(local, image)
              ? local.imagePath
              : '',
          cloudFileId: fileId,
          assetHash: image.assetHash.isEmpty && same
              ? other.assetHash
              : image.assetHash,
          chapterId: orphan ? '' : image.chapterId,
          offset: offset,
          updatedAtMs: orphan
              ? math.max(
                  value.time,
                  story.book.deletedChapters[image.chapterId] ?? 0,
                )
              : value.time,
        ),
      );
    }
    kept.sort((l, r) {
      final time = r.createdAtMs.compareTo(l.createdAtMs);
      return time == 0 ? l.id.compareTo(r.id) : time;
    });
    final cover = a.coverId.isEmpty && a.cover.time == 0
        ? b.cover
        : b.coverId.isEmpty && b.cover.time == 0
        ? a.cover
        : _select(
            'cover/${a.id}',
            a.cover,
            b.cover,
            kind: 'cover',
            id: a.id,
            label: story.title,
            showLeft: a.coverPreview,
            showRight: b.coverPreview,
          );
    final selected = cover.fields!['coverIllustrationId'] as String;
    final live = kept
        .where((i) => i.id == selected && !i.isPortrait)
        .firstOrNull;
    final stamp = math.max(cover.time, deleted[selected] ?? 0);
    latest = math.max(latest, stamp);
    return story.copyWith(
      illustrations: kept,
      deletedIllustrations: deleted,
      // The metadata winner need not be the restored edition. Preserve the
      // boundary while aggregating the next peer in the same sync.
      priorDeletionMs: math.max(
        a.story.priorDeletionMs,
        b.story.priorDeletionMs,
      ),
      coverIllustrationId: live?.id ?? '',
      coverImagePath:
          live?.imagePath ??
          (selected.isEmpty &&
                  stamp == 0 &&
                  a.coverId.isEmpty &&
                  !a.invalidCover
              ? a.story.coverImagePath
              : ''),
      coverUpdatedAtMs: stamp,
      updatedAtMs: latest,
    );
  }

  StoryDocument merge() {
    final book = a.story.hasExplicitBook && b.story.hasExplicitBook
        ? _structure()
        : _legacy();
    final meta = _metadata();
    latest = math.max(latest, meta.time);
    final fields = meta.fields!;
    final result = book.copyWith(
      metadataUpdatedAtMs: meta.time,
      outline: fields['outline'] as String?,
    );
    final source = identical(fields, a.metadata.fields)
        ? a.story
        : identical(fields, b.metadata.fields)
        ? b.story
        : null;
    if (source != null) {
      return _withIllustrations(
        source.copyWith(book: result, updatedAtMs: latest),
      );
    }
    return _withIllustrations(
      StoryDocument.fromJson({
        ...fields,
        'content': result.content,
        'book': result.toJson(),
        'createdAtMs': a.story.createdAtMs,
        'updatedAtMs': latest,
      }),
    );
  }
}
