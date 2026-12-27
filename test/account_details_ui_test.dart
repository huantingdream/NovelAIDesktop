import 'dart:async';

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

class _Controller extends AppController {
  final refresh = Completer<void>();
  int refreshes = 0;
  bool english = false;

  @override
  S get strings => S(english ? AppLanguage.en : AppLanguage.zh);

  @override
  bool get isLoggedIn => true;

  @override
  bool get subscriptionStale => false;

  @override
  bool accountDetailsLoading = false;

  @override
  bool accountDetailsRefreshFailed = false;

  @override
  AccountSubscription subscription = AccountSubscription(
    tier: SubscriptionTier.opus,
    active: true,
    expiresAt: DateTime(2000, 2, 3),
    checkedAt: DateTime(2026, 12, 26, 8, 30),
    isGracePeriod: true,
    accountHint: 'older@example.test',
    fixedAnlas: 10000,
    purchasedAnlas: 1200,
    accountType: 71,
    isNewCustomer: false,
    usage: const OpusUsage(
      percent: 81,
      purchasedPercent: 0,
      isNegative: false,
      timeUntilNextPercent: 7200,
    ),
    perks: const SubscriptionPerks(
      maxPriorityActions: 100,
      startPriority: 8,
      contextTokens: 16384,
      moduleTrainingSteps: 720,
      unlimitedMaxPriority: false,
    ),
    isPaypal: true,
    paymentProcessor: 'paddle',
    paymentDetails: PaymentDetails.tryFromJson({
      'status': 'past_due',
      'nextPaymentAt': DateTime(2027, 1, 15, 7).millisecondsSinceEpoch,
      'cancelAtPeriodEnd': false,
      'notes': 'private billing note',
    }),
  );

  @override
  AccountPriority? accountPriority = AccountPriority(
    taskPriority: 2.5,
    maxPriorityActions: 37,
    nextRefillAt: DateTime(2026, 12, 27, 9, 10),
  );

  @override
  AccountInformation? accountInformation = AccountInformation.fromJson({
    'plainTextEmail': 'reader@example.test',
    'emailVerified': false,
    'emailVerificationLetterSent': true,
    'hasPlaintextEmail': true,
    'allowMarketingEmails': false,
    'needsAddressChange': true,
    'trialActivated': true,
    'trialActionsLeft': 0,
    'trialImagesLeft': 17,
    'accountCreatedAt': DateTime(2023, 3, 20).millisecondsSinceEpoch,
    'banStatus': 'warning',
    'banMessage': 'private notice',
    'loginMethod': 'email_password',
  });

  void switchLanguage() {
    english = !english;
    notifyListeners();
  }

  @override
  Future<void> refreshSubscription({bool silent = false}) async {
    refreshes++;
    accountDetailsLoading = true;
    notifyListeners();
    await refresh.future;
    accountDetailsLoading = false;
    accountDetailsRefreshFailed = true;
    notifyListeners();
  }
}

