import 'dart:async';

import 'package:flutter/services.dart'
    show FontLoader, TextInputAction, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/account/account_usage_page.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';

class _Controller extends AppController {
  final fetches = <Completer<List<String>>>[];
  final connection = Completer<String>();
  final login = Completer<void>();
  int loginCount = 0;
  bool signedIn = false;
  String? refreshError;

  @override
  Future<List<String>> fetchAiModels(AiProfile profile) {
    final request = Completer<List<String>>();
    fetches.add(request);
    return request.future;
  }

  @override
  Future<String> testAiProfile(AiProfile profile) => connection.future;

  @override
  bool get isAuthenticating => loginCount != 0 && !login.isCompleted;

  @override
  Future<void> loginWithToken(String token) {
    loginCount++;
    notifyListeners();
    return login.future;
  }

  @override
  bool get isLoggedIn => signedIn;

  @override
  String? get authError => refreshError;

  @override
  Future<void> refreshSubscription({bool silent = false}) async {
    refreshError = 'refresh failed';
  }
}

Future<_Controller> _open(
  WidgetTester tester, {
  bool account = false,
  bool signedIn = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 1024);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller()..signedIn = signedIn;
  addTearDown(c.dispose);
  c.setSettingsTabIndex(2);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: ListenableBuilder(
        listenable: c,
        builder: (_, _) => Scaffold(
          body: account
              ? AccountUsagePage(controller: c)
              : SettingsPage(controller: c),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (!account) await _tap(tester, '新增接口');
  return c;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
  });

  const both = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
  });

  testWidgets('Closing provider editor ignores late success and error', (
    tester,
  ) async {
    final c = await _open(tester);
    await _tap(tester, '拉取模型');
    await _tap(tester, '取消');
    c.fetches.single.complete(['old']);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _tap(tester, '新增接口');
    await _tap(tester, '测试连接');
    await _tap(tester, '取消');
    c.connection.completeError(StateError('closed'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(c.aiProfiles, isEmpty);
  }, variant: both);

  testWidgets('A late response cannot replace the next provider’s models', (
    tester,
  ) async {
    final c = await _open(tester);
    await _tap(tester, '拉取模型');
    await _tap(tester, 'Gemini');
    await _tap(tester, '拉取模型');
    c.fetches.last.complete(['new-model']);
    await tester.pumpAndSettle();
    c.fetches.first.complete(['old-model']);
    await tester.pumpAndSettle();
    final picker = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(picker.items!.map((i) => i.value), ['new-model']);
    await _tap(tester, 'Claude');
    expect(find.byType(DropdownButton<String>), findsNothing);
    await _tap(tester, '取消');
  }, variant: both);

  testWidgets('Current model beyond the first 80 is selectable exactly once', (
    tester,
  ) async {
    final c = await _open(tester);
    await _tap(tester, '拉取模型');
    c.fetches.single.complete([
      for (var i = 0; i < 82; i++) 'model-$i',
      'deepseek-chat',
      'deepseek-chat',
    ]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final picker = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(picker.value, 'deepseek-chat');
    expect(picker.items!.length, 83);
    await _tap(tester, '取消');
  }, variant: both);

  testWidgets('Enter during login does not submit another request', (
    tester,
  ) async {
    final c = await _open(tester, account: true);
    await tester.tap(find.text('验证并登录'));
    await tester.pump();
    await tester.showKeyboard(find.byType(TextField).first);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(c.loginCount, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    c.login.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }, variant: both);

  testWidgets('Balance refresh failure is visible while signed in', (
    tester,
  ) async {
    await _open(tester, account: true, signedIn: true);
    await _tap(tester, '刷新余额');
    expect(find.text('refresh failed'), findsOneWidget);
  }, variant: both);
}
