import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/constants/app_constants.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/services/app_update_service.dart';
import 'package:novel_ai_desktop/core/services/sidestore.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/shared/widgets/app_update_dialog.dart';

const _channel = MethodChannel('novelai_desktop/window');
const _ipa =
    'https://github.com/huantingdream/NovelAIDesktop/releases/download/v99.0.0/NovelAI-Studio-iOS-unsigned.ipa';
const _source =
    'https://raw.githubusercontent.com/huantingdream/NovelAIDesktop/update-feeds/sidestore.json';
const _ios = TargetPlatformVariant({TargetPlatform.iOS});

Map<String, dynamic> _release({
  String tag = 'v99.0.0',
  Map<String, dynamic>? change,
}) => {
  'tag_name': tag,
  'draft': false,
  'prerelease': false,
  'assets': [
    {
      'name': 'NovelAI-Studio-iOS-unsigned.ipa',
      'size': 1024 * 1024,
      'state': 'uploaded',
      'digest': 'sha256:${'a' * 64}',
      'browser_download_url': _ipa,
      ...?change,
    },
  ],
};

class _Controller extends AppController {
  _Controller(this.language);
  @override
  final AppLanguage language;
  @override
  S get strings => S(language);
  @override
  bool isSyncingDrive = false;
  @override
  bool draftRecoveryFailed = false;
  bool saved = true;
  Completer<bool>? pending;
  final actions = <String>[];
  void syncing(bool value) {
    isSyncingDrive = value;
    notifyListeners();
  }

  @override
  Future<bool> saveNow() async {
    actions.add('save');
    return pending?.future ?? saved;
  }

  @override
  Future<void> flushStudioDraft() async {
    actions.add('draft');
  }
}

Future<void> _settings(
  WidgetTester tester,
  _Controller c, {
  String status = 'opened',
}) async {
  tester.view.physicalSize = const Size(320, 620);
  tester.view.devicePixelRatio = 1;
  final messenger = tester.binding.defaultBinaryMessenger;
  addTearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    c.dispose();
  });
  messenger.setMockMethodCallHandler(_channel, (call) async {
    if (call.method == 'openSideStore') {
      c.actions.add(call.arguments as String);
      return status;
    }
    if (call.method == 'openUrl') {
      c.actions.add(call.arguments as String);
      return true;
    }
    return null;
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(body: SettingsPage(controller: c)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _check(
  WidgetTester tester,
  _Controller c, {
  bool latest = false,
}) async {
  var requests = 0;
  await http.runWithClient(
    () async {
      await AppUpdateDialog.check(
        tester.element(find.byType(SettingsPage)),
        c,
        automatic: true,
      );
      expect(requests, 0);
      await tester.tap(
        find.textContaining(c.strings.t('检查更新', 'Check for updates')),
      );
      await tester.pumpAndSettle();
      expect(requests, 1);
    },
    () => MockClient((r) async {
      requests++;
      expect(
        r.url.toString(),
        'https://api.github.com/repos/huantingdream/NovelAIDesktop/releases/latest',
      );
      return http.Response(
        jsonEncode(
          latest ? _release(tag: 'v${AppConstants.appVersion}') : _release(),
        ),
        200,
      );
    }),
  );
}

void main() {
  test('only a matching, uploaded public IPA in a new stable release can be offered', () async {
    final good = AppUpdate.parse(_release(), macOS: false, iOS: true)!;
    expect(good.url.toString(), _ipa);
    expect(SideStore.source, _source);
    for (final data in [
      _release()..['draft'] = true,
      _release()..['prerelease'] = true,
      _release(tag: 'v99.0.0-beta'),
      _release(tag: 'v99.0.1'),
      _release(tag: 'v0.0.1'),
      _release(change: {'state': 'pending'}),
      _release(change: {'digest': 'sha256:bad'}),
      _release(change: {'size': 0}),
      _release(change: {'size': 300 * 1024 * 1024}),
      _release(change: {'name': 'NovelAI-Studio-iOS-signed.ipa'}),
      for (final url in [
        _ipa.replaceFirst('https:', 'http:'),
        _ipa.replaceFirst('huantingdream', 'other'),
        '$_ipa?x=1',
        '$_ipa#fragment',
      ])
        _release(change: {'browser_download_url': url}),
    ]) {
      final client = MockClient(
        (_) async => http.Response(jsonEncode(data), 200),
      );
      try {
        final response = await AppUpdate.checkWithFallback(
          client: client,
          macOS: false,
          iOS: true,
        );
        expect(response.update, isNull);
      } on FormatException {
        expect(
          data['draft'] == true ||
              data['prerelease'] == true ||
              data['tag_name'] == 'v99.0.0-beta',
          isTrue,
        );
      } finally {
        client.close();
      }
    }
  });

  testWidgets(
    'the latest version can add the official source without an update',
    (tester) async {
      final c = _Controller(AppLanguage.en);
      await _settings(tester, c);
      await _check(tester, c, latest: true);
      expect(find.textContaining('latest stable release'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await _tap(tester, 'Add SideStore source');
      expect(c.actions, isEmpty);
      await _tap(tester, 'Add in SideStore');
      expect(c.actions.take(2), ['save', 'draft']);
      expect(
        c.actions.last,
        'sidestore://source?url=${Uri.encodeComponent(_source)}',
      );
      expect(tester.takeException(), isNull);
    },
    variant: _ios,
  );

  testWidgets(
    'missing SideStore explains how to proceed and waits for manual download',
    (tester) async {
      final c = _Controller(AppLanguage.zh);
      await _settings(tester, c, status: 'unavailable');
      await _check(tester, c);
      expect(c.actions, isEmpty);
      await _tap(tester, '用 SideStore 更新');
      expect(find.textContaining('未检测到 SideStore'), findsOneWidget);
      expect(c.actions, [
        'save',
        'draft',
        'sidestore://install?url=${Uri.encodeComponent(_ipa)}',
      ]);
      await _tap(tester, '手动下载 IPA');
      expect(c.actions.skip(3), ['save', 'draft', _ipa]);
      expect(tester.takeException(), isNull);
    },
    variant: _ios,
  );

  testWidgets(
    'failed save or draft and a sync starting during save block the handoff',
    (tester) async {
      final c = _Controller(AppLanguage.en)..saved = false;
      await _settings(tester, c);
      await _check(tester, c);
      const label = 'Update with SideStore';
      await _tap(tester, label);
      expect(find.textContaining('Could not save locally'), findsOneWidget);
      c.saved = true;
      c.draftRecoveryFailed = true;
      await _tap(tester, label);
      expect(find.textContaining('Could not save locally'), findsOneWidget);
      c.draftRecoveryFailed = false;
      c.pending = Completer<bool>();
      await _tap(tester, label);
      c.syncing(true);
      c.pending!.complete(true);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('update-task-drive')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, label))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Download IPA manually'),
            )
            .onPressed,
        isNull,
      );
      c.syncing(false);
      await tester.pumpAndSettle();
      expect(c.actions, ['save', 'draft', 'save', 'draft', 'save', 'draft']);
      await _tap(tester, label);
      expect(
        c.actions.last,
        'sidestore://install?url=${Uri.encodeComponent(_ipa)}',
      );
      expect(tester.takeException(), isNull);
    },
    variant: _ios,
  );
}
