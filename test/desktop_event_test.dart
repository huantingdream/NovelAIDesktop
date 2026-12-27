import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/window_chrome.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';
import 'package:path/path.dart' as p;

class _Memory extends StorageService {
  AppPersistedState? state;
  @override
  Future<void> save(AppPersistedState next) async => state = next;
}

class _Auth extends NovelAiAuthService {
  final requests = <Completer<AccountSubscription>>[];
  @override
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) {
    final request = Completer<AccountSubscription>();
    requests.add(request);
    return request.future;
  }
}

class _Continuation extends NovelAiTextService {
  final listening = Completer<void>();
  late final output = StreamController<String>(onListen: listening.complete);
  @override
  Stream<String> generateStream({
    required String token,
    required String input,
    required StoryGenerationConfig config,
  }) => output.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('novelai_desktop/window');
  testWidgets(
    'Windows close button hides, explicit exit and updater still quit',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'isMaximized' ? false : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> clickClose(bool tray) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(AppThemePreset.obsidian),
            home: Scaffold(
              body: WindowsCaptionControls(closeToTray: tray, zh: true),
            ),
          ),
        );
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
      }

      await clickClose(true);
      expect(calls.last.method, 'hideToTray');
      expect(calls.last.arguments, true);
      await WindowChrome.close();
      expect(calls.last.method, 'close');
      await clickClose(false);
      expect(calls.last.method, 'close');
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'background setting is local and available on desktop',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _Memory();
      final c = AppController(storage: store);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(body: SettingsPage(controller: c)),
        ),
      );
      final toggle = find.text('关闭窗口后继续运行');
      expect(c.closeToTray, isTrue);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(c.closeToTray, isFalse);
      expect(store.state!.closeToTray, isFalse);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  test('existing settings default to keeping the app open, opt-out survives reload', () async {
    final dir = await Directory.systemTemp.createTemp('novelai-tray-');
    addTearDown(() => dir.delete(recursive: true));
    final path = p.join(dir.path, 'state.json');
    await File(path).writeAsString('{}');
    final store = StorageService(customFilePath: path);
    expect((await store.load()).closeToTray, isTrue);
    await store.save(const AppPersistedState(closeToTray: false));
    expect((await store.load()).closeToTray, isFalse);
  });

  test(
    'a late account refresh cannot restore the previous subscription',
    () async {
      final auth = _Auth();
      final store = _Memory();
      final c = AppController(authService: auth, storage: store);
      addTearDown(c.dispose);
      const sub = AccountSubscription(
        tier: SubscriptionTier.paper,
        active: false,
        fixedAnlas: 0,
        purchasedAnlas: 0,
      );
      final login = c.loginWithToken('fixture');
      auth.requests.single.complete(sub);
      await login;
      final pending = c.refreshSubscription(silent: true);
      await c.logout();
      auth.requests.last.complete(sub);
      await pending;
      expect(c.subscription, isNull);
      expect(store.state!.subscription, isNull);
    },
  );

  for (final edit in ['delete', 'rewrite', 'rename']) {
    test('late story chunks respect a concurrent $edit', () async {
      final text = _Continuation();
      final c = AppController(storage: _Memory(), textService: text);
      addTearDown(c.dispose);
      final original = c.createBlankStory(title: 'Original');
      final pending = c.continueStory(guidance: 'Once upon a time');
      // Race a response that is already in flight, after context preparation.
      await text.listening.future;
      switch (edit) {
        case 'delete':
          c.deleteStory(original.id);
        case 'rewrite':
          c.updateActiveStory(original.copyWith(content: 'My revision'));
        case 'rename':
          c.updateActiveStory(original.copyWith(title: 'New title'));
      }
      text.output.add('A new morning dawned.');
      await text.output.close();
      await pending;
      expect(c.isGeneratingStory, isFalse);
      switch (edit) {
        case 'delete':
          expect(c.stories.map((s) => s.id), isNot(contains(original.id)));
        case 'rewrite':
          expect(c.activeStory.content, 'My revision');
        case 'rename':
          expect(c.activeStory.title, 'New title');
          expect(c.activeStory.content, contains('morning'));
      }
    });
  }
}
