import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/story_assets.dart';
import 'package:novel_ai_desktop/core/services/story_book_actions.dart';
import 'package:novel_ai_desktop/core/services/story_book_files.dart';
import 'package:novel_ai_desktop/features/story/story_illustrations.dart'
    show storyArtPositions, storyStripImages;
import 'package:path/path.dart' as p;

import 'sync_dedup_gallery_unification_test.dart' show FakeSharedDriveService;

class _Disk extends StorageService {
  _Disk({required super.customFilePath});
  Future<void> settled = Future.value();
  @override
  Future<void> save(AppPersistedState state) => settled = super.save(state);
}

class _Drive extends FakeSharedDriveService {
  final originals = <String, Uint8List>{};
  int uploads = 0, downloads = 0;
  bool fail = false;
  void Function()? onUpload;

  @override
  Future<({String fileId, GoogleDriveConfig updatedConfig})> uploadStoryAsset({
    required GoogleDriveConfig config,
    required String sha256,
    required Uint8List bytes,
    required String extension,
  }) async {
    uploads++;
    onUpload?.call();
    if (fail) throw const FormatException();
    expect(sha256, StoryAssets.hash(bytes));
    expect(extension, 'png');
    final id = 'file$sha256';
    originals[id] = bytes;
    return (fileId: id, updatedConfig: config);
  }

  @override
  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadStoryAsset({
    required GoogleDriveConfig config,
    required String fileId,
  }) async {
    downloads++;
    if (fail || !originals.containsKey(fileId)) throw const FormatException();
    return (bytes: originals[fileId]!, updatedConfig: config);
  }
}

const _book = StoryBook(
  chapters: [
    StoryChapter(id: 'one', title: '初见', text: '雨后\n晴天\n'),
    StoryChapter(id: 'two', title: '再会', text: '月下再会'),
  ],
);