Future<void> _show(
  WidgetTester tester,
  _Controller c, {
  bool narrow = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = narrow
      ? const Size(320, 800)
      : const Size(1380, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(c.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(
        narrow ? AppThemePreset.porcelain : AppThemePreset.obsidian,
      ),
      home: ListenableBuilder(
        listenable: c,
        builder: (_, _) => Scaffold(body: AccountUsagePage(controller: c)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void _expectField(String label, String value) {
  final row = find
      .ancestor(of: find.text(label), matching: find.byType(Wrap))
      .first;
  expect(
    find.descendant(of: row, matching: find.text(value)),
    findsOneWidget,
    reason: '$label = $value',
  );
}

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
    'account details separate priority, trial, billing and active grace-period quota',
    (tester) async {
      final c = _Controller();
      await _show(tester, c);
      expect(find.text('宽限期内，订阅仍生效'), findsOneWidget);
      expect(find.text('常规额度每恢复 1% 约需 2 小时'), findsOneWidget);
      expect(find.text('通用上下文 16384 tokens'), findsOneWidget);
      expect(find.text('r***@e***'), findsOneWidget);
      expect(find.textContaining('优先任务剩余 37 次'), findsOneWidget);
      expect(find.text('订阅权益'), findsNothing);
      await _tap(tester, '账号详情');
      _expectField('最高优先级次数上限', '100');
      _expectField('初始优先级', '8');
      _expectField('最高优先级不限次数', '否');
      _expectField('模型训练步数', '720');
      _expectField('当前优先级', '2.5');
      _expectField('剩余优先次数', '37');
      final gauge = find.byKey(const ValueKey('priority-remaining'));
      expect(tester.widget<CircularProgressIndicator>(gauge).value, 0.37);
      expect(find.bySemanticsLabel('剩余优先次数占比 37%'), findsOneWidget);
      _expectField('下次补充优先次数', '2026-12-27 09:10:00');
      _expectField('已激活试用', '是');
      _expectField('剩余写文次数', '0');
      _expectField('剩余试用图片', '17');
      expect(_barFraction(tester, '剩余写文次数'), 0);
      expect(_barFraction(tester, '剩余试用图片'), 17 / 20);
      _expectField('登录方式', '邮箱和密码');
      _expectField('账号类型编号', '71');
      _expectField('新客户', '否');
      _expectField('创建时间', '2023-03-20 00:00:00');
      _expectField('账号限制', '警告');
      _expectField('有限制通知', '是');
      _expectField('邮箱已验证', '否');
      _expectField('验证邮件已发送', '是');
      _expectField('服务端保存明文邮箱', '是');
      _expectField('允许营销邮件', '否');
      _expectField('需要更新地址', '是');
      _expectField('支付渠道', 'Paddle');
      _expectField('使用 PayPal', '是');
      _expectField('支付平台订阅状态', '已逾期');
      _expectField('下次付款时间', '2027-01-15 07:00:00');
      _expectField('到期后取消', '否');
      expect(find.textContaining('@example.test'), findsNothing);
      expect(find.textContaining('private'), findsNothing);
      await _tap(tester, '账号详情');
      expect(find.text('支付摘要'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'narrow details update in English and retain prior readings after a failed refresh',
    (tester) async {
      final c = _Controller();
      await _show(tester, c, narrow: true);
      await _tap(tester, '账号详情');
      c.switchLanguage();
      await tester.pumpAndSettle();
      expect(find.text('Active during the grace period'), findsOneWidget);
      _expectField('Next priority refill', '2026-12-27 09:10:00');
      _expectField('Trial images left', '17');
      _expectField('Billing status', 'Past due');
      expect(
        tester.getRect(find.text('Account status')).bottom,
        lessThan(tester.getRect(find.text('Billing summary')).top),
      );
      await _tap(tester, 'Refresh');
      expect(c.refreshes, 1);
      expect(find.text('Updating account details…'), findsOneWidget);
      c.refresh.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Some details failed'), findsOneWidget);
      _expectField('Priority actions left', '37');
      await _tap(tester, 'Account details');
      expect(find.text('Task priority'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'unlimited priority keeps the server counter separate from the entitlement',
    (tester) async {
      final c = _Controller()
        ..accountInformation = const AccountInformation(banStatus: 'none')
        ..accountPriority = const AccountPriority(maxPriorityActions: 1000)
        ..subscription = const AccountSubscription(
          tier: SubscriptionTier.opus,
          active: true,
          fixedAnlas: 10000,
          purchasedAnlas: 0,
          paymentProcessor: 'paypal',
          perks: SubscriptionPerks(
            unlimitedMaxPriority: true,
            maxPriorityActions: 2000,
          ),
        );
      await _show(tester, c);
      expect(find.text('最高优先级不限次数'), findsOneWidget);
      await _tap(tester, '账号详情');
      _expectField('账号限制', '无');
      expect(find.byKey(const ValueKey('priority-remaining')), findsNothing);
      expect(find.byIcon(Icons.all_inclusive_rounded), findsOneWidget);
      _expectField('支付渠道', 'PayPal');
      _expectField('订阅优先次数记录', '2000');
      _expectField('优先次数（服务端计数）', '1000');
      expect(find.text('剩余优先次数'), findsNothing);
      expect(find.text('最高优先级次数上限'), findsNothing);
      c.switchLanguage();
      await tester.pumpAndSettle();
      _expectField('Account restrictions', 'None');
      _expectField('Priority actions (server count)', '1000');
      expect(find.text('Priority actions left'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'trial bars share a count axis and stay empty at zero without a false priority gauge',
    (tester) async {
      final c = _Controller()
        ..accountPriority = const AccountPriority(maxPriorityActions: 120)
        ..accountInformation = const AccountInformation(
          trialActionsLeft: 38,
          trialImagesLeft: 12,
        );
      await _show(tester, c, narrow: true);
      await _tap(tester, '账号详情');
      expect(find.byKey(const ValueKey('priority-remaining')), findsNothing);
      expect(_barFraction(tester, '剩余写文次数'), 38 / 40);
      expect(_barFraction(tester, '剩余试用图片'), 12 / 40);
      c.accountInformation = const AccountInformation(
        trialActionsLeft: 0,
        trialImagesLeft: 0,
      );
      c.switchLanguage();
      await tester.pumpAndSettle();
      expect(_barFraction(tester, 'Text actions left'), 0);
      expect(_barFraction(tester, 'Trial images left'), 0);
      c.accountInformation = const AccountInformation(trialImagesLeft: 9);
      c.switchLanguage();
      await tester.pumpAndSettle();
      _expectField('剩余试用图片', '9');
      expect(find.byKey(const ValueKey('剩余试用图片')), findsNothing);
      expect(find.text('剩余写文次数'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'partial Scroll responses mask legacy email and omit missing fields',
    (tester) async {
      final c = _Controller()
        ..accountInformation = null
        ..accountPriority = null
        ..subscription = const AccountSubscription(
          tier: SubscriptionTier.scroll,
          active: true,
          fixedAnlas: 250,
          purchasedAnlas: 0,
          accountHint: 'legacy@example.test',
          perks: SubscriptionPerks(contextTokens: 12288),
        );
      await _show(tester, c);
      expect(find.text('l***@e***'), findsOneWidget);
      expect(find.textContaining('@example.test'), findsNothing);
      expect(find.text('通用上下文 12288 tokens'), findsOneWidget);
      expect(find.text('8K 长上下文'), findsNothing);
      await _tap(tester, '账号详情');
      _expectField('账号通用上下文', '12288');
      for (final label in [
        '支付摘要',
        '试用额度',
        '剩余优先次数',
        '账号类型编号',
        '邮箱已验证',
        '模型训练步数',
      ]) {
        expect(find.text(label), findsNothing);
      }
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );
}

double? _barFraction(WidgetTester tester, String label) => tester
    .widget<FractionallySizedBox>(find.byKey(ValueKey(label)))
    .widthFactor;
