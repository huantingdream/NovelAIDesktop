import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/credential_vault.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _phrase = 'test-only migration phrase';
const _token = 'fixture-login-marker';
const _profile = AiProfile(
  id: 'profile',
  name: '配置甲',
  protocol: AiProtocol.openai,
  baseUrl: 'https://example.invalid/v1',
  model: 'fixture',
  apiKey: 'fixture-api-marker',
  customSystemPrompt: 'fixture-instructions-marker',
);
const _config = GoogleDriveConfig(
  clientId: 'test-client',
  clientSecret: 'fixture-secret-marker',
  accountEmail: 'test@example.invalid',
  accessToken: 'fixture-authorization-marker',
  refreshToken: 'fixture-refresh-marker',
  tokenExpiresAtMs: 4000000000000,
  rootFolderId: 'root-folder',
  deviceId: 'test',
  autoSync: false,
  syncConfig: true,
  syncStats: true,
);
const _privateName = GoogleDriveService.privateFileName;
const _syncName = 'nai-desktop-sync-test.json';
const _bookName = 'nai-desktop-sync-books-v1-test.json';
final _rejected = throwsA(isA<VaultUnavailable>());

void _expectNoSecrets(String raw) {
  for (final value in [
    _phrase,
    _token,
    _profile.apiKey,
    _config.accessToken,
    _config.refreshToken,
    _config.clientSecret,
  ]) {
    expect(raw.contains(value), isFalse);
  }
}

class _Drive {
  late final service = GoogleDriveService(client: MockClient(_respond));
  String? credentials, snapshot, bookSnapshot;
  final uploads = <String>[];
  int reads = 0, writes = 0;
  void Function()? onStartUpload, onDownload;

  Future<http.Response> _respond(http.Request req) async {
    expect(req.headers['authorization'], 'Bearer ${_config.accessToken}');
    final path = req.url.path;
    if (req.method == 'GET' && path == '/drive/v3/files') {
      expect(req.url.queryParameters['spaces'], 'appDataFolder');
      final query = req.url.queryParameters['q']!;
      expect(query, contains("'appDataFolder' in parents"));
      final found =
          query.contains("name = '$_privateName'") && credentials != null;
      return http.Response(
        found ? '{"files":[{"id":"private"}]}' : '{"files":[]}',
        200,
      );
    }
    if (req.method == 'GET') {
      expect(path, '/drive/v3/files/private');
      expect(req.url.queryParameters['alt'], 'media');
      reads++;
      onDownload?.call();
      return http.Response.bytes(utf8.encode(credentials!), 200);
    }
    if (req.method == 'PUT') {
      writes++;
      final data = utf8.decode(req.bodyBytes);
      _expectNoSecrets(data);
      if (path == '/sessions/$_privateName') {
        credentials = data;
      } else if (path == '/sessions/$_bookName') {
        bookSnapshot = data;
      } else {
        expect(path, '/sessions/$_syncName');
        snapshot = data;
      }
      return http.Response('{"id":"saved"}', 200);
    }
    final String name;
    if (req.method == 'PATCH') {
      expect(path, '/upload/drive/v3/files/private');
      name = _privateName;
    } else {
      expect(req.method, 'POST');
      expect(path, '/upload/drive/v3/files');
      final meta = jsonDecode(req.body) as Map;
      expect(meta['parents'], ['appDataFolder']);
      name = meta['name'] as String;
    }
    uploads.add('${req.method} $name');
    onStartUpload?.call();
    return http.Response(
      '{}',
      200,
      headers: {'location': 'https://www.googleapis.com/sessions/$name'},
    );
  }
}

class _Storage extends StorageService {
  _Storage({required super.customFilePath});
  bool reject = false;

  @override
  Future<void> save(AppPersistedState state) async {
    if (reject) throw const FileSystemException();
    await super.save(state);
  }
}

