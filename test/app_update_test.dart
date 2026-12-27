import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/constants/app_constants.dart';
import 'package:novel_ai_desktop/core/services/app_update_service.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/shared/widgets/app_update_dialog.dart';

Map<String, dynamic> release(
  String tag, {
  bool mac = false,
  bool android = false,
}) {
  final name = android
      ? 'NovelAI-Studio-Android.apk'
      : (mac
            ? 'NovelAI-Desktop-macOS.pkg'
            : 'NovelAI-Desktop-Windows-Setup.exe');
  return {
    'tag_name': tag,
    'draft': false,
    'prerelease': false,
    'assets': [
      {
        'name': name,
        'state': 'uploaded',
        'size': 3,
        'digest': 'sha256:${sha256.convert([1, 2, 3])}',
        'browser_download_url': '${AppUpdate.releases}/download/$tag/$name',
      },
    ],
  };
}

void main() {
  test(
    'A Windows and Android release never offers a foreign installer on macOS',
    () async {
      const tag = 'v99.0.0';
      final data = release(tag);
      (data['assets'] as List).addAll(
        release(tag, android: true)['assets'] as List,
      );
      final client = MockClient(
        (_) async => http.Response(jsonEncode(data), 200),
      );
      addTearDown(client.close);
      final apple = await AppUpdate.checkWithFallback(
        client: client,
        macOS: true,
      );
      expect(apple.version, '99.0.0');
      expect(apple.update, isNull);
      expect(
        (await AppUpdate.check(client: client, macOS: false))?.name,
        'NovelAI-Desktop-Windows-Setup.exe',
      );
      expect(
        (await AppUpdate.check(
          client: client,
          macOS: false,
          android: true,
        ))?.name,
        'NovelAI-Studio-Android.apk',
      );
    },
  );

  testWidgets(
    'Manual check shows progress, then the current version, including during a startup check',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = AppController()
        ..selectDestination(AppDestination.settings);
      addTearDown(controller.dispose);
      await tester.pumpWidget(NovelAiDesktopApp(controller: controller));
      await tester.pumpAndSettle();
      final response = Completer<http.Response>();
      var requests = 0;
      await http.runWithClient(
        () async {
          final context = tester.element(find.byType(SettingsPage));
          // Mobile skips automatic checks. Desktop joins its in-flight check.
          final startup = AppUpdateDialog.check(
            context,
            controller,
            automatic: true,
          );
          await tester.tap(find.textContaining('检查更新'));
          await tester.pump();
          expect(find.text('正在检查更新…'), findsOneWidget);
          const version = 'v${AppConstants.appVersion}';
          response.complete(http.Response(jsonEncode(release(version)), 200));
          await tester.pumpAndSettle();
          await startup;
          expect(requests, 1);
          expect(find.text('已是最新正式版 · $version'), findsOneWidget);
          expect(find.text('正在检查更新…'), findsNothing);
        },
        () => MockClient((_) {
          requests++;
          return response.future;
        }),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'Mobile update links to the release without needing a desktop installer',
    (tester) async {
      final controller = AppController()
        ..selectDestination(AppDestination.settings);
      addTearDown(controller.dispose);
      await tester.pumpWidget(NovelAiDesktopApp(controller: controller));
      await tester.pumpAndSettle();
      await http.runWithClient(
        () async {
          await tester.tap(find.textContaining('检查更新'));
          await tester.pumpAndSettle();
          expect(find.text('发现新版本 v99.0.0'), findsOneWidget);
          expect(find.text('查看版本'), findsOneWidget);
          expect(find.text('下载并安装'), findsNothing);
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          expect(find.text('查看版本'), findsNothing);
        },
        () => MockClient(
          (_) async => http.Response(
            jsonEncode(release('v99.0.0')..remove('assets')),
            200,
          ),
        ),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  test('Bad release metadata or HTTP errors never imply up to date', () async {
    for (final response in [
      http.Response(jsonEncode(release('latest')), 200),
      http.Response(jsonEncode(release('v1.0.0')..['prerelease'] = true), 200),
      http.Response('', 503),
    ]) {
      final client = MockClient((_) async => response);
      await expectLater(
        AppUpdate.checkVersion(client: client),
        throwsException,
      );
    }
  });

  test(
    'Update checks use the anonymous official latest release endpoint',
    () async {
      final client = MockClient((r) async {
        expect(
          r.url.toString(),
          'https://api.github.com/repos/huantingdream/NovelAIDesktop/releases/latest',
        );
        expect(r.headers.containsKey('Authorization'), isFalse);
        return http.Response(jsonEncode(release('v10.0.0', mac: true)), 200);
      });
      final update = await AppUpdate.check(client: client, macOS: true);
      expect(update!.name, endsWith('.pkg'));
    },
  );
  test(
    'Checks stable versions numerically and never accepts a foreign download',
    () {
      AppUpdate? parse(Map<String, dynamic> r) =>
          AppUpdate.parse(r, macOS: false, current: '1.0.9');
      expect(parse(release('v1.0.10'))!.version, '1.0.10');
      for (final tag in ['latest', 'v1.0.9', 'v1.0.8', 'v2.0.0-beta']) {
        expect(parse(release(tag)), isNull);
      }
      expect(parse(release('v2.0.0')..['prerelease'] = true), isNull);
      expect(parse(release('v2.0.0')..['draft'] = true), isNull);
      final bad = release('v2.0.0');
      bad['assets'][0]['browser_download_url'] = 'https://example.org/fake.exe';
      expect(() => parse(bad), throwsFormatException);
    },
  );
  test('Downloads are size and SHA-256 checked before use', () async {
    final update = AppUpdate.parse(
      release('v2.0.0'),
      macOS: false,
      current: '1.0.0',
    )!;
    MockClient client(List<int> bytes) =>
        MockClient((r) async => http.Response.bytes(bytes, 200));
    await expectLater(
      update.download(client([3, 2, 1])),
      throwsFormatException,
    );
    await expectLater(update.download(client([1, 2])), throwsException);
    final f = await update.download(client([1, 2, 3]));
    expect(await f.readAsBytes(), [1, 2, 3]);
    await f.delete();
    await f.parent.delete();
  });

  test('Android parses APK asset, reports progress, verifies SHA-256 and reuses verified APK', () async {
    final update = AppUpdate.parse(
      release('v2.0.0', android: true),
      macOS: false,
      android: true,
      current: '1.0.0',
    )!;
    expect(update.name, 'NovelAI-Studio-Android.apk');
    expect(update.isAndroidApk, isTrue);

    final tmpDir = await Directory.systemTemp.createTemp('apk-update-test-');
    addTearDown(() async {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    var downloads = 0;
    final progressEvents = <(int, int)>[];
    final client = MockClient((r) async {
      downloads++;
      return http.Response.bytes([1, 2, 3], 200);
    });
    final f1 = await update.download(
      client,
      targetDir: tmpDir,
      onProgress: (got, total) => progressEvents.add((got, total)),
    );
    expect(downloads, 1);
    expect(progressEvents.last, (3, 3));
    expect(await f1.readAsBytes(), [1, 2, 3]);

    // Second call reuses the already-verified APK without re-downloading.
    final f2 = await update.download(client, targetDir: tmpDir);
    expect(f2.path, f1.path);
    expect(downloads, 1);
  });

  testWidgets(
    'Android downloads APK in-app, handles install permission flow without re-downloading, and invokes native installer',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const channel = MethodChannel('novelai_desktop/window');
      final methodCalls = <String>[];
      var installAttempt = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            methodCalls.add(call.method);
            if (call.method == 'installApk') {
              installAttempt++;
              expect((call.arguments as String), endsWith('.apk'));
              return installAttempt == 1 ? 'needs_permission' : 'launched';
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final controller = AppController()
        ..selectDestination(AppDestination.settings);
      addTearDown(controller.dispose);
      await tester.pumpWidget(NovelAiDesktopApp(controller: controller));
      await tester.pumpAndSettle();

      var apkDownloadCount = 0;
      await http.runWithClient(
        () async {
          await tester.tap(find.textContaining('检查更新'));
          await tester.pumpAndSettle();
          expect(find.text('发现新版本 v99.0.0'), findsOneWidget);
          expect(find.text('下载并安装'), findsOneWidget);

          Future<void> flushRealIoUntil(bool Function() condition) async {
            for (var i = 0; i < 40 && !condition(); i++) {
              await tester.pump();
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)),
              );
            }
            await tester.pumpAndSettle();
          }

          // First click downloads APK and prompts for install permission.
          await tester.tap(find.text('下载并安装'));
          await flushRealIoUntil(() => installAttempt >= 1);
          expect(apkDownloadCount, 1);
          expect(installAttempt, 1);
          expect(find.text('立即安装'), findsOneWidget);
          expect(methodCalls, isNot(contains('openUrl')));

          // Second click after granting permission reuses verified APK!
          await tester.tap(find.text('立即安装'));
          await flushRealIoUntil(() => installAttempt >= 2);
          expect(apkDownloadCount, 1);
          expect(installAttempt, 2);
          expect(find.text('发现新版本 v99.0.0'), findsNothing);
        },
        () => MockClient((req) async {
          if (req.url.host == 'api.github.com') {
            return http.Response(
              jsonEncode(release('v99.0.0', android: true)),
              200,
            );
          }
          apkDownloadCount++;
          return http.Response.bytes([1, 2, 3], 200);
        }),
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
