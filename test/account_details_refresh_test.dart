import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

class _Memory extends StorageService {
  int writes = 0;

  @override
  Future<void> save(AppPersistedState state) async {
    writes++;
  }
}

class _AccountApi extends NovelAiAuthService {
  final priorities = <Completer<AccountPriority>>[];
  final profiles = <Completer<AccountInformation>>[];
  int subscriptions = 0;
  AccountSubscription reading = const AccountSubscription(
    tier: SubscriptionTier.paper,
    active: false,
    fixedAnlas: 0,
    purchasedAnlas: 4,
  );

  @override
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) async {
    subscriptions++;
    return reading;
  }

  @override
  Future<String> loginWithCredentials({
    required String email,
    required String password,
  }) async => 'fixture';

  @override
  Future<AccountPriority> fetchPriority(String token) {
    final pending = Completer<AccountPriority>();
    priorities.add(pending);
    return pending.future;
  }

  @override
  Future<AccountInformation> fetchAccountInformation(String token) {
    final pending = Completer<AccountInformation>();
    profiles.add(pending);
    return pending.future;
  }

  void complete(int count) {
    priorities.last.complete(AccountPriority(maxPriorityActions: count));
    profiles.last.complete(AccountInformation(trialImagesLeft: count));
  }
}

void main() {
  late _AccountApi api;
  late _Memory storage;
  late AppController controller;

  setUp(() {
    api = _AccountApi();
    storage = _Memory();
    controller = AppController(authService: api, storage: storage);
  });
  tearDown(() => controller.dispose());

  testWidgets(
    'Returning from billing refreshes once, even when the desktop never hid',
    (tester) async {
      await controller.loginWithToken('fixture');
      controller.selectDestination(AppDestination.account);
      api.complete(1);
      await tester.pump();
      expect(api.subscriptions, 1);
      controller.setBillingVisitPending(true);
      api.reading = const AccountSubscription(
        tier: SubscriptionTier.paper,
        active: false,
        fixedAnlas: 0,
        purchasedAnlas: 21,
      );
      controller.setSubscriptionPollingPaused(false);
      await tester.pump();
      expect(controller.subscription?.totalAnlas, 21);
      expect(api.subscriptions, 2);
      expect(api.profiles, hasLength(2));
      api.complete(7);
      await tester.pump();
      expect(controller.accountInformation?.trialImagesLeft, 7);
      controller.setSubscriptionPollingPaused(false);
      controller
        ..setBillingVisitPending(true)
        ..setBillingVisitPending(false)
        ..setSubscriptionPollingPaused(true)
        ..setSubscriptionPollingPaused(false);
      await tester.pump();
      expect(api.subscriptions, 2);
      controller
        ..setBillingVisitPending(true)
        ..setSubscriptionPollingPaused(true)
        ..setSubscriptionPollingPaused(false);
      await tester.pump();
      expect(api.subscriptions, 3);
      api.complete(8);
      await tester.pump();
      expect(controller.accountInformation?.trialImagesLeft, 8);
    },
  );

  testWidgets('A pending website visit never refreshes a different login', (
    tester,
  ) async {
    await controller.loginWithToken('first');
    controller.setBillingVisitPending(true);
    await controller.logout();
    await controller.loginWithToken('second');
    controller.setSubscriptionPollingPaused(false);
    await tester.pump();
    expect(api.subscriptions, 2);
  });

  testWidgets(
    'details are lazy, shared across quick visits and independent of balance',
    (tester) async {
      await controller.loginWithToken('fixture');
      expect(api.profiles, isEmpty);
      controller
        ..selectDestination(AppDestination.account)
        ..selectDestination(AppDestination.studio)
        ..selectDestination(AppDestination.account);
      expect(api.subscriptions, 1);
      expect(controller.accountDetailsLoading, isTrue);
      api.profiles.single.complete(
        const AccountInformation(trialImagesLeft: 0),
      );
      await tester.pump();
      expect(controller.accountInformation?.trialImagesLeft, 0);
      api.priorities.single.complete(const AccountPriority(taskPriority: 2.5));
      await tester.pump();
      expect(controller.accountPriority?.taskPriority, 2.5);
      expect(controller.accountDetailsLoading, isFalse);
      controller
        ..selectDestination(AppDestination.studio)
        ..selectDestination(AppDestination.account);
      expect(api.profiles, hasLength(1));
      await controller.refreshSubscription();
      expect(api.profiles, hasLength(2));
      api.priorities.last.completeError(const NovelAiAuthException('offline'));
      api.profiles.last.complete(const AccountInformation(trialImagesLeft: 3));
      await tester.pump();
      expect(controller.accountDetailsRefreshFailed, isTrue);
      expect(controller.accountPriority?.taskPriority, 2.5);
      expect(controller.accountInformation?.trialImagesLeft, 3);
      expect(controller.subscriptionRefreshFailed, isFalse);
      expect(controller.authError, isNull);
      expect(controller.subscription?.totalAnlas, 4);
      await controller.refreshSubscription();
      api.complete(1);
      await tester.pump();
      expect(controller.accountDetailsRefreshFailed, isFalse);
      expect(controller.accountPriority?.maxPriorityActions, 1);
      expect(storage.writes, 1);
    },
  );

  testWidgets(
    'switching accounts and logging out invalidate in-flight details',
    (tester) async {
      controller.selectDestination(AppDestination.account);
      expect(api.priorities, isEmpty);
      await controller.loginWithToken('first fixture');
      await controller.loginWithEmailPassword(
        email: 'test@example.invalid',
        password: 'fixture',
      );
      expect(api.priorities, hasLength(2));
      api.complete(7);
      await tester.pump();
      api.priorities.first.complete(
        const AccountPriority(maxPriorityActions: 99),
      );
      api.profiles.first.completeError(const NovelAiAuthException('late'));
      await tester.pump();
      expect(controller.accountPriority?.maxPriorityActions, 7);
      expect(controller.accountDetailsRefreshFailed, isFalse);
      await controller.refreshSubscription();
      await controller.logout();
      api.complete(99);
      await tester.pump();
      expect(controller.accountPriority, isNull);
      expect(controller.accountInformation, isNull);
      expect(controller.accountDetailsLoading, isFalse);
    },
  );

  testWidgets(
    'combined account responses supersede pending lookups without extra requests',
    (tester) async {
      await controller.loginWithToken('fixture');
      controller.selectDestination(AppDestination.account);
      api.reading = const AccountSubscription(
        tier: SubscriptionTier.tablet,
        active: true,
        fixedAnlas: 100,
        purchasedAnlas: 0,
        priority: AccountPriority(taskPriority: 1),
        information: AccountInformation(emailVerified: true),
      );
      await controller.refreshSubscription();
      expect(controller.accountDetailsLoading, isFalse);
      expect(api.priorities, hasLength(1));
      expect(api.profiles, hasLength(1));
      api.complete(99);
      await tester.pump();
      expect(controller.accountInformation?.emailVerified, isTrue);
      expect(controller.accountPriority?.taskPriority, 1);
    },
  );

  testWidgets(
    'partial combined responses query only what is missing and respect endpoint changes',
    (tester) async {
      api.reading = const AccountSubscription(
        tier: SubscriptionTier.paper,
        active: false,
        fixedAnlas: 0,
        purchasedAnlas: 0,
        information: AccountInformation(trialImagesLeft: 6),
      );
      await controller.loginWithToken('fixture');
      controller.selectDestination(AppDestination.account);
      expect(controller.accountInformation?.trialImagesLeft, 6);
      expect(api.profiles, isEmpty);
      controller.updateEndpoints(
        apiUrl: 'https://custom.example.invalid',
        imageUrl: controller.imageBaseUrl,
      );
      api.priorities.single.complete(const AccountPriority(taskPriority: 9));
      await tester.pump();
      expect(controller.accountPriority, isNull);
      expect(controller.accountInformation, isNull);
      expect(controller.accountDetailsLoading, isFalse);
    },
  );

  testWidgets(
    'Opus polls only request extra details on a visible account page',
    (tester) async {
      api.reading = AccountSubscription(
        tier: SubscriptionTier.opus,
        active: true,
        fixedAnlas: 200,
        purchasedAnlas: 0,
        checkedAt: DateTime.now(),
      );
      const interval = Duration(minutes: 5);
      await controller.loginWithToken('fixture');
      await tester.pump(interval);
      expect(api.subscriptions, 2);
      expect(api.profiles, isEmpty);
      controller
        ..setSubscriptionPollingPaused(true)
        ..selectDestination(AppDestination.account);
      await tester.pump(interval);
      expect(api.profiles, isEmpty);
      controller.setSubscriptionPollingPaused(false);
      api.complete(2);
      await tester.pump();
      await tester.pump(interval);
      expect(api.subscriptions, 3);
      expect(api.profiles, hasLength(2));
      api.complete(1);
      await tester.pump();
      controller.selectDestination(AppDestination.studio);
      await tester.pump(interval);
      expect(api.subscriptions, 4);
      expect(api.profiles, hasLength(2));
      await controller.logout();
    },
  );
}
