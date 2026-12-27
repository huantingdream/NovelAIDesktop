import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/drive_restore.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/drive_conflict_dialog.dart';
import 'package:path/path.dart' as p;

import 'sync_dedup_gallery_unification_test.dart' show FakeSharedDriveService;

const _config = GoogleDriveConfig(
  syncConfig: true,
  autoSync: false,
  rootFolderId: 'test',
  deviceId: 'A',
  accountEmail: 'writer@example.invalid',
  accessToken: 'mock',
);
const _a = StoryChapter(
  id: 'a',
  title: 'Opening',
  text: 'One.\n',
  volumeId: 'v',
  updatedAtMs: 10,
);
const _b = StoryChapter(
  id: 'b',
  title: 'Middle',
  text: 'Two.\n',
  updatedAtMs: 10,
);
const _c = StoryChapter(
  id: 'c',
  title: 'Ending',
  text: 'Three.\n',
  updatedAtMs: 10,
);
const _v = StoryVolume(id: 'v', title: 'I', updatedAtMs: 10);
const _book = StoryBook(
  chapters: [_a, _b, _c],
  volumes: [_v],
  orderUpdatedAtMs: 10,
  metadataUpdatedAtMs: 10,
);
const _initial = StoryDocument(
  id: 'book',
  title: 'Book',
  book: _book,
  updatedAtMs: 10,
);
const _ask = DriveConflictPolicy.ask, _merge = DriveConflictPolicy.merge;

AppPersistedState _state(
  StoryDocument story, {
  GoogleDriveConfig config = _config,
}) => AppPersistedState(drive: config, stories: [story]);
StoryDocument _edit(String id, String text, int stamp) => _initial.copyWith(
  book: _book.editChapter(id, text, stamp),
  updatedAtMs: stamp,
);