Uint8List _png(int size) => File(
  p.join(
    'macos',
    'Runner',
    'Assets.xcassets',
    'AppIcon.appiconset',
    'app_icon_$size.png',
  ),
).readAsBytesSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Drive drive;
  final applications = <AppController>[];
  final disks = <_Disk>[];
  final cover = _png(16), art = _png(32);
  final source = (title: '晴天', book: _book);
  const firstRole = LorebookEntry(
    id: 'role/1',
    name: '阿月',
    keys: ['水手'],
    content: '蓝衣水手',
  );
  final secondRole = firstRole.copyWith(
    id: 'role/2',
    keys: ['画师'],
    content: '红衣画师',
  );
  final pictures = [
    BookPicture(bytes: cover, cover: true, coverOnly: true, caption: '封面'),
    BookPicture(bytes: art, chapterId: 'one', offset: 3, caption: '雨后'),
    BookPicture(bytes: art, chapterId: 'two', offset: 2, caption: '月下'),
  ];
  setUp(() async {
    root = await Directory.systemTemp.createTemp('illustrated_book_');
    drive = _Drive();
  });
  tearDown(() async {
    for (final app in applications) {
      app.dispose();
    }
    applications.clear();
    await Future.wait(disks.map((s) => s.settled));
    disks.clear();
    await root.delete(recursive: true);
  });
  Future<AppController> open(
    String device, {
    bool reopen = false,
    bool statsOnly = false,
  }) async {
    final storage = _Disk(
      customFilePath: p.join(root.path, device, 'state.json'),
    );
    disks.add(storage);
    if (!reopen) {
      await storage.save(
        AppPersistedState(
          stories: const [
            StoryDocument(
              id: 'existing',
              title: 'Existing',
              content: 'Existing',
            ),
          ],
          drive: GoogleDriveConfig(
            syncConfig: !statsOnly,
            autoSync: false,
            syncStats: statsOnly,
            deviceId: device,
            rootFolderId: 'test',
            accountEmail: 'reader@example.invalid',
            accessToken: 'mock',
          ),
        ),
      );
    }
    final app = AppController(storage: storage, driveService: drive);
    applications.add(app);
    await app.initialize();
    await app.refreshCloudImages(silent: true);
    return app;
  }

  Future<void> sync(AppController app) async {
    final result = await app.syncGoogleDriveNow();
    expect(result.uploadedSnapshot, isTrue, reason: app.driveStatusMessage);
  }

  Future<void> insert(AppController app, List<Uint8List> images) async {
    expect(
      await app.insertStoryImages(
        target: app.activeStory,
        chapterId: 'one',
        offset: 3,
        images: images,
      ),
      isTrue,
    );
  }

  test(
    'Portraits follow the lore ID through duplicate names, renames and removal',
    () async {
      final app = await open('A');
      app.importStoryBook(source.title, source.book);
      final id = app.activeStory.id;
      app.upsertLorebookEntry(firstRole);
      app.upsertLorebookEntry(secondRole);
      final file = await File(p.join(root.path, '角色 立绘.png')).writeAsBytes(art);
      final portrait = (await app.attachLorePortrait(
        storyId: id,
        entryId: firstRole.id,
        imagePath: file.path,
      ))!;
      expect(portrait.isPortrait, isTrue);
      expect(portrait.loreEntryId, firstRole.id);
      expect(portrait.imagePath, isNot(file.path));
      await file.delete();
      expect(await File(portrait.imagePath).readAsBytes(), art);
      final sameRole = await app.attachLorePortrait(
        storyId: id,
        entryId: firstRole.id,
        bytes: Uint8List.fromList(art),
      );
      expect(sameRole?.id, portrait.id);
      final differentRole = (await app.attachLorePortrait(
        storyId: id,
        entryId: secondRole.id,
        bytes: art,
      ))!;
      expect(differentRole.id, isNot(portrait.id));
      expect(differentRole.imagePath, portrait.imagePath);
      app.upsertLorebookEntry(firstRole.copyWith(name: '阿月船长'));
      final story = app.activeStory;
      expect(story.portraitsFor(firstRole.id).single.id, portrait.id);
      expect(story.portraitsFor(secondRole.id).single.id, differentRole.id);
      expect(story.portraitsFor(''), isEmpty);
      expect(story.bookImages, isEmpty);
      app.setStoryCoverIllustration(id, portrait.id);
      expect(app.activeStory.coverIllustration, isNull);
      expect(app.activeStory.coverImagePath, isEmpty);
      expect(
        app.updateStoryIllustration(
          id,
          portrait.id,
          chapterId: 'one',
          offset: 2,
        ),
        isFalse,
      );
      for (final chapter in ['', 'one', 'two']) {
        expect(storyStripImages(app.activeStory, chapter), isEmpty);
        expect(storyArtPositions(app.activeStory, chapter), isEmpty);
      }
      // A stale row from a menu must resolve against the renamed entry.
      app.sendLorebookEntryToImageStudio(firstRole);
      final task = app.pendingStoryIllustration!;
      expect(task.isPortrait, isTrue);
      expect(task.storyId, id);
      expect(task.loreEntryId, firstRole.id);
      expect(task.loreName, '阿月船长');
      expect(task.excerpt, contains(firstRole.content));
      expect(task.excerpt, isNot(contains(secondRole.content)));
      expect(task.setAsCover, isFalse);
      app.deleteLorebookEntry(secondRole.id);
      expect(app.pendingStoryIllustration, same(task));
      expect(app.activeStory.illustrations.single.id, portrait.id);
      expect(app.activeStory.deletedIllustrations, contains(differentRole.id));
      app.deleteLorebookEntry(firstRole.id);
      expect(app.pendingStoryIllustration, isNull);
      expect(app.activeStory.illustrations, isEmpty);
      expect(app.activeStory.content, source.book.content);
      app.sendLorebookEntryToImageStudio(firstRole);
      expect(app.pendingStoryIllustration, isNull);
      app.sendStoryExcerptToImageStudio('雨后');
      expect(app.pendingStoryIllustration?.isPortrait, isFalse);
    },
  );

  test(
    'A portrait uses the original book and cannot revive a stale target',
    () async {
      final app = await open('A');
      app.importStoryBook(source.title, source.book);
      app.upsertLorebookEntry(firstRole);
      final id = app.activeStory.id;
      app.duplicateStory(id);
      final copy = app.activeStory;
      expect(copy.lorebook.single.id, firstRole.id);
      final linked = await app.attachLorePortrait(
        storyId: id,
        entryId: firstRole.id,
        bytes: art,
      );
      expect(linked, isNotNull);
      expect(app.activeStory.id, copy.id);
      expect(app.activeStory.illustrations, isEmpty);
      final pending = app.attachLorePortrait(
        storyId: copy.id,
        entryId: firstRole.id,
        bytes: cover,
      );
      app.deleteLorebookEntry(firstRole.id);
      expect(await pending, isNull);
      expect(
        await app.attachLorePortrait(
          storyId: copy.id,
          entryId: firstRole.id,
          bytes: art,
        ),
        isNull,
      );
      expect(app.activeStory.illustrations, isEmpty);
      app.selectStory(id);
      expect(app.activeStory.portraitsFor(firstRole.id).single.id, linked!.id);
      await expectLater(
        app.attachLorePortrait(
          storyId: id,
          entryId: firstRole.id,
          bytes: Uint8List(10),
        ),
        throwsFormatException,
      );
      expect(app.activeStory.illustrations.single.id, linked.id);
    },
  );

  test('Drive syncs original portraits and bindings but never attaches them to prose, covers or EPUB', () async {
    final a = await open('A'), b = await open('B');
    expect(await a.importBookWithPictures(source, [pictures.first]), isTrue);
    final id = a.activeStory.id;
    final coverId = a.activeStory.coverIllustrationId;
    a.upsertLorebookEntry(firstRole);
    a.upsertLorebookEntry(secondRole);
    final portrait = (await a.attachLorePortrait(
      storyId: id,
      entryId: firstRole.id,
      bytes: art,
    ))!;
    final shared = (await a.attachLorePortrait(
      storyId: id,
      entryId: secondRole.id,
      bytes: art,
    ))!;
    final remote = _png(64);
    drive.originals['gallery-file'] = remote;
    final cloud = (await a.attachLorePortrait(
      storyId: id,
      entryId: firstRole.id,
      cloudFileId: 'gallery-file',
    ))!;
    expect(await File(cloud.imagePath).readAsBytes(), remote);
    expect(drive.downloads, 1);
    await sync(a);
    expect(drive.uploads, 2); // Cover and one shared original.
    final snapshot = drive.snapshotsByFileName.values.single;
    expect(snapshot, contains('loreEntryId'));
    expect(snapshot, isNot(contains('imagePath')));
    expect(snapshot, isNot(contains(base64Encode(art))));
    await sync(b);
    b.selectStory(id);
    expect(drive.downloads, 4); // Three distinct originals on device B.
    final target = b.activeStory;
    expect(target.bookImages.single.id, coverId);
    expect(target.coverIllustration?.id, coverId);
    final roles = target.portraitsFor(firstRole.id);
    expect(roles.map((i) => i.id), unorderedEquals([portrait.id, cloud.id]));
    final local = roles.singleWhere((i) => i.id == portrait.id);
    final other = target.portraitsFor(secondRole.id).single;
    expect(other.id, shared.id);
    expect(local.imagePath, isNot(portrait.imagePath));
    expect(other.imagePath, local.imagePath);
    expect(other.cloudFileId, local.cloudFileId);
    expect(await File(local.imagePath).readAsBytes(), art);
    expect(
      await File(roles.singleWhere((i) => i.id == cloud.id).imagePath)
          .readAsBytes(),
      remote,
    );
    for (final scope in [null, 'one']) {
      final result = await b.picturesForExport(target, chapterId: scope);
      expect(result.missing, 0);
      expect(result.pictures.single.bytes, cover);
      final epub = StoryBookFiles.encode(
        target.title,
        target.book,
        BookFileFormat.epub,
        chapterId: scope,
        pictures: result.pictures,
      );
      final out = <BookPicture>[];
      StoryBookFiles.decode(epub, 'check.epub', pictures: out);
      expect(out.single.coverOnly, isTrue);
      expect(out.single.bytes, cover);
    }
    b.upsertLorebookEntry(firstRole.copyWith(name: '月船长'));
    b.removeStoryIllustration(id, coverId);
    expect(b.activeStory.coverIllustration, isNull);
    expect(b.activeStory.coverImagePath, isEmpty);
    expect(storyArtPositions(b.activeStory, ''), isEmpty);
    expect((await b.picturesForExport(b.activeStory)).pictures, isEmpty);
    b.removeStoryIllustration(id, portrait.id);
    expect(b.activeStory.lorebook, hasLength(2));
    expect(b.activeStory.portraitsFor(firstRole.id).single.id, cloud.id);
    expect(b.activeStory.portraitsFor(secondRole.id).single.id, shared.id);
    await sync(b);
    await sync(a);
    final reopened = await open('A', reopen: true);
    reopened.selectStory(id);
    for (final app in [a, reopened]) {
      final doc = app.activeStory;
      expect(doc.lorebook.singleWhere((e) => e.id == firstRole.id).name, '月船长');
      expect(doc.portraitsFor(firstRole.id).single.id, cloud.id);
      expect(doc.portraitsFor(secondRole.id).single.id, shared.id);
      expect(doc.deletedIllustrations, contains(portrait.id));
      expect(doc.bookImages, isEmpty);
      expect(doc.coverIllustration, isNull);
      expect(doc.coverImagePath, isEmpty);
    }
    reopened.deleteLorebookEntry(firstRole.id);
    await sync(reopened);
    await sync(b);
    expect(b.activeStory.lorebook.single.id, secondRole.id);
    expect(b.activeStory.illustrations.single.id, shared.id);
    expect(b.activeStory.deletedIllustrations, contains(cloud.id));
    expect(await File(other.imagePath).readAsBytes(), art);
    expect(drive.originals['gallery-file'], remote);
    expect(drive.uploads, 2);
  });

  test('An offline portrait cannot become attached to a deleted lore entry on sync', () async {
    final a = await open('A'), b = await open('B');
    a.importStoryBook(source.title, source.book);
    final id = a.activeStory.id;
    a.upsertLorebookEntry(firstRole);
    await sync(a);
    await sync(b);
    b.selectStory(id);
    await sync(a);
    final latePortrait = (await b.attachLorePortrait(
      storyId: id,
      entryId: firstRole.id,
      bytes: art,
    ))!;
    a.deleteLorebookEntry(firstRole.id);
    await sync(a);
    await sync(b);
    await sync(a);
    for (final app in [a, b]) {
      expect(app.activeStory.lorebook, isEmpty);
      expect(app.activeStory.bookImages, isEmpty);
      expect(app.activeStory.coverIllustration, isNull);
      expect((await app.picturesForExport(app.activeStory)).pictures, isEmpty);
      expect(app.activeStory.portraitsFor(firstRole.id), isEmpty);
      expect(
        app.activeStory.deletedIllustrations[latePortrait.id],
        greaterThan(latePortrait.updatedAtMs),
      );
    }
    expect(await File(latePortrait.imagePath).readAsBytes(), art);
    expect(drive.uploads, 0);
  });

  test('Portrait references cannot displace a valid cover or overwrite its caption during peer merges', () {
    const real = StoryIllustration(
      id: 'cover',
      cloudFileId: 'file1',
      caption: '书封',
      updatedAtMs: 10,
    );
    const portrait = StoryIllustration(
      id: 'portrait',
      loreEntryId: 'role/1',
      cloudFileId: 'file2',
      caption: '甲板上的水手',
      updatedAtMs: 10,
    );
    const valid = StoryDocument(
      id: 's',
      title: '海上',
      book: _book,
      lorebook: [firstRole],
      illustrations: [real, portrait],
      coverIllustrationId: 'cover',
      coverUpdatedAtMs: 10,
      updatedAtMs: 10,
    );
    final stale = valid.copyWith(
      coverIllustrationId: portrait.id,
      coverUpdatedAtMs: 50,
      updatedAtMs: 50,
    );
    final storage = StorageService();
    AppPersistedState state(List<StoryDocument> docs) => AppPersistedState(
      drive: const GoogleDriveConfig(syncConfig: true),
      stories: docs,
    );
    StoryDocument resolve(
      List<StoryDocument> local,
      List<StoryDocument> peers,
    ) {
      final plan = DriveSyncPlan(storage, [
        for (final peer in peers)
          storage.buildPortableBackupJson(state([peer])),
      ]);
      final result = plan.resolve(state(local), DriveConflictPolicy.ask);
      expect(result.conflicts, 0);
      return result.state.stories.single;
    }

    final single = resolve([], [stale]);
    expect(single.coverIllustrationId, isEmpty);
    expect(single.bookImages.single.caption, real.caption);
    final removed = valid.copyWith(
      lorebook: [],
      illustrations: [real],
      updatedAtMs: 60,
    );
    final restored = valid.copyWith(
      lorebook: [firstRole.copyWith(name: '船长')],
      illustrations: [real],
      updatedAtMs: 70,
    );
    for (final doc in [
      resolve([valid], [stale]),
      resolve([stale], [valid]),
      resolve([], [stale, removed, restored]),
      resolve([], [restored, removed, stale]),
    ]) {
      expect(doc.coverIllustrationId, real.id);
      expect(doc.coverIllustration?.caption, real.caption);
      expect(doc.portraitsFor(firstRole.id).single.caption, portrait.caption);
    }
  });

  test('Repeated local art keeps per-placement layout through Drive and EPUB without reuploading', () async {
    final a = await open('A'), b = await open('B');
    a.importStoryBook(source.title, source.book);
    await insert(a, [art, Uint8List.fromList(art)]);
    final story = a.activeStory;
    final first = story.illustrations.first, last = story.illustrations.last;
    expect(story.illustrations, hasLength(2));
    expect(first.id, isNot(last.id));
    expect(first.imagePath, last.imagePath);
    expect(first.assetHash, StoryAssets.hash(art));
    expect(
      a.updateStoryIllustration(
        story.id,
        first.id,
        widthPercent: 35,
        alignment: 'left',
        caption: '雨后',
      ),
      isTrue,
    );
    expect(a.activeStory.illustrations.last.widthPercent, 100);
    expect(a.activeStory.illustrations.last.alignment, 'center');
    expect(
      a.updateStoryIllustration(
        story.id,
        last.id,
        chapterId: 'two',
        offset: 2,
        widthPercent: 63,
        alignment: 'right',
        caption: '月下',
      ),
      isTrue,
    );
    await sync(a);
    await sync(b);
    b.selectStory(story.id);
    expect(drive.uploads, 1);
    expect(drive.downloads, 1);
    final remote = b.activeStory.illustrations;
    expect(remote.singleWhere((i) => i.id == last.id).widthPercent, 63);
    expect(remote.map((i) => i.imagePath).toSet(), hasLength(1));
    expect(remote.first.imagePath, isNot(first.imagePath));
    expect(remote.first.cloudFileId, isNotEmpty);
    expect(remote.last.cloudFileId, remote.first.cloudFileId);
    expect(
      b.updateStoryIllustration(story.id, last.id, widthPercent: 82),
      isTrue,
    );
    await sync(b);
    await sync(a);
    await sync(b);
    final reopened = await open('A', reopen: true);
    reopened.selectStory(story.id);
    for (final app in [a, b, reopened]) {
      final items = app.activeStory.illustrations;
      expect(items, hasLength(2));
      final left = items.singleWhere((i) => i.id == first.id);
      final right = items.singleWhere((i) => i.id == last.id);
      expect(
        (left.widthPercent, left.alignment, left.chapterId, left.offset),
        (35, 'left', 'one', 3),
      );
      expect(
        (right.widthPercent, right.alignment, right.chapterId, right.offset),
        (82, 'right', 'two', 2),
      );
    }
    expect(drive.uploads, 1);
    expect(drive.downloads, 1);
    final doc = reopened.activeStory;
    final exported = await reopened.picturesForExport(doc);
    expect(exported.missing, 0);
    final bytes = StoryBookFiles.encode(
      doc.title,
      doc.book,
      BookFileFormat.epub,
      pictures: exported.pictures,
    );
    final decoded = <BookPicture>[];
    final parsed = StoryBookFiles.decode(
      bytes,
      'images.epub',
      pictures: decoded,
    );
    expect(await reopened.importBookWithPictures(parsed, decoded), isTrue);
    final imported = reopened.activeStory;
    expect(imported.content, doc.content);
    expect(imported.illustrations, hasLength(2));
    for (final (index, before) in doc.book.chapters.indexed) {
      final original = doc.illustrations.singleWhere(
        (i) => i.chapterId == before.id,
      );
      final copy = imported.illustrations.singleWhere(
        (i) => i.chapterId == imported.book.chapters[index].id,
      );
      expect(copy.offset, original.offset);
      expect(copy.caption, original.caption);
      expect(copy.widthPercent, original.widthPercent);
      expect(copy.alignment, original.alignment);
      expect(await File(copy.imagePath).readAsBytes(), art);
    }
    await sync(reopened);
    expect(drive.uploads, 1);
    expect(drive.downloads, 1);
  });

  test('Batch insertion and moving a single placement are separate undoable operations', () async {
    final app = await open('A');
    app.importStoryBook(source.title, source.book);
    await insert(app, [art, cover]);
    final story = app.activeStory;
    final first = story.illustrations.first, last = story.illustrations.last;
    expect(first.assetHash, StoryAssets.hash(art));
    expect(last.assetHash, StoryAssets.hash(cover));
    expect(
      app.updateStoryIllustration(
        story.id,
        first.id,
        chapterId: 'two',
        offset: -1,
        caption: '插画',
        widthPercent: 42,
        alignment: 'right',
      ),
      isTrue,
    );
    // Re-submitting an unchanged layout must not consume an undo step.
    expect(
      app.updateStoryIllustration(story.id, first.id, widthPercent: 42),
      isTrue,
    );
    app.updateActiveStory(app.editStoryText(app.activeStory, 'two', '月下再会。'));
    void check({required bool moved}) {
      final pics = app.activeStory.illustrations;
      expect(pics.map((p) => p.id), [first.id, last.id]);
      expect(
        pics.last.copyWith(updatedAtMs: last.updatedAtMs).toJson(),
        last.toJson(),
      );
      expect(pics.first.chapterId, moved ? 'two' : 'one');
      expect(pics.first.offset, moved ? -1 : 3);
      expect(pics.first.caption, moved ? '插画' : '');
      expect(pics.first.widthPercent, moved ? 42 : 100);
      expect(pics.first.alignment, moved ? 'right' : 'center');
      expect(app.activeStory.content, endsWith('月下再会。'));
    }

    check(moved: true);
    app.undoLastStoryContinuation();
    check(moved: false);
    app.undoLastStoryContinuation();
    expect(app.activeStory.illustrations, isEmpty);
    expect(
      app.activeStory.deletedIllustrations.keys,
      unorderedEquals([first.id, last.id]),
    );
    expect(app.activeStory.content, endsWith('月下再会。'));
    app.redoLastStoryChange();
    expect(app.activeStory.deletedIllustrations, isEmpty);
    check(moved: false);
    app.redoLastStoryChange();
    check(moved: true);
  });

  test('Drive merges an illustration edit with concurrent prose in the same chapter', () async {
    final a = await open('A'), b = await open('B');
    a.importStoryBook(source.title, source.book);
    await insert(a, [art]);
    final id = a.activeStory.id;
    final image = a.activeStory.illustrations.single;
    await sync(a);
    await sync(b);
    b.selectStory(id);
    await sync(a);
    expect(
      a.updateStoryIllustration(
        id,
        image.id,
        alignment: 'left',
        widthPercent: 51,
        caption: '一场雨',
      ),
      isTrue,
    );
    b.updateActiveStory(b.editStoryText(b.activeStory, 'one', '雨后\n晴天，云散去。\n'));
    await sync(b);
    await sync(a);
    await sync(b);
    for (final app in [a, b]) {
      expect(app.activeStory.content, contains('晴天，云散去。'));
      final pic = app.activeStory.illustrations.single;
      expect(pic.id, image.id);
      expect(pic.caption, '一场雨');
      expect((pic.widthPercent, pic.alignment, pic.offset), (51, 'left', 3));
    }
    expect(drive.uploads, 1);
    expect(drive.downloads, 1);
  });

  test(
    'A new placement of an already synced original reuses the cloud file',
    () async {
      final app = await open('A');
      app.importStoryBook(source.title, source.book);
      await insert(app, [art]);
      await sync(app);
      final original = app.activeStory.illustrations.single;
      expect(original.cloudFileId, isNotEmpty);
      expect(
        await app.insertStoryImages(
          target: app.activeStory,
          chapterId: 'two',
          offset: 1,
          images: [Uint8List.fromList(art)],
        ),
        isTrue,
      );
      final newer = app.activeStory.illustrations.first;
      expect(newer.id, isNot(original.id));
      expect(
        app.updateStoryIllustration(
          app.activeStory.id,
          newer.id,
          widthPercent: 58,
        ),
        isTrue,
      );
      await sync(app);
      expect(drive.uploads, 1);
      expect(app.activeStory.illustrations.map((i) => i.cloudFileId).toSet(), {
        original.cloudFileId,
      });
      expect(app.activeStory.illustrations.map((i) => i.widthPercent), [
        58,
        100,
      ]);
    },
  );

  test('Conflicting anchor and layout changes pause Drive without overwriting either device', () async {
    final a = await open('A'), b = await open('B');
    a.importStoryBook(source.title, source.book);
    await insert(a, [art]);
    final id = a.activeStory.id;
    final image = a.activeStory.illustrations.single;
    await sync(a);
    await sync(b);
    b.selectStory(id);
    await sync(a);
    expect(a.updateStoryIllustration(id, image.id, widthPercent: 48), isTrue);
    b.updateActiveStory(b.editStoryText(b.activeStory, 'one', '清晨雨后\n晴天\n'));
    expect(b.activeStory.illustrations.single.offset, 5);
    await sync(b);
    final snapshots = Map.of(drive.snapshotsByFileName);
    final conflicts = <DriveConflict>[];
    final outcome = await a.syncGoogleDriveNow(
      resolveDetails: (details) async {
        conflicts.addAll(details);
        return null;
      },
    );
    expect(outcome.uploadedSnapshot, isFalse);
    expect(conflicts.single.kind, 'illustration');
    expect(a.activeStory.illustrations.single.widthPercent, 48);
    expect(b.activeStory.illustrations.single.offset, 5);
    expect(drive.snapshotsByFileName, snapshots);
    expect(drive.uploads, 1);
  });

  test(
    'Invalid and oversized picture batches are rejected atomically',
    () async {
      final app = await open('A');
      app.importStoryBook(source.title, source.book);
      final target = app.activeStory;
      final excessivePixels = Uint8List.fromList(art);
      ByteData.sublistView(excessivePixels)
        ..setUint32(16, 8000)
        ..setUint32(20, 5000);
      // Preserve the PNG header and end marker so a size check is required.
      final limit = StoryBookFiles.maxPictureBytes;
      final oversized = Uint8List(limit + 1)
        ..setRange(0, art.length, art)
        ..setRange(limit - 11, limit + 1, art, art.length - 12);
      final large = Uint8List.sublistView(oversized, 0, limit ~/ 2);
      large.setRange(large.length - 12, large.length, art, art.length - 12);
      for (final images in <List<Uint8List>>[
        [],
        List.filled(17, art),
        [art, utf8.encode('<svg/>')],
        [art, excessivePixels],
        [art, oversized],
        List.filled(StoryBookFiles.maxEpubBytes ~/ large.length + 1, large),
      ]) {
        await expectLater(
          app.insertStoryImages(
            target: target,
            chapterId: 'one',
            offset: 1,
            images: images,
          ),
          throwsFormatException,
        );
        expect(app.activeStory, same(target));
        expect(app.activeStory.illustrations, isEmpty);
        expect(app.canUndoStory, isFalse);
      }
      await sync(app);
      expect(drive.uploads, 0);
    },
  );

  test('Stale picker targets and stale layout edits leave the current manuscript untouched', () async {
    final app = await open('A');
    app.importStoryBook(source.title, source.book);
    final original = app.activeStory;
    Future<bool> pick(StoryDocument target, {String chapter = 'one'}) =>
        app.insertStoryImages(
          target: target,
          chapterId: chapter,
          offset: 2,
          images: [art],
        );
    expect(await pick(original, chapter: 'gone'), isFalse);
    final pending = pick(original);
    app.selectChapter('two');
    expect(await pending, isFalse);
    expect(app.activeStory.illustrations, isEmpty);
    app.selectChapter('one');
    app.flushStoryEdits = () {
      app.updateActiveStory(
        app.editStoryText(app.activeStory, 'one', '书稿已变更\n'),
      );
    };
    expect(await pick(original), isFalse);
    app.flushStoryEdits = null;
    expect(await pick(original), isFalse);
    expect(app.activeStory.content, startsWith('书稿已变更'));
    expect(app.activeStory.illustrations, isEmpty);
    await insert(app, [art]);
    final active = app.activeStory;
    final id = active.illustrations.single.id;
    expect(app.updateStoryIllustration('gone', id, offset: 0), isFalse);
    expect(
      app.updateStoryIllustration(active.id, 'gone', widthPercent: 33),
      isFalse,
    );
    expect(
      app.updateStoryIllustration(active.id, id, chapterId: 'gone'),
      isFalse,
    );
    expect(app.activeStory, same(active));
    final switched = pick(active);
    app.selectStory('existing');
    expect(await switched, isFalse);
    expect(app.updateStoryIllustration(active.id, id, offset: 0), isFalse);
    expect(app.activeStory.illustrations, isEmpty);
    app.selectStory(active.id);
    expect(app.activeStory.illustrations, hasLength(1));
  });

  test('EPUB goes through two independent Drive sessions and back with original bytes and chapter placement', () async {
    final a = await open('A'), b = await open('B');
    final input = StoryBookFiles.encode(
      source.title,
      source.book,
      BookFileFormat.epub,
      pictures: pictures,
    );
    final decoded = <BookPicture>[];
    final parsed = StoryBookFiles.decode(input, 'book.epub', pictures: decoded);
    expect(await a.importBookWithPictures(parsed, decoded), isTrue);
    final id = a.activeStory.id;
    expect(a.activeStory.illustrations.length, 3);
    final originalPath = a.activeStory.coverImagePath;
    await sync(a);
    expect(drive.uploads, 2);
    final snapshot = drive.snapshotsByFileName.values.single;
    expect(snapshot, isNot(contains('imagePath')));
    expect(snapshot, isNot(contains('coverImagePath')));
    expect(snapshot, isNot(contains(base64Encode(cover))));
    expect(snapshot, isNot(contains('mock')));
    await sync(b);
    expect(drive.downloads, 2);
    b.selectStory(id);
    expect(b.activeStory.coverImagePath, isNot(originalPath));
    expect(await File(b.activeStory.coverImagePath).readAsBytes(), cover);
    expect(
      b.activeStory.illustrations.map((i) => i.imagePath).toSet().length,
      2,
    );
    await sync(b);
    await sync(a);
    expect(drive.uploads, 2);
    expect(drive.downloads, 2);
    final reopened = await open('B', reopen: true);
    reopened.selectStory(id);
    final doc = reopened.activeStory;
    expect(doc.coverIllustration?.caption, '封面');
    for (final scope in [null, doc.book.chapters.last.id]) {
      final gathered = await reopened.picturesForExport(doc, chapterId: scope);
      expect(gathered.missing, 0);
      final epub = StoryBookFiles.encode(
        doc.title,
        doc.book,
        BookFileFormat.epub,
        chapterId: scope,
        pictures: gathered.pictures,
      );
      final result = <BookPicture>[];
      final imported = StoryBookFiles.decode(
        epub,
        'roundtrip.epub',
        pictures: result,
      );
      expect(result.singleWhere((i) => i.cover).bytes, cover);
      expect(result.where((i) => !i.cover).length, scope == null ? 2 : 1);
      final last = result.singleWhere((i) => i.caption == '月下');
      expect(last.chapterId, imported.book.chapters.last.id);
      expect(last.offset, 2);
      expect(last.bytes, art);
    }
    final removed = a.activeStory.illustrations.singleWhere(
      (i) => i.caption == '雨后',
    );
    a.removeStoryIllustration(id, removed.id);
    await sync(a);
    await sync(reopened);
    expect(reopened.activeStory.illustrations.length, 2);
    expect(await File(removed.imagePath).exists(), isTrue);
  });

  test('Append remaps chapter IDs, keeps both covers and rolls attachments back on undo and redo', () async {
    final app = await open('A');
    await app.importBookWithPictures(source, [pictures.first]);
    final previous = app.activeStory;
    expect(
      await app.importBookWithPictures(source, pictures, appendTo: previous),
      isTrue,
    );
    final doc = app.activeStory;
    expect(doc.coverIllustrationId, previous.coverIllustrationId);
    expect(doc.illustrations.length, 4);
    final added = doc.illustrations[1];
    expect(added.coverOnly, isFalse);
    expect(added.chapterId, doc.book.chapters[2].id);
    expect(doc.illustrations[2].offset, 5);
    expect(doc.illustrations.last.chapterId, doc.book.chapters.last.id);
    app.undoLastStoryContinuation();
    expect(app.activeStory.content, previous.content);
    expect(app.activeStory.illustrations.length, 1);
    expect(app.activeStory.deletedIllustrations, contains(added.id));
    app.redoLastStoryChange();
    expect(app.activeStory.illustrations.length, 4);
    expect(app.activeStory.deletedIllustrations, isEmpty);
    expect(
      await app.importBookWithPictures(source, pictures, appendTo: previous),
      isFalse,
    );
    await sync(app);
  });

  test('Text editing, splitting and merging keep art anchored. Gallery files are retained by Drive sync', () async {
    final app = await open('A');
    app.importStoryBook('测试', _book);
    final file = await File(p.join(root.path, '画廊 图片.png')).writeAsBytes(art);
    final id = app.activeStory.id;
    app.attachImageToStory(
      storyId: id,
      chapterId: 'two',
      offset: 3,
      imagePath: file.path,
      alsoAddToStoryCollection: false,
    );
    app.updateActiveStory(app.editStoryText(app.activeStory, 'two', '桥头月下再会'));
    expect(app.activeStory.illustrations.single.offset, 5);
    final split = app.activeStory.book.split('two', 2, 10);
    app.changeBook(split, split.chapters.last.id);
    expect(
      app.activeStory.illustrations.single.chapterId,
      split.chapters.last.id,
    );
    expect(app.activeStory.illustrations.single.offset, 3);
    app.changeBook(
      StoryBookActions(split).merge('two', split.chapters.last.id),
      'two',
    );
    expect(app.activeStory.illustrations.single.offset, 5);
    expect(app.activeStory.illustrations.single.chapterId, 'two');
    await sync(app);
    await file.delete();
    final gathered = await app.picturesForExport(app.activeStory);
    expect(gathered.pictures.single.bytes, art);
    expect(drive.downloads, 0);
  });

  test('Missing images are reported, failed uploads and mismatched downloads retry, stats-only never moves assets', () async {
    final a = await open('A'),
        b = await open('B'),
        c = await open('C', statsOnly: true);
    await c.importBookWithPictures(source, pictures);
    await sync(c);
    expect(drive.uploads, 0);
    await a.importBookWithPictures(source, [pictures.first]);
    drive.fail = true;
    await sync(a);
    expect(a.driveStatusMessage, contains('暂不可用'));
    expect(a.activeStory.coverIllustration!.isCloud, isFalse);
    drive.fail = false;
    await sync(a);
    final key = a.activeStory.coverIllustration!.cloudFileId;
    expect(key, isNotEmpty);
    drive.originals[key] = art;
    await sync(b);
    b.selectStory(a.activeStory.id);
    expect(b.activeStory.coverImagePath, isEmpty);
    expect((await b.picturesForExport(b.activeStory)).missing, 1);
    drive.originals[key] = cover;
    await sync(b);
    expect(await File(b.activeStory.coverImagePath).readAsBytes(), cover);
    final count = drive.downloads;
    await sync(c);
    expect(drive.downloads, count);
  });

  test(
    'In-flight local edits prevent publishing an outdated image plan',
    () async {
      final app = await open('A');
      await app.importBookWithPictures(source, [pictures.first]);
      drive.onUpload = () =>
          app.updateActiveStory(app.activeStory.copyWith(title: '新标题'));
      expect((await app.syncGoogleDriveNow()).uploadedSnapshot, isFalse);
      expect(drive.snapshotsByFileName, isEmpty);
      expect(app.activeStory.title, '新标题');
      drive.onUpload = null;
      await sync(app);
    },
  );

  test('Backup paths do not authorize access to local originals', () async {
    final file = await File(p.join(root.path, 'private.png')).writeAsBytes(art);
    final snapshot = jsonEncode({
      'stories': [
        StoryDocument(
          id: 'untrusted',
          title: 'Test',
          book: _book,
          coverImagePath: file.path,
          illustrations: [StoryIllustration(id: 'image', imagePath: file.path)],
        ).toJson(),
      ],
    });
    final app = await open('A');
    app.importBackupJson(snapshot);
    app.selectStory('untrusted');
    expect(app.activeStory.coverImagePath, isEmpty);
    expect(app.activeStory.illustrations.single.imagePath, isEmpty);
    await sync(app);
    expect(drive.uploads, 0);
    expect((await app.picturesForExport(app.activeStory)).missing, 1);
  });
}