Future<({AppController app, _Storage storage})> _device(_Drive drive) async {
  final dir = await Directory.systemTemp.createTemp('credential_test_');
  final storage = _Storage(customFilePath: p.join(dir.path, 'state.json'));
  final app = AppController(
    storage: storage,
    driveService: drive.service,
    authService: NovelAiAuthService(
      client: MockClient(
        (_) async => http.Response('{"tier":1,"active":true}', 200),
      ),
    ),
  );
  addTearDown(() async {
    await app.saveNow();
    app.dispose();
    await dir.delete(recursive: true);
  });
  app.updateDriveConfig(_config);
  return (app: app, storage: storage);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Share one actual password-protected export across tests. No mock cipher.
  late String sample;
  setUpAll(() async {
    final drive = _Drive();
    final (:app, :storage) = await _device(drive);
    app.upsertAiProfile(_profile);
    app.upsertAiProfile(_profile.copyWith(id: 'blank', apiKey: ''));
    await app.loginWithToken(_token);
    sample = await app.exportCredentials(_phrase, toDrive: true);
    expect(drive.uploads, ['POST $_privateName']);
    expect(drive.credentials, sample);
    _expectNoSecrets(await File(storage.customFilePath!).readAsString());
  });

  test(
    'ordinary backup and sync omit local and transferable credentials',
    () async {
      final drive = _Drive()..credentials = sample;
      final (:app, :storage) = await _device(drive);
      app.upsertAiProfile(_profile);
      await app.loginWithToken(_token);
      final sync = await app.syncGoogleDriveNow();
      expect(sync.uploadedSnapshot, isTrue);
      expect(drive.uploads, ['POST $_bookName', 'POST $_syncName']);
      expect(drive.reads, 0);
      expect(drive.credentials, sample);
      expect(jsonDecode(drive.snapshot!), isNot(contains('stories')));
      expect(jsonDecode(drive.bookSnapshot!)['stories'], isNotEmpty);
      for (final raw in [
        app.exportBackupJson(),
        drive.snapshot!,
        drive.bookSnapshot!,
      ]) {
        _expectNoSecrets(raw);
        expect(raw, isNot(contains('credentialBox')));
        expect(raw, isNot(contains(CredentialVault.portable)));
        expect(raw, isNot(contains(_profile.customSystemPrompt)));
      }
      final stored = await storage.load();
      expect(stored.drive.refreshToken, _config.refreshToken);
      expect(stored.aiProfiles.single.apiKey, _profile.apiKey);
    },
  );

  test(
    'invalid files and bad passwords leave the current account untouched',
    () async {
      final drive = _Drive()
        ..credentials = 'x' * (CredentialVault.maxLength + 1);
      final app = (await _device(drive)).app;
      await app.loginWithToken('before');
      await expectLater(app.exportCredentials('short'), throwsFormatException);
      await expectLater(app.previewCredentials(_phrase, file: '{}'), _rejected);
      await expectLater(app.previewCredentials(_phrase), _rejected);
      await expectLater(
        app.previewCredentials('wrong $_phrase', file: sample),
        _rejected,
      );
      expect(app.novelAiToken, 'before');
      expect(app.aiProfiles, isEmpty);
      expect(drive.reads, 1);
      expect(drive.writes, 0);
    },
  );

  test('file preview requires confirmation, survives a failed disk write and preserves local settings', () async {
    final drive = _Drive();
    final (:app, :storage) = await _device(drive);
    app.upsertAiProfile(
      _profile.copyWith(
        name: 'Local',
        apiKey: 'old',
        customSystemPrompt: 'Local instructions',
      ),
    );
    _expectNoSecrets(sample);
    final envelope = jsonDecode(sample) as Map;
    expect(envelope.keys, unorderedEquals(['kind', 'box', 'salt']));
    expect(envelope['kind'], CredentialVault.portable);
    final plan = await app.previewCredentials(_phrase, file: sample);
    expect(plan.profileCount, 1);
    expect(plan.providers, ['https://example.invalid']);
    expect(plan.replacesLogin, isTrue);
    expect(app.isLoggedIn, isFalse);
    expect(app.activeAiProfile!.apiKey, 'old');
    storage.reject = true;
    await expectLater(
      app.applyCredentials(plan),
      throwsA(isA<GoogleDriveException>()),
    );
    expect(app.isLoggedIn, isFalse);
    expect(app.activeAiProfile!.apiKey, 'old');
    storage.reject = false;
    await app.applyCredentials(plan);
    await app.refreshSubscription(silent: true);
    expect(app.novelAiToken, _token);
    expect(app.aiProfiles.single.name, 'Local');
    expect(app.activeAiProfile!.customSystemPrompt, 'Local instructions');
    expect((await storage.load()).aiProfiles.single.apiKey, _profile.apiKey);
    _expectNoSecrets(await File(storage.customFilePath!).readAsString());
    expect(drive.reads, 0);
    expect(drive.writes, 0);
    await expectLater(app.applyCredentials(plan), _rejected);
  });

  test(
    'same token preserves working images while a different token clears them',
    () async {
      final drive = _Drive()..credentials = sample;
      final app = (await _device(drive)).app;
      await app.loginWithToken(_token);
      app.upsertAiProfile(_profile.copyWith(apiKey: 'old'));
      final images = StudioImages(
        items: [
          for (final purpose in ImagePurpose.values)
            StudioImage(
              bytes: Uint8List.fromList([1, 2, 3]),
              name: 'canvas.png',
              purpose: purpose,
              strength: .7,
            ),
        ],
      );
      app.updateStudioImages(images);
      final sameLogin = await app.previewCredentials(_phrase, file: sample);
      await app.applyCredentials(sameLogin);
      expect(app.studioImages, same(images));
      expect(sameLogin.replacesLogin, isFalse);
      expect(app.aiProfiles.single.apiKey, _profile.apiKey);

      await app.loginWithToken('another-login');
      app.updateStudioImages(images);
      final changed = await app.previewCredentials(_phrase);
      expect(changed.replacesLogin, isTrue);
      await app.applyCredentials(changed);
      await app.refreshSubscription(silent: true);
      expect(app.studioImages.items, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('a wrong passphrase cannot overwrite the existing Drive file', () async {
    final drive = _Drive()..credentials = sample;
    final app = (await _device(drive)).app;
    app.upsertAiProfile(_profile.copyWith(apiKey: 'replacement'));
    await expectLater(
      app.exportCredentials('wrong $_phrase', toDrive: true),
      _rejected,
    );
    expect(drive.reads, 1);
    expect(drive.uploads, isEmpty);
    expect(drive.credentials, sample);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('replacing a Drive export requires the old password and keeps Google grants local', () async {
    final drive = _Drive()..credentials = sample;
    final app = (await _device(drive)).app;
    app.upsertAiProfile(_profile.copyWith(apiKey: 'replacement'));
    final next = await app.exportCredentials(_phrase, toDrive: true);
    expect(drive.uploads, ['PATCH $_privateName']);
    expect(drive.credentials, next);
    expect(next, isNot(sample));
    final clear = await CredentialVault.decryptTransfer(next, _phrase);
    expect(clear.keys, ['aiProfiles']);
    final expected = _profile.toJson()..remove('customSystemPrompt');
    expect((clear['aiProfiles'] as List).single, {
      ...expected,
      'apiKey': 'replacement',
    });
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('repeated Drive import never redirects credentials to a same-ID profile on another host', () async {
    final drive = _Drive()..credentials = sample;
    final app = (await _device(drive)).app;
    app.upsertAiProfile(
      _profile.copyWith(baseUrl: 'https://other.invalid', apiKey: 'unrelated'),
    );
    for (var i = 0; i < 2; i++) {
      final plan = await app.previewCredentials(_phrase);
      await app.applyCredentials(plan);
      await app.refreshSubscription(silent: true);
      expect(app.aiProfiles, hasLength(2));
      expect(app.aiProfiles.first.apiKey, 'unrelated');
      expect(app.aiProfiles.last.baseUrl, _profile.baseUrl);
      expect(app.aiProfiles.last.apiKey, _profile.apiKey);
      expect(app.aiProfiles.last.id, isNot(_profile.id));
    }
    expect(drive.reads, 2);
    expect(drive.writes, 0);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a Drive switch during download or a login change before confirmation invalidates the import', () async {
    final drive = _Drive()..credentials = sample;
    final app = (await _device(drive)).app;
    drive.onDownload = () => app.updateDriveConfig(
      _config.copyWith(accountEmail: 'different@example.invalid'),
    );
    await expectLater(app.previewCredentials(_phrase), _rejected);
    expect(app.drive.accountEmail, 'different@example.invalid');
    final plan = await app.previewCredentials(_phrase, file: sample);
    await app.loginWithToken('new-login');
    await expectLater(app.applyCredentials(plan), _rejected);
    expect(app.novelAiToken, 'new-login');
    expect(app.aiProfiles, isEmpty);
  });

  test('an account change after Drive starts POST or PATCH cancels the payload PUT', () async {
    for (final existing in [null, sample]) {
      var current = true;
      final drive = _Drive()
        ..credentials = existing
        ..onStartUpload = () => current = false;
      await expectLater(
        drive.service.transferCredentials(
          config: _config,
          stillCurrent: () => current,
          encrypted: sample,
          verifyReplacement: (previous) async => expect(previous, sample),
        ),
        _rejected,
      );
      expect(drive.uploads, [
        '${existing == null ? 'POST' : 'PATCH'} $_privateName',
      ]);
      expect(drive.writes, 0);
      expect(drive.credentials, existing);
    }
  });
}
