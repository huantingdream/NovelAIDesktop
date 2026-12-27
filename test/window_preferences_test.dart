import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/window_chrome.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/features/settings/startup_preferences.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';
import 'package:path/path.dart' as p;

class _Local extends StorageService {
  AppPersistedState? latest;
  @override
  Future<void> save(AppPersistedState state) async => latest = state;
}

void main() {
  const channel = MethodChannel('novelai_desktop/window');
  const desktop = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
  });

  test(
    'Window preferences default on, survive restart and stay out of backups',
    () async {
      final tmp = await Directory.systemTemp.createTemp('window-settings-');
      addTearDown(() => tmp.delete(recursive: true));
      final file = File(p.join(tmp.path, 'state.json'));
      await file.writeAsString('{}');
      final storage = StorageService(customFilePath: file.path);
      final old = await storage.load();
      expect(old.startMinimized, isFalse);
      expect(
        old.rememberWindow && old.alwaysShowTrayIcon && old.closeToTray,
        isTrue,
      );
      await storage.save(
        const AppPersistedState(
          rememberWindow: false,
          startMinimized: true,
          alwaysShowTrayIcon: false,
        ),
      );
      final reloaded = await storage.load();
      expect(reloaded.startMinimized, isTrue);
      expect(reloaded.rememberWindow, isFalse);
      expect(reloaded.alwaysShowTrayIcon, isFalse);
      expect(reloaded.closeToTray, isTrue);
      final backup = storage.buildPortableBackupJson(reloaded);
      expect(backup, isNot(contains('rememberWindow')));
      expect(backup, isNot(contains('startMinimized')));
      expect(backup, isNot(contains('alwaysShowTrayIcon')));
    },
  );

  testWidgets(
    'Shell sends independent tray, close and geometry preferences only when changed',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger = tester.binding.defaultBinaryMessenger;
      final options = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setWindowPreferences') {
          options.add(call.arguments as Map);
        }
        return call.method == 'isMaximized' ? false : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final store = _Local();
      final c = AppController(storage: store);
      addTearDown(c.dispose);
      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();
      expect(options.single, {
        'zh': true,
        'closeToTray': true,
        'alwaysShowTrayIcon': true,
        'rememberWindow': true,
        'startMinimized': false,
      });
      c.setAlwaysShowTrayIcon(false);
      await tester.pumpAndSettle();
      expect(options.last['closeToTray'], isTrue);
      expect(options.last['alwaysShowTrayIcon'], isFalse);
      expect(store.latest!.alwaysShowTrayIcon, isFalse);
      c.setRememberWindow(false);
      c.setLanguage(AppLanguage.en);
      c.setCloseToTray(false);
      await tester.pumpAndSettle();
      expect(options.last, {
        'zh': false,
        'closeToTray': false,
        'alwaysShowTrayIcon': false,
        'rememberWindow': false,
        'startMinimized': false,
      });
      expect(store.latest!.rememberWindow, isFalse);
      c.setStartMinimized(true);
      await tester.pumpAndSettle();
      expect(options.last['startMinimized'], isTrue);
      expect(store.latest!.startMinimized, isTrue);
      final count = options.length;
      c.addCharacter();
      await tester.pumpAndSettle();
      expect(options, hasLength(count));
    },
    variant: desktop,
  );

  testWidgets('Startup reflects OS approval and failed changes are re-read', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final changes = <bool>[];
    var state = 'disabled';
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getStartupStatus') {
        reads++;
        return state;
      }
      if (call.method == 'setStartupEnabled') {
        changes.add(call.arguments as bool);
        if (changes.length == 1) {
          throw PlatformException(code: 'denied', message: 'private details');
        }
        state = changes.last ? 'blocked' : 'disabled';
        return state;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final c = AppController(storage: _Local());
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(body: StartupPreferences(controller: c)),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(changes, isEmpty);
    await tester.tap(find.text('开机自启动'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.textContaining('未能更新登录项'), findsOneWidget);
    expect(find.textContaining('private details'), findsNothing);
    await tester.tap(find.text('开机自启动'));
    await tester.pumpAndSettle();
    expect(find.text('打开系统设置'), findsOneWidget);
    expect(find.text('移除登录项'), findsOneWidget);
    await tester.tap(find.text('移除登录项'));
    await tester.pumpAndSettle();
    expect(changes, [true, true, false]);
    expect(find.text('移除登录项'), findsNothing);
    state = 'enabled';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(
      tester.widget<StudioSwitchRow>(find.byType(StudioSwitchRow).first).value,
      isTrue,
    );
    expect(changes, hasLength(3));
  }, variant: desktop);

  testWidgets('Completion channel sends only count and presentation options', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<bool> send(bool notify, bool sound, [int count = 2]) =>
        WindowChrome.notifyGenerationComplete(
          zh: true,
          count: count,
          notify: notify,
          sound: sound,
        );
    expect(await send(false, false), isFalse);
    expect(await send(true, true, 0), isFalse);
    expect(calls, isEmpty);
    expect(await send(true, false), isTrue);
    expect(calls.single.method, 'notifyGenerationComplete');
    expect(calls.single.arguments, {
      'count': 2,
      'zh': true,
      'sound': false,
      'notify': true,
    });
    expect(await send(false, true), isTrue);
    expect(calls.last.arguments, {
      'count': 2,
      'zh': true,
      'sound': true,
      'notify': false,
    });
  }, variant: desktop);

  testWidgets(
    'Reset re-centers through the native channel without changing preferences',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1024);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger = tester.binding.defaultBinaryMessenger;
      var resets = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'resetWindow') resets++;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final store = _Local();
      final c = AppController(storage: store);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(body: SettingsPage(controller: c)),
        ),
      );
      final reset = find.text('重置窗口并居中');
      await tester.ensureVisible(reset);
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(resets, 1);
      expect(c.rememberWindow, isTrue);
      expect(find.text('窗口已恢复默认大小并居中'), findsOneWidget);
    },
    variant: desktop,
  );
}
