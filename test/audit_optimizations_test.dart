import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/story_script.dart';
import 'package:novel_ai_desktop/core/services/ai_prompt_service.dart';
import 'package:novel_ai_desktop/core/services/cache_budget.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/image_archive.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/platform_opener.dart';
import 'package:novel_ai_desktop/core/services/png_metadata.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/story_script_runner.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/features/shell/desktop_shell.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';
import 'package:novel_ai_desktop/shared/widgets/interactive_guide_dialog.dart';
import 'package:novel_ai_desktop/shared/widgets/usage_charts.dart';
import 'package:path/path.dart' as p;

class _FakeSyncDrive extends GoogleDriveService {
  _FakeSyncDrive()
    : super(client: MockClient((_) => throw StateError('No network')));

  int readCalls = 0;
  int writeCalls = 0;
  int directWrites = 0;
  bool failNextRead = false;
  final Map<String, String> files = {};

  @override
  Future<
    ({
      List<String> remotePayloads,
      String? fileId,
      GoogleDriveConfig updatedConfig,
    })
  >
  readSyncSnapshots({required GoogleDriveConfig config}) async {
    readCalls++;
    if (failNextRead) {
      failNextRead = false;
      throw const GoogleDriveException('simulated failure');
    }
    final name = 'nai-desktop-sync-${config.deviceId}.json';
    return (
      remotePayloads: const <String>[],
      fileId: files.containsKey(name) ? 'id-$name' : null,
      updatedConfig: config.copyWith(configFileId: 'id-$name'),
    );
  }