void main() {
  final disk = StorageService();
  final save = disk.buildPortableBackupJson;
  final local = _state(_initial);
  final baseline = DriveSyncPlan(disk, const []).syncedRevisionDigests(local);
  DriveSyncPlan plan(
    List<StoryDocument> peers, {
    Map<String, String>? previous,
  }) => DriveSyncPlan(disk, [
    for (final peer in peers) save(_state(peer)),
  ], baseline: previous ?? baseline);

  test(
    'Chapter targets and volume endings round-trip locally and through Drive',
    () async {
      final root = await Directory.systemTemp.createTemp('chapter_settings_');
      addTearDown(() => root.delete(recursive: true));
      final path = p.join(root.path, 'book.json');
      final book = _book.copyWith(
        chapters: [
          _a.copyWith(targetChars: 2400, closesVolume: true),
          _b.copyWith(targetChars: 0),
          _c,
        ],
      );
      await StorageService(customFilePath: path)
          .save(_state(_initial.copyWith(book: book)));
      final reopened = await StorageService(customFilePath: path).load();
      final payload = save(reopened);
      final received = DriveSyncPlan(disk, [
        payload,
      ]).resolve(const AppPersistedState(drive: _config), _ask);
      for (final state in [
        reopened,
        received.state,
        restoreDriveConfiguration(local, payload, disk),
      ]) {
        final story = state.stories.single;
        expect(story.content, _initial.content);
        expect(
          story.book.chapters.map((c) => (c.targetChars, c.closesVolume)),
          [(2400, true), (0, false), (null, false)],
        );
        expect(story.book.chapters.first.volumeId, _v.id);
      }
    },
  );

  test('Independent chapter settings merge both ways and clearing an override syncs', () {
    final first = _initial.copyWith(
      book: _book.copyWith(
        chapters: [_a.copyWith(closesVolume: true, updatedAtMs: 20), _b, _c],
      ),
      updatedAtMs: 20,
    );
    final second = _initial.copyWith(
      book: _book.copyWith(
        chapters: [_a, _b.copyWith(targetChars: 1800, updatedAtMs: 30), _c],
      ),
      updatedAtMs: 30,
    );
    for (final (mine, peer) in [(first, second), (second, first)]) {
      final result = plan([peer]).resolve(_state(mine), _ask);
      expect(result.conflicts, 0);
      final merged = result.state.stories.single;
      expect(merged.content, _initial.content);
      expect(merged.book.chapter('a')!.closesVolume, isTrue);
      expect(merged.book.chapter('b')!.targetChars, 1800);
      expect(merged.book.chapter('c')!.updatedAtMs, _c.updatedAtMs);
      final previous = DriveSyncPlan(
        disk,
        const [],
      ).syncedRevisionDigests(result.state);
      final cleared = merged.copyWith(
        book: merged.book.copyWith(
          chapters: [
            merged.book
                .chapter('a')!
                .copyWith(closesVolume: false, updatedAtMs: 40),
            merged.book
                .chapter('b')!
                .copyWith(targetChars: null, updatedAtMs: 40),
            _c,
          ],
        ),
        updatedAtMs: 40,
      );
      final next = plan([
        cleared,
      ], previous: previous).resolve(result.state, _ask);
      expect(next.conflicts, 0);
      expect(
        next.state.stories.single.book.chapter('a')!.closesVolume,
        isFalse,
      );
      expect(next.state.stories.single.book.chapter('b')!.targetChars, isNull);
    }
  });

  test(
    'A pre-chapter baseline recognizes one-sided edits and whole-book deletion',
    () {
      final original = _initial.toJson()
        ..remove('book')
        ..remove('createdAtMs')
        ..remove('updatedAtMs');
      final before = {
        'story/book': sha256
            .convert(utf8.encode(jsonEncode(original)))
            .toString(),
      };
      final edited = _initial.copyWith(title: 'Revised', updatedAtMs: 25);
      final updated = plan([edited], previous: before).resolve(local, _ask);
      expect(updated.conflicts, 0);
      expect(updated.state.stories.single.title, 'Revised');
      final deletion = save(
        const AppPersistedState(drive: _config, deletedStoryIds: {'book': 40}),
      );
      final deleted = DriveSyncPlan(disk, [
        deletion,
      ], baseline: before).resolve(local, _ask);
      expect(deleted.conflicts, 0);
      expect(deleted.state.stories, isEmpty);
    },
  );

  test(
    'A chapter edit and a different peer edit merge without a book conflict',
    () {
      final first = _edit('a', 'A\n', 20);
      final second = _edit('b', 'B\n', 30);
      for (final previous in [baseline, const <String, String>{}]) {
        final result = plan([
          second,
        ], previous: previous).resolve(_state(first), _ask);
        expect(result.details, isEmpty);
        expect(result.stories, 1);
        final story = result.state.stories.single;
        expect(story.content, 'A\nB\nThree.\n');
        expect(story.content, story.book.content);
        expect(story.book.chapters.map((c) => c.updatedAtMs), [20, 30, 10]);
        final decoded = disk.parseBackupJson(save(result.state)).stories.single;
        expect(decoded.content, story.content);
        expect(decoded.book.chapters[1].text, 'B\n');
        expect(save(result.state), isNot(contains('syncBaseline')));
        for (final preference in [
          DriveConflictPolicy.local,
          DriveConflictPolicy.remote,
        ]) {
          final merged = plan([
            second,
          ], previous: previous).resolve(_state(first), preference);
          expect(merged.state.stories.single.content, story.content);
        }
      }
      expect(baseline.keys, contains('chapter/book/a'));
      expect(baseline.values, everyElement(matches(RegExp(r'^[a-f0-9]{64}$'))));
    },
  );

  test(
    'Opposite last-chapter removals converge on one empty, live placeholder',
    () {
      final first = _initial.copyWith(
        book: _book.copyWith(
          chapters: [_a],
          deletedChapters: {'b': 21, 'c': 21},
          orderUpdatedAtMs: 21,
        ),
        updatedAtMs: 21,
      );
      final second = _initial.copyWith(
        book: _book.copyWith(
          chapters: [_b, _c],
          deletedChapters: {'a': 20},
          orderUpdatedAtMs: 20,
        ),
        updatedAtMs: 20,
      );
      final left = plan([second]).resolve(_state(first), _ask);
      final right = plan([first]).resolve(_state(second), _ask);
      expect(left.conflicts, 0);
      expect(right.conflicts, 0);
      final live = left.state.stories.single.book.chapters.single;
      expect(live.text, isEmpty);
      expect(right.state.stories.single.book.chapters.single.id, live.id);
      final repeated = plan([left.state.stories.single, first, second])
          .resolve(right.state, _ask);
      final book = repeated.state.stories.single.book;
      expect(book.chapters.single.id, live.id);
      expect(book.deletedChapters.containsKey(live.id), isFalse);
    },
  );

  test(
    'Several legacy or recovered indexes never get appended to manual chapters',
    () {
      final current = _initial.copyWith(
        book: _book.copyWith(outline: 'Keep'),
        updatedAtMs: 15,
      );
      String raw(int stamp, {bool bad = false}) {
        final json = jsonDecode(save(local));
        final row = json['stories'].single;
        row['updatedAtMs'] = stamp;
        if (bad) {
          row['book']['chapters'][0]['length'] = 1000000;
        } else {
          row.remove('book');
        }
        return jsonEncode(json);
      }

      final peers = [
        raw(11),
        raw(12),
        save(_state(current)),
        raw(19, bad: true),
      ];
      final sync = DriveSyncPlan(disk, peers, baseline: baseline);
      final merged = sync.resolve(_state(current), _ask);
      final book = merged.state.stories.single.book;
      expect(merged.conflicts, 0);
      expect(book.outline, 'Keep');
      expect(book.chapters.map((c) => c.id), ['a', 'b', 'c']);
      expect(book.content, _initial.content);
    },
  );

  test(
    'Remote aggregation combines independent revisions, even in reverse order',
    () {
      final first = _edit('a', 'A\n', 20);
      final second = _edit('b', 'B\n', 30);
      final third = _initial.copyWith(title: 'New title', updatedAtMs: 17);
      final stale = _initial.copyWith(updatedAtMs: 45);
      final peers = [first, second, third, stale];
      for (final list in [peers, peers.reversed.toList()]) {
        final result = plan(list).resolve(local, _ask);
        expect(result.details, isEmpty);
        final doc = result.state.stories.single;
        expect(doc.title, 'New title');
        expect(doc.content, 'A\nB\nThree.\n');
      }
    },
  );

  test('Conflicting chapters are selectable independently and stale peers stay resolved', () {
    final mine = _initial.copyWith(
      book: _book.editChapter('a', 'mine A', 20).editChapter('b', 'mine B', 24),
      updatedAtMs: 24,
    );
    final peer = _initial.copyWith(
      book: _book
          .editChapter('a', 'peer A', 21)
          .editChapter('b', 'peer B', 22)
          .editChapter('c', 'peer C', 23),
      updatedAtMs: 23,
    );
    final sync = plan([peer]);
    final preview = sync.resolve(_state(mine), _ask);
    expect(preview.details.map((d) => d.key), [
      'chapter/book/a',
      'chapter/book/b',
    ]);
    expect(preview.details.first.local!['text'], 'mine A');
    expect(preview.details.first.name, 'Book · Opening');
    expect(jsonEncode(preview.details.first.local), isNot(contains('mine B')));
    final result = sync.resolve(
      _state(mine),
      _merge,
      conflictsOnly: true,
      choices: const {
        'chapter/book/a': DriveConflictPolicy.local,
        'chapter/book/b': DriveConflictPolicy.remote,
      },
    );
    expect(result.fingerprint, preview.fingerprint);
    final doc = result.state.stories.single;
    expect(doc.content, 'mine Apeer Bpeer C');
    expect(doc.book.chapters[0].updatedAtMs, greaterThan(21));
    expect(doc.book.chapters[1].updatedAtMs, greaterThan(24));
    final same = plan(
      [peer],
      previous: sync.syncedRevisionDigests(result.state),
    ).resolve(result.state, _ask);
    expect(same.details, isEmpty);
    expect(same.stories, 0);
    expect(same.state.stories.single.content, doc.content);
  });

  test('Deletion versus edit is a chapter conflict and the selected tombstone wins', () {
    final removed = _initial.copyWith(
      book: _book.copyWith(
        chapters: [_b, _c],
        deletedChapters: {'a': 20},
        orderUpdatedAtMs: 20,
      ),
      updatedAtMs: 20,
    );
    final edited = _edit('a', 'edit', 25);
    final sync = plan([edited]);
    final clash = sync.resolve(_state(removed), _ask).details.single;
    expect(clash.key, 'chapter/book/a');
    expect(clash.local, isNull);
    final keepDelete = sync
        .resolve(
          _state(removed),
          _merge,
          conflictsOnly: true,
          choices: const {'chapter/book/a': DriveConflictPolicy.local},
        )
        .state;
    expect(
      keepDelete.stories.single.book.deletedChapters['a'],
      greaterThan(25),
    );
    final result = plan([edited, keepDelete.stories.single])
        .resolve(local, _ask);
    expect(result.conflicts, 0);
    expect(result.state.stories.single.content, 'Two.\nThree.\n');
    final restore = plan([removed])
        .resolve(
          _state(edited),
          _merge,
          conflictsOnly: true,
          choices: const {'chapter/book/a': DriveConflictPolicy.local},
        )
        .state;
    expect(restore.stories.single.book.deletedChapters, isEmpty);
    expect(restore.stories.single.book.chapters.first.text, 'edit');
  });

  test('Inserting, sorting, volume removal and editing another chapter survive together', () {
    const d = StoryChapter(id: 'd', title: 'D', text: 'D\n', updatedAtMs: 14);
    const e = StoryChapter(id: 'e', title: 'E', text: 'E\n', updatedAtMs: 15);
    final mine = _initial.copyWith(
      book: _book.copyWith(chapters: [_a, d, _b, _c], orderUpdatedAtMs: 14),
      updatedAtMs: 14,
    );
    final peer = _initial.copyWith(
      book: _book.copyWith(
        chapters: [_a, _b, e, _c],
        volumes: [],
        deletedVolumes: {'v': 15},
        orderUpdatedAtMs: 15,
      ),
      updatedAtMs: 15,
    );
    final result = plan([peer, _edit('c', 'Ending', 16)])
        .resolve(_state(mine), _ask);
    expect(result.conflicts, 0);
    final book = result.state.stories.single.book;
    expect(book.volumes, isEmpty);
    expect(book.chapters.first.volumeId, '');
    expect(book.chapters.map((c) => c.id), ['a', 'd', 'b', 'e', 'c']);
    expect(book.chapters.last.text, 'Ending');
    final reorder = _initial.copyWith(
      book: _book.copyWith(chapters: [_c, _b, _a], orderUpdatedAtMs: 40),
      updatedAtMs: 40,
    );
    final opposite = _initial.copyWith(
      book: _book.copyWith(chapters: [_b, _a, _c], orderUpdatedAtMs: 41),
      updatedAtMs: 41,
    );
    final clash = plan([opposite]).resolve(_state(reorder), _ask);
    expect(clash.details.single.key, 'bookOrder/book');
    expect(clash.details.single.local!['chapters'], [
      'Ending',
      'Middle',
      'Opening',
    ]);
  });

  test('Title, outline and chapter-local settings merge without losing explicit empty overrides', () {
    final left = _initial.copyWith(title: 'Edited title', updatedAtMs: 20);
    final right = _initial.copyWith(
      book: _book.copyWith(
        outline: 'Plan',
        chapters: [
          _a.copyWith(
            memory: '',
            authorsNote: 'note',
            summary: 'summary',
            updatedAtMs: 30,
          ),
          _b,
          _c,
        ],
      ),
      updatedAtMs: 30,
    );
    final result = plan([right]).resolve(_state(left), _ask);
    expect(result.conflicts, 0);
    final story = result.state.stories.single;
    expect(story.title, 'Edited title');
    expect(story.book.outline, 'Plan');
    expect(story.book.chapters.first.memory, '');
    expect(story.book.chapters.first.authorsNote, 'note');
    expect(story.book.chapters.first.summary, 'summary');
    expect(story.book.chapters.last.memory, isNull);
  });

  test('Legacy prose updates keep manual boundaries and never append the same manuscript', () {
    final raw = jsonDecode(save(local)) as Map<String, dynamic>;
    final story = raw['stories'].single as Map<String, dynamic>;
    story.remove('book');
    story['content'] = 'One.\nEdited.\nThree.\n';
    story['updatedAtMs'] = 20;
    final result = DriveSyncPlan(disk, [
      jsonEncode(raw),
    ], baseline: baseline).resolve(local, _ask);
    expect(result.conflicts, 0);
    final doc = result.state.stories.single;
    expect(doc.content, story['content']);
    expect(doc.book.chapters.map((c) => c.id), ['a', 'b', 'c']);
    expect(doc.book.chapters[1].text, 'Edited.\n');
  });

  test('Stats-only sync skips chapters, revisions and conflicts', () {
    final stats = _state(
      _initial,
      config: _config.copyWith(syncConfig: false, syncStats: true),
    );
    final sync = plan([_edit('a', 'peer', 30)]);
    final result = sync.resolve(stats, _ask);
    expect(result.conflicts, 0);
    expect(result.stories, 0);
    expect(result.state.stories.single.content, _initial.content);
    expect(sync.syncedRevisionDigests(stats), isEmpty);
  });

  test('Restore stamps changed records and removals, keeping intact clocks and refusing damaged history', () {
    const future = 8000000000000000;
    const extra = StoryChapter(
      id: 'd',
      title: 'Added',
      text: 'new',
      updatedAtMs: future,
    );
    final current = _initial.copyWith(
      book: _book.copyWith(
        chapters: [
          _a,
          extra,
          _c.copyWith(text: 'changed', updatedAtMs: 24),
        ],
        volumes: [
          _v,
          const StoryVolume(id: 'v2', title: 'II', updatedAtMs: 30),
        ],
        deletedChapters: {'b': 25},
        orderUpdatedAtMs: 30,
      ),
      updatedAtMs: 30,
    );
    final restored = restoreDriveConfiguration(
      _state(current),
      save(local),
      disk,
    );
    final story = restored.stories.single;
    expect(story.content, _initial.content);
    expect(story.book.chapters.first.updatedAtMs, 10);
    expect(story.book.chapters[1].updatedAtMs, greaterThan(future));
    expect(story.book.chapters[2].updatedAtMs, greaterThan(future));
    expect(story.book.deletedChapters['d'], greaterThan(future));
    expect(story.book.deletedChapters.containsKey('b'), isFalse);
    expect(story.book.deletedVolumes['v2'], greaterThan(future));
    expect(story.book.orderUpdatedAtMs, greaterThan(future));
    expect(
      restoreDriveConfiguration(
        restored,
        save(local),
        disk,
      ).stories.single.updatedAtMs,
      story.updatedAtMs,
    );
    final damaged = jsonDecode(save(local)) as Map<String, dynamic>;
    damaged['stories'].single['book']['chapters'][0]['length'] = 9999;
    expect(
      () =>
          restoreDriveConfiguration(_state(current), jsonEncode(damaged), disk),
      throwsFormatException,
    );
    damaged.remove('stories');
    final earlier = restoreDriveConfiguration(
      _state(current),
      jsonEncode(damaged),
      disk,
    );
    expect(earlier.stories.single.content, current.content);
  });

  test(
    'Two independent controller sessions merge, reopen, restore and re-publish',
    () async {
      final root = await Directory.systemTemp.createTemp('drive_books_');
      final backend = FakeSharedDriveService();
      final devices = <AppController>[];
      addTearDown(() async {
        for (final app in devices) {
          app.dispose();
        }
        await root.delete(recursive: true);
      });
      Future<AppController> open(String id, {bool restart = false}) async {
        final storage = StorageService(
          customFilePath: p.join(root.path, '$id.json'),
        );
        if (!restart) {
          await storage.save(
            _state(_initial, config: _config.copyWith(deviceId: id)),
          );
        }
        final app = AppController(storage: storage, driveService: backend);
        devices.add(app);
        await app.initialize();
        await app.refreshCloudImages(silent: true);
        return app;
      }

      final a = await open('A'), b = await open('B');
      Future<void> sync(AppController app) async {
        expect(
          (await app.syncGoogleDriveNow(silent: true)).uploadedSnapshot,
          isTrue,
        );
      }

      await sync(a);
      await sync(b);
      final initial = (await a.listDriveHistory()).first;
      a.updateActiveStory(_edit('a', 'First\n', 20), immediatePersist: true);
      b.updateActiveStory(_edit('c', 'Last\n', 30), immediatePersist: true);
      await sync(a);
      await sync(b);
      await sync(a);
      for (final app in [a, b]) {
        expect(app.activeStory.content, 'First\nTwo.\nLast\n');
        expect(app.activeStory.book.chapters[1].updatedAtMs, 10);
      }
      expect(backend.snapshotsByFileName.length, 2);
      devices.remove(a);
      a.dispose();
      final again = await open('A', restart: true);
      expect(again.activeStory.content, 'First\nTwo.\nLast\n');
      expect(again.drive.syncBaseline.containsKey('chapter/book/a'), isTrue);
      await again.restoreDriveHistory(initial);
      expect(again.activeStory.content, _initial.content);
      await sync(again);
      await sync(b);
      expect(b.activeStory.content, _initial.content);
    },
  );

  testWidgets(
    'Chapter conflict dialog shows only that chapter in both languages',
    (tester) async {
      final details = plan([_edit('a', 'Peer draft', 30)])
          .resolve(_state(_edit('a', 'Mine', 20)), _ask)
          .details;
      tester.view.physicalSize = const Size(960, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final zh in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(AppThemePreset.obsidian),
            home: Scaffold(
              body: DriveConflictDialog(details: details, zh: zh),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(zh ? '章节正文' : 'Chapter text'), findsOneWidget);
        expect(find.text('Book · Opening'), findsOneWidget);
        expect(find.text('Mine'), findsOneWidget);
        expect(find.text('Peer draft'), findsOneWidget);
        expect(find.textContaining('Three.'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
