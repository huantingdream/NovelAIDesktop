import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/services/app_update_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/shared/widgets/sparkle_update.dart';

const _mac = TargetPlatformVariant({TargetPlatform.macOS});
const _channel = MethodChannel('novelai_desktop/sparkle');
const _feed = 'appcast.xml';
const _zip = 'NovelAI-Desktop-macOS.zip';
const _pkg = 'NovelAI-Desktop-macOS.pkg';

Map<String, dynamic> _release([
  List<String> names = const [_pkg, _zip, _feed],
]) => {
  'tag_name': 'v99.0.0',
  'draft': false,
  'prerelease': false,
  'assets': [
    for (final name in names)
      {
        'name': name,
        'state': 'uploaded',
        'size': name == _zip ? 1024 * 1024 : 2048,
        'digest': 'sha256:${'a' * 64}',
        'browser_download_url': '${AppUpdate.releases}/download/v99.0.0/$name',
      },
  ],
};

class _Controller extends AppController {
  @override
  bool initialized = true;
  @override
  bool isSyncingDrive = false;
  @override
  bool draftRecoveryEnabled = true;
  @override
  bool draftRecoveryFailed = false;

  int saves = 0;
  int drafts = 0;
  bool saved = true;
  Completer<bool>? gate;

  @override
  Future<bool> saveNow() async {
    saves++;
    return gate?.future ?? saved;
  }

  @override
  Future<void> flushStudioDraft() async {
    drafts++;
  }
}

Future<Object?> _nativeReady(WidgetTester tester, String version) async {
  final done = Completer<Object?>();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall('prepareInstall', version)),
    (data) => done.complete(_channel.codec.decodeEnvelope(data!)),
  );
  return done.future;
}

void main() {
  test('Windows and Android ignore Apple update metadata', () {
    const exe = 'NovelAI-Desktop-Windows-Setup.exe';
    const apk = 'NovelAI-Studio-Android.apk';
    final release = _release([_feed, _pkg, _zip, AppUpdate.iosAsset, exe, apk]);
    release['assets'][0]['digest'] = 'bad';
    final windows = AppUpdate.parse(release, macOS: false)!;
    final android = AppUpdate.parse(release, macOS: false, android: true)!;
    expect(windows.name, exe);
    expect(windows.sparkleSize, isNull);
    expect(android.name, apk);
    expect(android.isAndroidApk, isTrue);
    expect(android.sparkleSize, isNull);
  });

  test('a legacy macOS release still uses the verified PKG', () {
    final old = AppUpdate.parse(_release([_pkg, _zip]), macOS: true)!;
    expect(old.name, _pkg);
    expect(old.sparkleSize, isNull);
    final modern = AppUpdate.parse(_release(), macOS: true)!;
    expect(modern.name, _pkg);
    expect(modern.sparkleSize, 1024 * 1024);
    expect(
      () => AppUpdate.parse(_release([_pkg, _feed]), macOS: true),
      throwsStateError,
    );
    final invalid = _release();
    invalid['assets'][1]['browser_download_url'] =
        'https://example.org/file.zip';
    expect(() => AppUpdate.parse(invalid, macOS: true), throwsFormatException);
  });

  testWidgets(
    'Sparkle saves before starting and immediately before install, without launching PKG',
    (tester) async {
      final c = _Controller();
      addTearDown(c.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      final ready = Completer<String>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call.method);
        expect(call.arguments, {'version': '99.0.0', 'size': 1024 * 1024});
        return ready.future;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(body: SettingsPage(controller: c)),
        ),
      );
      await http.runWithClient(
        () async {
          await tester.tap(find.textContaining('检查更新'));
          await tester.pumpAndSettle();
          expect(find.text('用 Sparkle 更新'), findsOneWidget);
          expect(find.textContaining('1.0 MB'), findsOneWidget);
          await tester.tap(find.text('用 Sparkle 更新'));
          await tester.pump();
          expect(SparkleUpdate.active, isTrue);
          expect(calls, ['start']);
          expect(c.saves, 1);
          expect(c.drafts, 1);
          expect(await _nativeReady(tester, '98.0.0'), isFalse);
          c.isSyncingDrive = true;
          expect(await _nativeReady(tester, '99.0.0'), isFalse);
          expect(c.saves, 1);
          c.isSyncingDrive = false;
          c.saved = false;
          expect(await _nativeReady(tester, '99.0.0'), isFalse);
          c.saved = true;
          expect(await _nativeReady(tester, '99.0.0'), isTrue);
          expect(c.saves, 3);
          expect(c.drafts, 2);
          ready.complete('finished');
          await tester.pumpAndSettle();
          expect(SparkleUpdate.active, isFalse);
          expect(find.text('用 Sparkle 更新'), findsNothing);
        },
        () => MockClient((r) async {
          expect(r.url.path, '/repos/${AppUpdate.repository}/releases/latest');
          return http.Response(jsonEncode(_release()), 200);
        }),
      );
    },
    variant: _mac,
  );

  testWidgets(
    'Sparkle blocks uninitialized, unsaved, busy or duplicate updates',
    (tester) async {
      final c = _Controller();
      addTearDown(c.dispose);
      final item = AppUpdate.parse(_release(), macOS: true)!;
      Future<SparkleResult> start() =>
          SparkleUpdate.start(c, item, mounted: () => true);
      c.initialized = false;
      expect(await start(), SparkleResult.blocked);
      c.initialized = true;
      c.saved = false;
      expect(await start(), SparkleResult.blocked);
      c.saved = true;
      c.draftRecoveryFailed = true;
      expect(await start(), SparkleResult.blocked);
      c.draftRecoveryFailed = false;
      c.gate = Completer<bool>();
      final first = start();
      expect(await start(), SparkleResult.unavailable);
      c.isSyncingDrive = true;
      c.gate!.complete(true);
      expect(await first, SparkleResult.blocked);
      expect(SparkleUpdate.active, isFalse);
    },
    variant: _mac,
  );
}
