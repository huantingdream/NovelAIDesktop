import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/account/account_usage_page.dart';

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

const _reading = OpusUsage(
  percent: 63,
  purchasedPercent: 205,
  isNegative: false,
  timeUntilNextPercent: 5400,
);

class _Controller extends AppController {
  @override
  var language = AppLanguage.zh;
  int refreshes = 0;
  bool stale = false;
  bool failed = false;
  late AccountSubscription current;

  @override
  S get strings => S(language);

  @override
  bool get isLoggedIn => true;

  @override
  AccountSubscription get subscription => current;

  @override
  bool get subscriptionStale => stale || failed;

  @override
  bool get subscriptionRefreshFailed => failed;

  void display(
    OpusUsage? usage, {
    bool outOfDate = false,
    bool refreshFailed = false,
    bool active = true,
    SubscriptionTier tier = SubscriptionTier.opus,
  }) {
    stale = outOfDate;
    failed = refreshFailed;
    current = AccountSubscription(
      tier: tier,
      active: active,
      fixedAnlas: 4000,
      purchasedAnlas: 3000,
      usage: usage,
      checkedAt: DateTime(2026, 12, 26, 15, 4, 6),
    );
    notifyListeners();
  }

  @override
  Future<void> refreshSubscription({bool silent = false}) async {
    refreshes++;
    display(_reading);
  }
}

Future<void> _show(
  WidgetTester tester,
  _Controller controller, {
  bool narrow = false,
}) async {
  tester.view.physicalSize = narrow
      ? const Size(320, 844)
      : const Size(1320, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(
        narrow ? AppThemePreset.porcelain : AppThemePreset.obsidian,
      ),
      home: ListenableBuilder(
        listenable: controller,
        builder: (_, _) =>
            Scaffold(body: AccountUsagePage(controller: controller)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _meter(String label) => find.byKey(ValueKey(label));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });

  testWidgets(
    'manual balance refresh replaces missing quota with separate readings',
    (tester) async {
      final c = _Controller()..display(null);
      await _show(tester, c);
      expect(find.text('暂未获取到额度数据，请刷新余额。'), findsOneWidget);
      expect(_meter('常规额度'), findsNothing);
      await tester.tap(find.text('刷新余额'));
      await tester.pumpAndSettle();
      expect(c.refreshes, 1);
      expect(find.text('63%'), findsOneWidget);
      expect(find.text('205%'), findsOneWidget);
      expect(find.text('上次检查 2026-12-26 15:04:06'), findsOneWidget);
      expect(find.text('常规额度每恢复 1% 约需 1 小时 30 分钟'), findsOneWidget);
      final regular = _meter('常规额度');
      final extra = _meter('额外额度（上限 400%）');
      expect(tester.widget<LinearProgressIndicator>(regular).value, 0.63);
      expect(tester.widget<LinearProgressIndicator>(extra).value, 205 / 400);
      expect(
        tester.getRect(regular).right,
        lessThan(tester.getRect(extra).left),
      );
      expect(find.text('Anlas 可生成张数估算'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'extra usage and over-cap regular quota fit a narrow English layout',
    (tester) async {
      const bonus = OpusUsage(
        percent: 124,
        purchasedPercent: 400,
        isNegative: false,
        timeUntilNextPercent: 0,
      );
      final c = _Controller()..display(bonus);
      await _show(tester, c, narrow: true);
      expect(find.text('Opus V5 生图额度'), findsOneWidget);
      c
        ..language = AppLanguage.en
        ..display(bonus);
      await tester.pumpAndSettle();
      expect(find.text('Opus V5 image quota'), findsOneWidget);
      expect(find.text('124%'), findsOneWidget);
      expect(find.text('400%'), findsOneWidget);
      expect(
        find.text('Regular quota is full. Recharge is paused.'),
        findsOneWidget,
      );
      final regular = _meter('Regular quota');
      final extra = _meter('Extra quota (up to 400%)');
      final bar = tester.widget<LinearProgressIndicator>(regular);
      expect(bar.value, 1);
      expect(find.bySemanticsLabel('Regular quota 124%'), findsOneWidget);
      expect(
        tester.getRect(regular).bottom,
        lessThan(tester.getRect(extra).top),
      );
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets('stale, failed, inactive and unavailable quota stay distinct', (
    tester,
  ) async {
    final c = _Controller()..display(_reading, outOfDate: true);
    await _show(tester, c);
    expect(find.text('数据可能已过期，请刷新余额。'), findsOneWidget);
    expect(find.textContaining('每恢复'), findsNothing);
    c.display(_reading, refreshFailed: true);
    await tester.pumpAndSettle();
    expect(find.text('刷新失败，显示上次记录。'), findsOneWidget);
    expect(find.text('63%'), findsOneWidget);
    expect(find.text('205%'), findsOneWidget);
    c.display(_reading, active: false);
    await tester.pumpAndSettle();
    expect(find.textContaining('订阅未生效'), findsOneWidget);
    c.display(
      const OpusUsage(
        percent: 0,
        purchasedPercent: 0,
        isNegative: true,
        timeUntilNextPercent: 321,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('V5 额度暂不可用'), findsOneWidget);
    c.display(
      const OpusUsage(
        percent: 0,
        purchasedPercent: 0,
        isNegative: false,
        timeUntilNextPercent: 42,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('V5 额度暂不可用'), findsNothing);
    expect(find.text('常规额度每恢复 1% 约需 42 秒'), findsOneWidget);
    c.display(_reading, tier: SubscriptionTier.scroll);
    await tester.pumpAndSettle();
    expect(find.text('Opus V5 生图额度'), findsNothing);
    expect(find.text('63%'), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: _desktop);
}