  @override
  Future<GoogleDriveConfig> writeSyncSnapshot({
    required GoogleDriveConfig config,
    required String? fileId,
    required String localPayloadJson,
    bool verifyRemote = true,
  }) async {
    writeCalls++;
    if (!verifyRemote) directWrites++;
    final name = 'nai-desktop-sync-${config.deviceId}.json';
    files[name] = localPayloadJson;
    return config.copyWith(
      configFileId: fileId ?? 'id-$name',
      lastSyncAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  Future<({List<DriveLegacyFolder> folders, GoogleDriveConfig updatedConfig})>
  scanLegacyFolders({required GoogleDriveConfig config}) async =>
      (folders: const <DriveLegacyFolder>[], updatedConfig: config);

  @override
  Future<({List<DriveCloudImage> images, GoogleDriveConfig updatedConfig})>
  listCloudImages({required GoogleDriveConfig config, int limit = -1}) async =>
      (images: const <DriveCloudImage>[], updatedConfig: config);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('writeSyncSnapshot skips re-uploading unchanged books snapshot while keeping exact ownBooksDigest', () async {
    final files = <String, String>{};
    var booksPutCount = 0;
    final service = GoogleDriveService(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/drive/v3/files') {
          final q = req.url.queryParameters['q'] ?? '';
          return http.Response(
            jsonEncode({
              'files': [
                for (final name in files.keys)
                  if (q.contains("name = '$name'"))
                    {'id': 'id-$name', 'name': name},
              ],
            }),
            200,
          );
        }
        if (req.method == 'GET' && req.url.queryParameters['alt'] == 'media') {
          final id = req.url.pathSegments.last;
          final name = id.substring(3);
          return http.Response.bytes(utf8.encode(files[name] ?? ''), 200);
        }
        if (req.method == 'POST' && req.url.path == '/upload/drive/v3/files') {
          final meta = jsonDecode(req.body) as Map<String, dynamic>;
          final name = meta['name'] as String;
          return http.Response(
            '{}',
            200,
            headers: {'location': 'https://example.invalid/upload/$name'},
          );
        }
        if (req.method == 'PATCH' &&
            req.url.path.startsWith('/upload/drive/v3/files/')) {
          final id = req.url.pathSegments.last;
          return http.Response(
            '{}',
            200,
            headers: {
              'location': 'https://example.invalid/upload/${id.substring(3)}',
            },
          );
        }
        if (req.method == 'PUT') {
          final name = req.url.pathSegments.last;
          if (name.contains('books-v1-')) booksPutCount++;
          files[name] = utf8.decode(req.bodyBytes);
          return http.Response(jsonEncode({'id': 'id-$name'}), 200);
        }
        return http.Response('unexpected ${req.method} ${req.url}', 500);
      }),
    );

    const cfg = GoogleDriveConfig(
      accessToken: 'tok',
      tokenExpiresAtMs: 4000000000000,
      rootFolderId: 'root',
      deviceId: 'dev1',
      grantedScope: GoogleDriveService.driveScope,
      syncConfig: true,
      syncStats: true,
      autoSync: true,
    );
    final payload1 = jsonEncode({
      'kind': 'novelai-desktop-backup',
      'source': 'novelai-desktop',
      'version': 1,
      'exportedAt': 1000,
      'updatedAt': 1000,
      'presets': [
        {'id': 'p1', 'name': 'One', 'prompt': 'sky'},
      ],
      'stories': [
        {'id': 's1', 'title': 'Book', 'content': 'Once upon a time'},
      ],
    });
    final first = await service.writeSyncSnapshot(
      config: cfg,
      fileId: null,
      localPayloadJson: payload1,
    );
    expect(booksPutCount, 1);
    final booksName = 'nai-desktop-sync-books-v1-dev1.json';
    expect(
      first.ownBooksDigest,
      sha256.convert(utf8.encode(files[booksName]!)).toString(),
    );

    // Edit only a preset with newer volatile timestamps -> books upload skipped!
    final payload2 = jsonEncode({
      'kind': 'novelai-desktop-backup',
      'source': 'novelai-desktop',
      'version': 1,
      'exportedAt': 2000,
      'updatedAt': 2000,
      'presets': [
        {'id': 'p1', 'name': 'Two', 'prompt': 'sea'},
      ],
      'stories': [
        {'id': 's1', 'title': 'Book', 'content': 'Once upon a time'},
      ],
    });
    final second = await service.writeSyncSnapshot(
      config: first,
      fileId: first.configFileId,
      localPayloadJson: payload2,
      verifyRemote: false,
    );
    expect(booksPutCount, 1);
    expect(second.ownBooksDigest, first.ownBooksDigest);
  });

  test('ensureValidToken deduplicates concurrent refreshes and stores rotated refresh_token', () async {
    var tokenCalls = 0;
    final gate = Completer<void>();
    final service = GoogleDriveService(
      client: MockClient((req) async {
        tokenCalls++;
        await gate.future;
        return http.Response(
          jsonEncode({
            'access_token': 'new-access',
            'refresh_token': 'rotated-refresh',
            'expires_in': 3600,
            'scope': GoogleDriveService.driveScope,
          }),
          200,
        );
      }),
    );

    const expired = GoogleDriveConfig(
      clientId: 'cid',
      refreshToken: 'old-refresh',
      accessToken: 'stale',
      tokenExpiresAtMs: 1,
    );
    final f1 = service.ensureValidToken(expired);
    final f2 = service.ensureValidToken(expired);
    gate.complete();
    final results = await Future.wait([f1, f2]);
    expect(tokenCalls, 1);
    expect(results[0].accessToken, 'new-access');
    expect(results[0].updatedConfig.refreshToken, 'rotated-refresh');
    expect(results[1].updatedConfig.refreshToken, 'rotated-refresh');
  });

  test('debounced upload falls back to full sync after failed issue and records syncBaseline', () async {
    final temp = await Directory.systemTemp.createTemp('nai-debounced-guard-');
    addTearDown(() => temp.delete(recursive: true));
    final drive = _FakeSyncDrive();
    final storage = StorageService(
      customFilePath: p.join(temp.path, 'state.json'),
    );
    const initial = GoogleDriveConfig(
      accessToken: 'tok',
      tokenExpiresAtMs: 4000000000000,
      rootFolderId: 'root',
      accountEmail: 'user@example.com',
      deviceId: 'devX',
      grantedScope: GoogleDriveService.driveScope,
      syncConfig: true,
      autoSync: true,
      conflictPolicy: DriveConflictPolicy.merge,
    );
    await storage.save(const AppPersistedState(drive: initial));
    final app = AppController(
      storage: storage,
      driveService: drive,
      driveUploadDebounce: const Duration(milliseconds: 50),
    );
    addTearDown(app.dispose);
    await app.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    // Normal debounced edit updates syncBaseline.
    drive.readCalls = 0;
    drive.writeCalls = 0;
    drive.directWrites = 0;
    app.upsertPreset(const Preset(id: 'p1', name: 'One', prompt: 'sky'));
    await app.saveNow();
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(drive.directWrites, 1);
    expect(app.drive.syncBaseline, isNotEmpty);

    // Simulate failed full sync, then edit again -> debounced path must pull first.
    drive.failNextRead = true;
    await app.syncGoogleDriveNow(silent: true);
    expect(app.driveSyncIssue, DriveSyncIssue.failed);
    drive.readCalls = 0;
    drive.directWrites = 0;
    app.upsertPreset(const Preset(id: 'p1', name: 'Two', prompt: 'sea'));
    await app.saveNow();
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(drive.readCalls, 1);
    expect(drive.directWrites, 0);
  });

  test(
    'CacheBudget evicts free Drive thumbnails before older paid Vibe vectors',
    () async {
      final root = await Directory.systemTemp.createTemp('nai-cache-tier-');
      addTearDown(() => root.delete(recursive: true));
      final vibe = File(p.join(root.path, 'vibes-v1', '${'b' * 64}.bin'));
      await vibe.parent.create(recursive: true);
      await vibe.writeAsString('1234');
      await vibe.setLastModified(DateTime(2020));

      final thumb = File(
        p.join(root.path, 'novelai_drive_thumbs', 'new_1.thumb'),
      );
      await thumb.parent.create(recursive: true);
      await thumb.writeAsString('5678');
      await thumb.setLastModified(DateTime(2026));

      final budget = CacheBudget(temporary: root, applicationCache: root);
      expect((await budget.scan(limitBytes: 4)).bytes, 4);
      expect(await thumb.exists(), isFalse);
      expect(await vibe.exists(), isTrue);
    },
  );

  test('ImageArchiveService.safeSegment blocks Windows reserved name after 72-char truncation', () {
    expect(ImageArchiveService.safeSegment('CON${' ' * 75}x'), '_CON');
    expect(ImageArchiveService.safeSegment('nul.${' ' * 75}z'), '_nul');
    expect(ImageArchiveService.safeSegment('normal'), 'normal');
  });

  test(
    'PlatformOpener.openUrl allows only http/https and respects native false',
    () async {
      const channel = MethodChannel('novelai_desktop/window');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openUrl') {
          calls.add(call.arguments as String);
          return false;
        }
        return null;
      });

      expect(PlatformOpener.isAllowedWebUrl('https://example.com/a'), isTrue);
      expect(PlatformOpener.isAllowedWebUrl('http://127.0.0.1:8080/'), isTrue);
      expect(PlatformOpener.isAllowedWebUrl('file:///etc/passwd'), isFalse);
      expect(PlatformOpener.isAllowedWebUrl('javascript:alert(1)'), isFalse);
      expect(PlatformOpener.isAllowedWebUrl(r'\\attacker\share'), isFalse);

      expect(await PlatformOpener.openUrl('file:///etc/passwd'), isFalse);
      expect(calls, isEmpty);
      if (Platform.isMacOS ||
          Platform.isWindows ||
          Platform.isAndroid ||
          Platform.isIOS) {
        expect(await PlatformOpener.openUrl('https://example.com/ok'), isFalse);
        expect(calls, ['https://example.com/ok']);
      }
    },
  );

  test('NovelAiAuthService does not forward custom proxy credentials to official host', () async {
    final seenHosts = <String>[];
    final service = NovelAiAuthService(
      apiBaseUrl: 'https://custom-relay.example.invalid',
      client: MockClient((req) async {
        seenHosts.add(req.url.host);
        return http.Response('not found', 404);
      }),
    );
    await expectLater(
      service.loginWithCredentials(
        email: 'a@b.com',
        password: 'secret-password',
      ),
      throwsA(isA<NovelAiAuthException>()),
    );
    expect(seenHosts, ['custom-relay.example.invalid']);
  });

  test('AiPromptService and NovelAiTextService use x-goog-api-key header and decode UTF-8 without charset', () async {
    late http.Request aiReq;
    final ai = AiPromptService(
      client: MockClient((req) async {
        aiReq = req;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': '中文测试成功'},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const {'content-type': 'application/json'},
        );
      }),
    );
    final profile = const AiProfile(
      id: 'g1',
      name: 'Gemini',
      protocol: AiProtocol.gemini,
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
      apiKey: 'secret-gemini-key',
      model: 'gemini-2.5-flash',
    );
    expect(await ai.testConnection(profile), contains('中文测试成功'));
    expect(aiReq.url.queryParameters.containsKey('key'), isFalse);
    expect(aiReq.headers['x-goog-api-key'], 'secret-gemini-key');

    late http.Request textReq;
    final text = NovelAiTextService(
      client: MockClient((req) async {
        textReq = req;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': '第一章摘要内容'},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
          headers: const {'content-type': 'application/json'},
        );
      }),
    );
    expect(
      await text.summarizeChapter(profile: profile, text: '正文内容'),
      '第一章摘要内容',
    );
    expect(textReq.url.queryParameters.containsKey('key'), isFalse);
    expect(textReq.headers['x-goog-api-key'], 'secret-gemini-key');
  });

  test('StoryScriptRunner compiles cleanly with 512 KiB stack limit', () async {
    final runner = StoryScriptRunner(true);
    try {
      await runner.start([
        const StoryScript(
          id: 's1',
          name: 'test',
          source: 'export const x: number = 1;',
        ),
      ], const StoryDocument(id: 'b1', title: 'Test', content: 'Hello'));
    } finally {
      await runner.dispose();
    }
  });

  testWidgets(
    'InteractiveGuideDialog clamps step counter when resizing across mobile breakpoint',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: const Scaffold(body: InteractiveGuideDialog(zh: true)),
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.text('下一条'));
        await tester.pumpAndSettle();
      }
      expect(find.text('5 / 5'), findsOneWidget);

      tester.view.physicalSize = const Size(500, 800);
      await tester.pumpAndSettle();
      expect(find.text('4 / 4'), findsOneWidget);
      expect(find.text('5 / 4'), findsNothing);
    },
  );

  testWidgets(
    'SettingsPage resyncs text controllers after external state change',
    (tester) async {
      final storage = _MemoryStorage();
      final app = AppController(storage: storage);
      addTearDown(app.dispose);
      app.setSettingsTabIndex(3);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(body: SettingsPage(controller: app)),
        ),
      );
      await tester.pumpAndSettle();
      app.updateEndpoints(
        apiUrl: 'https://new-auth.example.com',
        imageUrl: 'https://new-image.example.com',
        textUrl: 'https://new-text.example.com',
      );
      await tester.pumpAndSettle();
      expect(find.text('https://new-auth.example.com'), findsOneWidget);
      expect(find.text('https://new-image.example.com'), findsOneWidget);
      expect(find.text('https://new-text.example.com'), findsOneWidget);
    },
  );

  test('debounced upload preserves existing peer/usage/storyUsage syncBaseline entries', () async {
    final temp = await Directory.systemTemp.createTemp('nai-baseline-keep-');
    addTearDown(() => temp.delete(recursive: true));
    final drive = _FakeSyncDrive();
    final storage = StorageService(
      customFilePath: p.join(temp.path, 'state.json'),
    );
    const initial = GoogleDriveConfig(
      accessToken: 'tok',
      tokenExpiresAtMs: 4000000000000,
      rootFolderId: 'root',
      accountEmail: 'user@example.com',
      deviceId: 'devKeep',
      configFileId: 'id-nai-desktop-sync-devKeep.json',
      grantedScope: GoogleDriveService.driveScope,
      syncConfig: true,
      autoSync: false,
      conflictPolicy: DriveConflictPolicy.merge,
      syncBaseline: {
        'peer/other': 'hash-peer',
        'usage/day1': 'hash-usage',
        'storyUsage/day1': 'hash-story-usage',
      },
    );
    await storage.save(const AppPersistedState(drive: initial));
    final app = AppController(
      storage: storage,
      driveService: drive,
      driveUploadDebounce: const Duration(milliseconds: 50),
    );
    addTearDown(app.dispose);
    await app.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    drive.directWrites = 0;
    app.updateDriveConfig(app.drive.copyWith(autoSync: true));
    app.upsertPreset(const Preset(id: 'p1', name: 'One', prompt: 'sky'));
    await app.saveNow();
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(drive.directWrites, 1);
    expect(app.drive.syncBaseline['peer/other'], 'hash-peer');
    expect(app.drive.syncBaseline['usage/day1'], 'hash-usage');
    expect(app.drive.syncBaseline['storyUsage/day1'], 'hash-story-usage');
  });

  test(
    'saveStoryPosition flush does not drop pending syncable dirty tracking',
    () async {
      final temp = await Directory.systemTemp.createTemp('nai-dirty-keep-');
      addTearDown(() => temp.delete(recursive: true));
      final drive = _FakeSyncDrive();
      final storage = StorageService(
        customFilePath: p.join(temp.path, 'state.json'),
      );
      const initial = GoogleDriveConfig(
        accessToken: 'tok',
        tokenExpiresAtMs: 4000000000000,
        rootFolderId: 'root',
        accountEmail: 'user@example.com',
        deviceId: 'devDirty',
        grantedScope: GoogleDriveService.driveScope,
        syncConfig: true,
        autoSync: true,
        conflictPolicy: DriveConflictPolicy.merge,
      );
      await storage.save(const AppPersistedState(drive: initial));
      final app = AppController(
        storage: storage,
        driveService: drive,
        driveUploadDebounce: const Duration(milliseconds: 50),
      );
      addTearDown(app.dispose);
      await app.initialize();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      drive.writeCalls = 0;
      // Schedules debounced dirty persist.
      app.updateActiveStory(
        app.activeStory.copyWith(content: 'Edited story content'),
      );
      // Non-dirty position save immediately after must not swallow dirty tracking.
      app.saveStoryPosition(app.activeStory.id, '', (
        cursor: 42,
        edit: 0.0,
        read: 0.0,
      ));
      app.flushPendingPersist();
      await Future<void>.delayed(const Duration(milliseconds: 180));
      expect(drive.writeCalls, greaterThanOrEqualTo(1));
    },
  );

  test('PngMetadataParser.readTextChunks safely rejects oversized zlib iTXt payload', () {
    // 5 MiB of zeros compresses to only a few KiB.
    final huge = Uint8List(5 * 1024 * 1024);
    final compressed = zlib.encode(huge);
    final chunkData = BytesBuilder(copy: false)
      ..add(latin1.encode('parameters'))
      ..addByte(0) // null terminator after keyword
      ..addByte(1) // compression flag = compressed
      ..addByte(0) // compression method = deflate
      ..addByte(0) // empty language tag
      ..addByte(0) // empty translated keyword
      ..add(compressed);
    final dataBytes = chunkData.toBytes();
    final png = BytesBuilder(copy: false)
      ..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
    final lenBuf = ByteData(4)..setUint32(0, dataBytes.length, Endian.big);
    png
      ..add(lenBuf.buffer.asUint8List())
      ..add(latin1.encode('iTXt'))
      ..add(dataBytes)
      ..add(const [0, 0, 0, 0]); // dummy CRC
    // IEND chunk
    png
      ..add(const [0, 0, 0, 0])
      ..add(latin1.encode('IEND'))
      ..add(const [0, 0, 0, 0]);

    final chunks = PngMetadataParser.readTextChunks(png.toBytes());
    expect(chunks.containsKey('parameters'), isFalse);
  });

  testWidgets(
    'DesktopShell keeps distinct pages cleanly across out-of-order tab switches',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final app = AppController(storage: _MemoryStorage());
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: DesktopShell(controller: app),
        ),
      );
      await tester.pumpAndSettle();
      for (final dest in const [
        AppDestination.studio,
        AppDestination.gallery,
        AppDestination.settings,
        AppDestination.library,
      ]) {
        app.selectDestination(dest);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
      }
      expect(find.byType(SettingsPage, skipOffstage: false), findsOneWidget);
    },
  );

  testWidgets(
    'StudioLibraryPanel preserves AI input text across tab switches',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final app = AppController(storage: _MemoryStorage());
      addTearDown(app.dispose);
      app.setLibraryTabIndex(1);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(body: StudioLibraryPanel(controller: app)),
        ),
      );
      await tester.pumpAndSettle();
      final aiField = find.byType(TextField).first;
      await tester.enterText(aiField, '银发少女站在星空下');
      await tester.pump();

      app.setLibraryTabIndex(0);
      await tester.pump();
      app.setLibraryTabIndex(1);
      await tester.pump();
      expect(find.text('银发少女站在星空下'), findsOneWidget);
    },
  );

  testWidgets('UsageDonutChart groups slices after the fifth into Other / 其他', (
    tester,
  ) async {
    final slices = [
      for (var i = 1; i <= 7; i++)
        (
          label: 'Model $i',
          value: 10,
          ratio: 1 / 7,
          color: const Color(0xFF6366F1),
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: SizedBox(
            width: 500,
            child: UsageDonutChart(
              slices: slices,
              centerValue: '70',
              centerLabel: '总计',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Model 1'), findsOneWidget);
    expect(find.text('Model 5'), findsOneWidget);
    expect(find.text('Model 6'), findsNothing);
    expect(find.text('Model 7'), findsNothing);
    expect(find.text('其他'), findsOneWidget);
    expect(find.text('20'), findsOneWidget);
  });
}

class _MemoryStorage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}
