import 'dart:async';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart'
    show FontLoader, TextInputAction, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/account/account_usage_page.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _Storage());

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
  bool addProvider = true,
  Size size = const Size(1440, 1024),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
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
  if (!account && addProvider) await _tap(tester, '新增接口');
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
  const first = AiProfile(
    id: 'first',
    name: 'Provider A',
    protocol: AiProtocol.openai,
    baseUrl: 'https://example.invalid/v1',
    model: 'demo',
  );
  final second = first.copyWith(id: 'second', name: 'Provider B');

  testWidgets(
    'Right-click and visible provider actions edit, activate and confirm deletion by ID',
    (tester) async {
      final c = await _open(tester, addProvider: false);
      c.upsertAiProfile(first);
      c.upsertAiProfile(second);
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('second'));
      final menu = find.descendant(of: row, matching: find.byTooltip('接口操作'));
      await tester.tap(
        find.text('Provider B (demo)'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(c.activeAiProfile?.id, 'first');
      await _tap(tester, '设为当前接口');
      expect(c.activeAiProfile?.id, 'second');

      await tester.tap(menu);
      await tester.pumpAndSettle();
      await _tap(tester, '编辑接口');
      expect(find.text('编辑 AI 接口配置'), findsOneWidget);
      expect(find.text('Provider B'), findsOneWidget);
      await _tap(tester, '取消');

      await tester.tap(menu);
      await tester.pumpAndSettle();
      await _tap(tester, '删除接口');
      expect(find.textContaining('Provider B').hitTestable(), findsOneWidget);
      await _tap(tester, '取消');
      expect(c.aiProfiles, hasLength(2));
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('删除接口')),
      );
      await tester.pumpAndSettle();
      await _tap(tester, '确认删除');
      expect(c.aiProfiles.single.id, 'first');
      expect(c.activeAiProfile?.id, 'first');
      expect(tester.takeException(), isNull);
    },
    variant: both,
  );

  testWidgets(
    'Provider dialogs cannot overwrite a changed profile or revive a deleted one',
    (tester) async {
      final c = await _open(tester, addProvider: false);
      c.upsertAiProfile(first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('删除接口'));
      await tester.pumpAndSettle();
      c.upsertAiProfile(first.copyWith(name: 'Replaced'));
      await tester.pumpAndSettle();
      await _tap(tester, '确认删除');
      expect(c.aiProfiles.single.name, 'Replaced');
      await tester.tap(find.byTooltip('编辑接口'));
      await tester.pumpAndSettle();
      c.deleteAiProfile(first.id);
      await tester.pumpAndSettle();
      await _tap(tester, '保存配置');
      expect(c.aiProfiles, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: both,
  );

  testWidgets(
    'Long press and the visible button both reach provider actions on small phones',
    (tester) async {
      final c = await _open(
        tester,
        addProvider: false,
        size: const Size(320, 568),
      );
      c.upsertAiProfile(first);
      c.upsertAiProfile(second);
      await tester.pumpAndSettle();
      final title = find.text('Provider B (demo)');
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      await tester.longPress(title.hitTestable());
      await tester.pumpAndSettle();
      await _tap(tester, '设为当前接口');
      expect(c.activeAiProfile?.id, 'second');
      final menu = find.descendant(
        of: find.byKey(const ValueKey('second')),
        matching: find.byTooltip('接口操作'),
      );
      await tester.ensureVisible(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu.hitTestable());
      await tester.pumpAndSettle();
      await _tap(tester, '删除接口');
      await _tap(tester, '取消');
      expect(c.aiProfiles, hasLength(2));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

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
