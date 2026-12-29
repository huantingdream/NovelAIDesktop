import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/story_script.dart';
import 'package:novel_ai_desktop/core/services/credential_vault.dart';
import 'package:novel_ai_desktop/core/services/state_journal.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late File file;
  late Directory objects;
  late StorageService store;
  const book = StoryDocument(id: 'a', title: '花园', content: '这是第一版正文。');
  const other = StoryDocument(id: 'b', title: '夜空', content: '另一部作品。');
  StorageService open() => StorageService(customFilePath: file.path);
  Future<Map<String, dynamic>> header() async =>
      jsonDecode(await file.readAsString());
  Future<Map<String, dynamic>> read(String name) async => jsonDecode(
    utf8.decode(
      gzip.decode(await File(p.join(objects.path, name)).readAsBytes()),
    ),
  );
  Future<List<String>> names() async =>
      ((await read((await header())['bookshelfRef']))['books'] as List)
          .cast<String>();
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('nai-split-');
    addTearDown(() => dir.delete(recursive: true));
    file = File(p.join(dir.path, 'state.json'));
    objects = Directory('${file.path}.stores');
    store = open();
  });

  test('credential re-encryption and login changes keep the last distinct rollback', () async {
    final secret = const Uuid().v4();
    await store.save(AppPersistedState(stories: [book], novelAiToken: secret));
    final next = AppPersistedState(stories: [other], novelAiToken: secret);
    await store.save(next);
    final before = await StateJournal.previous(file).readAsString();
    await store.save(next);
    final changed = const Uuid().v4();
    await store.save(
      AppPersistedState(stories: [other], novelAiToken: changed),
    );
    expect(await StateJournal.previous(file).readAsString(), before);
    expect((await open().load()).novelAiToken, changed);
    await file.writeAsString('{');
    await expectLater(store.load(), throwsA(isA<StateReadFailure>()));
    await store.recover(previous: true);
    expect((await open().load()).stories.single.id, book.id);
  });

  test(
    'legacy usage numeric forms stay intact even after unrelated saves',
    () async {
      final events = [
        for (var i = 0; i < 70; i++)
          {
            'id': 'old-$i',
            'time': 1000 + i,
            if (i.isOdd) 'count': 1.0,
            'legacy': true,
          },
      ];
      await file.writeAsString(
        jsonEncode({'version': 1, 'usageEvents': events}),
      );
      final state = await store.load();
      expect(state.usageEvents, hasLength(70));
      final ref = (await header())['usageRef'];
      await store.save(state);
      expect((await header())['usageRef'], ref);
      expect((await read(ref))['usageEvents'], events);
      expect((await open().load()).usageEvents.last.count, 1);
    },
  );

  test(
    'manual category restoration and undo supersede existing deletion clocks',
    () async {
      final app = AppController(storage: store);
      addTearDown(app.dispose);
      const future = 4200000000000;
      app.importBackupJson(
        jsonEncode({
          'stories': [book.copyWith(updatedAtMs: future).toPortableJson()],
          'prefs': {
            'deletedSnippetCategories': {'custom': future},
          },
        }),
      );
      final removed = app.deleteStory(book.id)!;
      app.restoreStory(removed);
      app.importBackupJson(
        jsonEncode({
          'prefs': {
            'snippetCategories': [
              {'name': 'custom'},
              {'name': 'other'},
            ],
            'snippetCategoryUpdatedAt': {'custom': 55, 'other': 88},
          },
        }),
      );
      expect(await app.saveNow(), isTrue);
      final state = await open().load();
      expect(state.stories.first.updatedAtMs, greaterThan(future + 1));
      expect(state.categoryUpdatedAt['custom'], greaterThan(future));
      expect(state.categoryUpdatedAt['other'], 88);
      expect(state.deletedCategoryTimestamps.containsKey('custom'), isFalse);
    },
  );

  test('empty placeholder never replaces an existing split archive', () async {
    await store.save(const AppPersistedState(stories: [book]));
    final files = await names();
    await file.writeAsString('{}');
    final fresh = open();
    await expectLater(fresh.load(), throwsA(isA<StateReadFailure>()));
    await expectLater(
      fresh.save(const AppPersistedState()),
      throwsA(isA<StateConflict>()),
    );
    expect(await file.readAsString(), '{}');
    expect(await read(files.single), book.toJson());
  });

  test('a local manifest or malformed story export cannot masquerade as a portable backup', () async {
    await store.save(const AppPersistedState(stories: [book]));
    for (final raw in [
      await file.readAsString(),
      '{"kind":"novelai-stories","version":1,"stories":[null]}',
      '{"kind":"novelai-stories","version":2,"stories":[]}',
    ]) {
      expect(() => store.parseBackupJson(raw), throwsFormatException);
    }
  });

  test('verified legacy rollback can repair a corrupt object with the same digest name', () async {
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'stories': [book.toJson()],
      }),
    );
    await store.load();
    final damaged = File(p.join(objects.path, (await names()).single));
    final headerBefore = await file.readAsString();
    await damaged.writeAsString('damaged');
    final fresh = open();
    await expectLater(fresh.load(), throwsA(isA<StateReadFailure>()));
    await fresh.recover(previous: true);
    final recovery = Directory(p.join(file.parent.path, 'Recovery'));
    final kept = await recovery
        .list()
        .where((f) => f is File)
        .asyncMap((f) => (f as File).readAsString())
        .toList();
    expect(kept, unorderedEquals([headerBefore, 'damaged']));
    expect((await open().load()).stories.single.content, book.content);
  });

  for (final version in [1, 2]) {
    test(
      'v$version verifies and splits settings, books, scripts and full statistics',
      () async {
        final secret = const Uuid().v4();
        final body = '旧文🌙\n' * 18000;
        final full = book.copyWith(
          content: body,
          snapshots: [
            for (var i = 0; i < 15; i++)
              StorySnapshot(id: '$i', label: '存档$i', content: '$body$i'),
          ],
        );
        final raw = <String, dynamic>{
          'version': version,
          'novelAiToken': secret,
          'stories': [full.toJson(), other.toJson()],
          'deletedStoryIds': {'old': 11},
          'activeStoryId': 'b',
          'storyProgress': {
            'a': const StoryProgress(
              positions: {'abc': (cursor: 123, edit: .5, read: .4)},
            ).toJson(),
          },
          'storyScripts': [
            const StoryScript(
              id: 's',
              name: 'test',
              source: 'local-script',
              enabled: true,
            ).toJson(),
          ],
          'storyEvents': [
            for (var i = 0; i < 800; i++)
              StoryUsageEvent(
                id: 'event-$i',
                storyId: 'a',
                timestampMs: 100 + i,
                charsAdded: i,
              ).toJson(),
          ],
        };
        if (version == 2) await CredentialVault().protect(raw);
        final legacy = jsonEncode(raw);
        await file.writeAsString(legacy);
        final loaded = await store.load();
        expect(loaded.novelAiToken, secret);
        final config = await header();
        expect(config['version'], 3);
        for (final text in [
          'stories',
          '旧文',
          'storyScripts',
          'event-799',
          'local-script',
          secret,
        ]) {
          expect(jsonEncode(config).contains(text), isFalse);
        }
        expect(config['usageRef'], startsWith('usage-'));
        final previous = await StateJournal.previous(file).readAsString();
        expect(previous.contains(secret), isFalse);
        expect(jsonDecode(previous)['stories'], raw['stories']);
        final files = await names();
        expect(files, hasLength(2));
        expect(await read(files.first), full.toJson());
        expect(await read(files.last), other.toJson());
        expect(
          await File(p.join(objects.path, files.first)).length(),
          lessThan(legacy.length ~/ 10),
        );
        final reloaded = await open().load();
        expect(reloaded.stories.first.snapshots.last.content, '${body}14');
        expect(reloaded.activeStoryId, 'b');
        expect(reloaded.storyProgress['a']!.positions['abc']!.cursor, 123);
        expect(reloaded.storyScripts.single.source, 'local-script');
        expect(reloaded.storyScripts.single.enabled, isTrue);
        expect(reloaded.storyEvents.length, 800);
        expect(reloaded.storyEvents.last.charsAdded, 799);
        expect(reloaded.novelAiToken, secret);
        expect(reloaded.deletedStoryIds, {'old': 11});
        expect(await header(), config);
      },
    );
  }

  test('config edits reuse both books, changing a single story only replaces that book', () async {
    await store.save(const AppPersistedState(stories: [book, other]));
    final ids = await names();
    final original = await header();
    final first = File(p.join(objects.path, ids.first));
    await first.setLastModified(DateTime.utc(2020));
    final stamp = await first.lastModified();
    await store.save(
      const AppPersistedState(sidebarExpanded: false, stories: [book, other]),
    );
    expect((await header())['bookshelfRef'], original['bookshelfRef']);
    expect(await names(), ids);
    expect(await first.lastModified(), stamp);
    await store.save(
      AppPersistedState(
        stories: [
          book,
          other.copyWith(content: '新章节'),
        ],
      ),
    );
    final updated = await names();
    expect(updated.first, ids.first);
    expect(updated.last, isNot(ids.last));
    expect(await first.lastModified(), stamp);
    expect((await open().load()).stories.last.content, '新章节');
  });

  test('failed migration never changes the source or enables writes', () async {
    final legacy = jsonEncode({
      'stories': [book.toJson()],
    });
    await file.writeAsString(legacy);
    await File(objects.path).writeAsString('not a directory');
    await expectLater(store.load(), throwsA(isA<StateReadFailure>()));
    await expectLater(
      store.save(const AppPersistedState()),
      throwsA(isA<StateConflict>()),
    );
    expect(await file.readAsString(), legacy);
    expect(await File(objects.path).readAsString(), 'not a directory');
    expect(await StateJournal.previous(file).exists(), isFalse);
  });

  for (final missing in [true, false]) {
    test(
      '${missing ? 'missing' : 'damaged'} book blocks writes until verified recovery',
      () async {
        await store.save(const AppPersistedState(stories: [book]));
        await store.save(const AppPersistedState(stories: [other]));
        final main = await file.readAsString();
        final target = File(p.join(objects.path, (await names()).single));
        if (missing) {
          await target.delete();
        } else {
          await target.writeAsBytes(gzip.encode(utf8.encode('{}')));
        }
        final fresh = open();
        await expectLater(fresh.load(), throwsA(isA<StateReadFailure>()));
        await expectLater(
          fresh.save(const AppPersistedState()),
          throwsA(isA<StateConflict>()),
        );
        expect(await file.readAsString(), main);
        await fresh.recover(previous: true);
        expect((await open().load()).stories.single.content, book.content);
        final quarantined = await Directory(
          p.join(file.parent.path, 'Recovery'),
        ).list().single;
        expect(await (quarantined as File).readAsString(), main);
      },
    );
  }

  test('deleted starter cannot be implicitly re-created on reopen', () async {
    const id = 'starter-story-tavern';
    await store.save(const AppPersistedState(deletedStoryIds: {id: 3}));
    expect((await open().load()).stories.map((s) => s.id), isNot(contains(id)));
  });

  test('legacy combined and separate backups restore marks and leave other sections untouched', () async {
    final app = AppController(storage: store);
    addTearDown(app.dispose);
    final mixed = store.buildPortableBackupJson(
      const AppPersistedState(
        stories: [book],
        deletedStoryIds: {'gone': 454},
        deletedSnippetIds: {'absent': 333},
      ),
    );
    app.importBackupJson(mixed);
    final config = jsonDecode(app.exportBackupJson()) as Map;
    expect(config.containsKey('stories'), isFalse);
    expect(config.containsKey('storyEvents'), isFalse);
    expect(jsonEncode(config).contains(book.content), isFalse);
    final story = jsonDecode(app.exportStoriesJson()) as Map;
    expect(story.keys, containsAll(['kind', 'stories']));
    expect(story.containsKey('prefs'), isFalse);
    expect(story.containsKey('snippets'), isFalse);
    expect(jsonEncode(story), contains(book.content));
    expect(
      store.parseBackupJson(jsonEncode(story)).deletedStoryIds['gone'],
      454,
    );
    expect(
      store.parseBackupJson(jsonEncode(config)).deletedSnippetIds['absent'],
      333,
    );
    final before = jsonDecode(app.exportBackupJson()) as Map
      ..remove('exportedAt')
      ..remove('updatedAt');
    app.importBackupJson(
      jsonEncode({
        ...story,
        'stories': [
          other.toPortableJson(),
          {'id': 'a', 'deleted': true, 'updatedAt': 9999},
        ],
        'prefs': {
          'workflow': {'updatedAt': 99999},
        },
      }),
    );
    expect(
      jsonDecode(app.exportBackupJson()) as Map
        ..remove('exportedAt')
        ..remove('updatedAt'),
      before,
    );
    expect(await app.saveNow(), isTrue);
    final result = await open().load();
    expect(result.stories.map((s) => s.id), containsAll(['a', 'b']));
    expect(result.deletedStoryIds, {'gone': 454});
  });
}
