import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/credential_vault.dart';
import 'package:novel_ai_desktop/core/services/state_journal.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late File file;
  late StorageService storage;
  const original = StoryDocument(id: 'novel', title: '序', content: '雪地。');
  const first = AppPersistedState(stories: [original]);
  const uuid = Uuid();

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('nai-state-');
    addTearDown(() => dir.delete(recursive: true));
    file = File(p.join(dir.path, 'state.json'));
    storage = StorageService(customFilePath: file.path);
  });

  test(
    'credential reset creates a separate device key only on the next sign-in',
    () async {
      const channel = MethodChannel('novelai_desktop/window');
      final mock =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final reader = CredentialVault.testReader;
      CredentialVault.testReader = null;
      addTearDown(() {
        CredentialVault.testReader = reader;
        mock.setMockMethodCallHandler(channel, null);
      });
      final slots = <String, Uint8List>{};
      var locked = false;
      final writes = <String>[];
      mock.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getStorageKey');
        final args = call.arguments;
        final id = args is Map ? args['keyId'] as String : '';
        final create = args is Map ? args['create'] as bool : args as bool;
        if (id.isEmpty && locked) throw PlatformException(code: 'unavailable');
        if (create && !slots.containsKey(id)) {
          writes.add(id);
          slots[id] = Uint8List(32)..first = slots.length + 1;
        }
        return slots[id];
      });
      StorageService open() => StorageService(customFilePath: file.path);
      final token = uuid.v4();
      await open().save(
        AppPersistedState(novelAiToken: token, stories: [original]),
      );
      final before = await file.readAsString();
      locked = true;
      final working = open();
      await expectLater(working.load(), throwsA(isA<StateReadFailure>()));
      expect(await file.readAsString(), before);
      await working.recover(resetLogin: true);
      expect((await working.load()).stories.single.id, original.id);
      final keyId =
          jsonDecode(await file.readAsString())['credentialKeyId'] as String;
      expect(keyId, matches(RegExp(r'^[a-f0-9]{32}$')));
      expect(writes, ['']);
      final newToken = uuid.v4();
      await working.save(
        AppPersistedState(novelAiToken: newToken, stories: [original]),
      );
      expect(writes, ['', keyId]);
      expect((await open().load()).novelAiToken, newToken);
      expect((await file.readAsString()).contains(newToken), isFalse);
      expect((await file.readAsString()).contains(token), isFalse);
      final copy =
          await Directory(p.join(file.parent.path, 'Recovery')).list().single
              as File;
      expect(await copy.readAsString(), before);
      locked = false;
      final legacy = jsonDecode(before) as Map<String, dynamic>;
      await CredentialVault().unlock(legacy);
      expect(legacy['novelAiToken'], token);
    },
  );

  test('v1 credentials migrate once without dropping old fields or retaining plaintext copies', () async {
    final secrets = List.generate(6, (_) => uuid.v4());
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'novelAiToken': secrets[0],
        'aiProfiles': [
          {'id': 'demo', 'apiKey': secrets[1]},
        ],
        'drive': {
          'clientId': 'test',
          'clientSecret': secrets[2],
          'refreshToken': secrets[3],
          'accessToken': secrets[4],
        },
        'proxy': {'customUrl': 'http://user:${secrets[5]}@localhost:8080'},
        'stories': [original.toJson()],
        'customEstimateCost': '23',
        'futureSetting': 'kept',
      }),
    );
    await storage.load();
    final encrypted = await file.readAsString();
    final json = jsonDecode(encrypted);
    expect(json['version'], 3);
    expect(json.containsKey('stories'), isFalse);
    expect(json['bookshelfRef'], isNotEmpty);
    expect(json['futureSetting'], 'kept');
    expect(json['credentialBox'], isNotEmpty);
    final reopened = StorageService(customFilePath: file.path);
    final state = await reopened.load();
    expect(await file.readAsString(), encrypted);
    expect(state.novelAiToken, secrets[0]);
    expect(state.aiProfiles.single.apiKey, secrets[1]);
    expect(state.drive.clientSecret, secrets[2]);
    expect(state.drive.refreshToken, secrets[3]);
    expect(state.drive.accessToken, secrets[4]);
    expect(state.proxy.customUrl, contains(secrets[5]));
    expect(state.customEstimateCost, 23);
    expect(state.stories.single.content, original.content);
    await reopened.save(state);
    for (final saved in [
      encrypted,
      await StateJournal.previous(file).readAsString(),
      await file.readAsString(),
      storage.buildPortableBackupJson(state),
    ]) {
      expect(secrets.any(saved.contains), isFalse);
    }
  });

  test(
    'bad data, duplicate profile IDs and a future version block writes',
    () async {
      for (final bad in [
        '{',
        '{"stories":[null]}',
        '{"drive":42}',
        '{"aiProfiles":[{"id":"a"},{"id":"a"}]}',
        '{"version":99}',
      ]) {
        await file.writeAsString(bad);
        await expectLater(storage.load(), throwsA(isA<StateReadFailure>()));
        await expectLater(storage.save(first), throwsA(isA<StateConflict>()));
        if (bad.contains('version')) {
          await expectLater(storage.recover(), throwsA(isA<StateConflict>()));
        }
        expect(await file.readAsString(), bad);
      }
    },
  );

  test('interrupted UTF-8 can be quarantined and restored from the previous revision', () async {
    await storage.save(first);
    await storage.save(const AppPersistedState());
    final damaged = [...utf8.encode('{"stories":["'), 0xe4];
    await file.writeAsBytes(damaged);
    await expectLater(
      storage.load(),
      throwsA(
        isA<StateReadFailure>().having(
          (e) => e.hasPrevious,
          'has previous',
          true,
        ),
      ),
    );
    await storage.recover(previous: true);
    expect((await storage.load()).stories.single.content, original.content);
    final recovery = Directory(p.join(file.parent.path, 'Recovery'));
    final copy = (await recovery.list().single) as File;
    expect(await copy.readAsBytes(), damaged);
  });

  test('recovery cannot replace a file repaired by someone else', () async {
    await file.writeAsString('{');
    await expectLater(storage.load(), throwsA(isA<StateReadFailure>()));
    final fixed = jsonEncode({
      'stories': [original.toJson()],
    });
    await file.writeAsString(fixed);
    await expectLater(storage.recover(), throwsA(isA<StateConflict>()));
    expect(await file.readAsString(), fixed);
  });

  test(
    'previous file I/O failure leaves main intact and the queue can retry',
    () async {
      await storage.save(first);
      final before = await file.readAsString();
      final blocked = await Directory(StateJournal.previous(file).path)
          .create();
      await expectLater(
        storage.save(const AppPersistedState()),
        throwsA(isA<FileSystemException>()),
      );
      expect(await file.readAsString(), before);
      expect(
        await file.parent.list().any((e) => e.path.endsWith('.tmp')),
        isFalse,
      );
      await blocked.delete();
      await storage.save(const AppPersistedState());
      expect((await storage.load()).stories.single.id, 'starter-story-tavern');
      expect(await StateJournal.previous(file).readAsString(), before);
    },
  );

  test(
    'key loss does not erase local content or silently discard login',
    () async {
      await storage.save(
        AppPersistedState(novelAiToken: uuid.v4(), stories: [original]),
      );
      final before = await file.readAsString();
      for (final key in [null, Uint8List(32)]) {
        final foreign = StorageService(
          customFilePath: file.path,
          keyReader: (_) async => key,
        );
        await expectLater(
          foreign.load(),
          throwsA(
            isA<StateReadFailure>().having((e) => e.locked, 'locked', true),
          ),
        );
        await expectLater(foreign.save(first), throwsA(isA<StateConflict>()));
        expect(await file.readAsString(), before);
      }
      final fresh = StorageService(
        customFilePath: file.path,
        keyReader: (_) async => null,
      );
      await expectLater(fresh.load(), throwsA(isA<StateReadFailure>()));
      await fresh.recover(resetLogin: true);
      final state = await fresh.load();
      expect(state.stories.single.content, original.content);
      expect(state.novelAiToken, isEmpty);
    },
  );

  test(
    'unavailable platform key never downgrades to a cleartext write',
    () async {
      await storage.save(first);
      final before = await file.readAsString();
      final locked = StorageService(
        customFilePath: file.path,
        keyReader: (_) async => throw StateError('locked'),
      );
      await locked.load();
      await expectLater(
        locked.save(AppPersistedState(novelAiToken: uuid.v4())),
        throwsException,
      );
      expect(await file.readAsString(), before);
    },
  );

  test('destination changes invalidate the encrypted credentials', () async {
    await storage.save(AppPersistedState(novelAiToken: uuid.v4()));
    final obj = jsonDecode(await file.readAsString());
    obj['apiBaseUrl'] = 'https://example.invalid';
    await file.writeAsString(jsonEncode(obj));
    await expectLater(
      storage.load(),
      throwsA(isA<StateReadFailure>().having((e) => e.locked, 'locked', true)),
    );
  });

  test(
    'only one competing writer succeeds even for initially missing state',
    () async {
      final other = StorageService(customFilePath: file.path);
      await Future.wait([storage.load(), other.load()]);
      final writes = await Future.wait(
        [storage, other].map((writer) async {
          try {
            await writer.save(first);
            return true;
          } on StateConflict {
            return false;
          }
        }),
      );
      expect(writes, unorderedEquals([true, false]));
      expect((await storage.load()).stories.single.content, original.content);
    },
  );

  test('an edited copy of the default story can be recovered without overwriting the local original', () async {
    final app = AppController(storage: storage);
    addTearDown(app.dispose);
    final local = app.activeStory;
    final edited = local.copyWith(content: '从备份找回的正文', updatedAtMs: 200);
    final backup = storage.buildPortableBackupJson(
      AppPersistedState(stories: [edited]),
    );
    expect(app.backupStoryConflicts(app.exportStoriesJson()), isEmpty);
    expect(app.backupStoryConflicts(backup), [edited.title]);
    app.importBackupJson(backup);
    expect(app.stories.single.content, local.content);
    app.importBackupJson(backup, copyConflictingStories: true);
    expect(await app.saveNow(), isTrue);
    final saved = (await storage.load()).stories;
    expect(saved.map((s) => s.content), [local.content, edited.content]);
    expect(saved.last.id, isNot(local.id));
  });

  test('corrupt protected.json does not block startup recovery', () async {
    await storage.save(first);
    final storesDir = Directory('${file.path}.stores');
    expect(await storesDir.exists(), isTrue);
    final pins = File(p.join(storesDir.path, 'protected.json'));
    await pins.writeAsString('{corrupt-json');
    await file.writeAsString('{truncated');

    await expectLater(storage.load(), throwsA(isA<StateReadFailure>()));
    await storage.recover();
    final loaded = await storage.load();
    expect(loaded.stories, isNotEmpty);
    expect(jsonDecode(await pins.readAsString()), isA<List<dynamic>>());
  });
}
