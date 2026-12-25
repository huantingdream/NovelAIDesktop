import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/constants/app_constants.dart';
import 'package:novel_ai_desktop/core/services/app_update_service.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/shared/widgets/app_update_dialog.dart';

Map<String, dynamic> release(String tag, {bool mac = false}) {
  final name = mac
      ? 'NovelAI-Desktop-macOS.pkg'
      : 'NovelAI-Desktop-Windows-Setup.exe';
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
}
