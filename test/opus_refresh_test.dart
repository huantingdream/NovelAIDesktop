import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/usage_analytics.dart';

class _Memory extends StorageService {
  int writes = 0;

  @override
  Future<void> save(AppPersistedState state) async {
    writes++;
  }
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

class _Images extends NovelAiImageService {
  @override
  Future<List<GeneratedImageResult>> generate({
    required String token,
    required GenerationConfig config,
    StudioImages images = const StudioImages(),
  }) async => [
    GeneratedImageResult(
      bytes: Uint8List(0),
      seed: 1,
      createdAt: DateTime.now(),
      modelId: config.resolvedApiModelId,
      width: config.width,
      height: config.height,
      prompt: 'portrait',
      negativePrompt: '',
    ),
  ];
}

AccountSubscription _reading(
  int percent, {
  bool unavailable = false,
  SubscriptionTier tier = SubscriptionTier.opus,
  DateTime? at,
}) => AccountSubscription(
  tier: tier,
  active: true,
  fixedAnlas: 2000,
  purchasedAnlas: 50,
  checkedAt: at ?? DateTime.now(),
  usage: OpusUsage(
    percent: percent,
    purchasedPercent: 0,
    isNegative: unavailable,
    timeUntilNextPercent: 3600,
  ),
);

Future<AppController> _login(
  _Auth auth,
  _Memory storage,
  AccountSubscription initial,
) async {
  final c = AppController(
    storage: storage,
    authService: auth,
    imageService: _Images(),
  );
  final login = c.loginWithToken('fixture');
  auth.requests.single.complete(initial);
  await login;
  return c;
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
  const interval = Duration(minutes: 5);
  testWidgets(
    'the studio follows V5 balance changes and marks a stale quota unknown',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final auth = _Auth();
      final c = await _login(auth, _Memory(), _reading(82));
      try {
        c.updateConfig(const GenerationConfig(model: NaiModel.v5Full));
        await tester.pumpWidget(NovelAiDesktopApp(controller: c));
        await tester.pumpAndSettle();
        expect(find.textContaining('2050 Anlas · V5 82%'), findsOneWidget);
        expect(find.text('V5 余 82%'), findsOneWidget);
        await tester.pump(interval);
        auth.requests.last.complete(_reading(0, unavailable: true));
        await tester.pumpAndSettle();
        expect(find.textContaining('2050 Anlas · V5 暂不可用'), findsOneWidget);
        expect(find.textContaining('V5 额度暂不可用'), findsOneWidget);
        tester.view.physicalSize = const Size(960, 680);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pump(interval);
        auth.requests.last.completeError(const NovelAiAuthException('offline'));
        await tester.pumpAndSettle();
        expect(find.text('V5 额度未知'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox());
        c.dispose();
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );
  testWidgets(
    'Opus refresh coalesces requests, keeps the last good reading and backs off',
    (tester) async {
      final auth = _Auth();
      final store = _Memory();
      final c = await _login(auth, store, _reading(85));
      expect(c.subscriptionStale, isFalse);
      await tester.pump(interval);
      expect(auth.requests, hasLength(2));
      await tester.pump(interval * 3);
      final manual = c.refreshSubscription();
      expect(auth.requests, hasLength(2));
      auth.requests.last.complete(_reading(85));
      await manual;
      expect(store.writes, 1);
      await tester.pump(interval);
      auth.requests.last.completeError(const NovelAiAuthException('offline'));
      await tester.pump();
      expect(c.subscriptionRefreshFailed, isTrue);
      expect(c.subscriptionStale, isTrue);
      expect(c.subscription!.usage!.percent, 85);
      await tester.pump(interval);
      expect(auth.requests, hasLength(3));
      await tester.pump(interval);
      expect(auth.requests, hasLength(4));
      auth.requests.last.complete(_reading(32));
      await tester.pump();
      expect(c.subscriptionStale, isFalse);
      expect(c.subscription!.usage!.percent, 32);
      expect(store.writes, 2);
      await c.logout();
      await tester.pump(interval * 3);
      expect(auth.requests, hasLength(4));
      c.dispose();
    },
  );

  testWidgets(
    'hidden app waits for resume and a new login ignores an old result',
    (tester) async {
      final auth = _Auth();
      final c = await _login(
        auth,
        _Memory(),
        _reading(86, at: DateTime.now().subtract(interval * 3)),
      );
      c.setSubscriptionPollingPaused(true);
      await tester.pump(interval * 4);
      expect(auth.requests, hasLength(1));
      c.setSubscriptionPollingPaused(false);
      expect(auth.requests, hasLength(2));
      final old = auth.requests.last;
      await c.logout();
      final next = c.loginWithToken('other fixture');
      auth.requests.last.complete(_reading(0, tier: SubscriptionTier.scroll));
      await next;
      old.complete(_reading(99));
      await tester.pump(interval * 4);
      expect(c.subscription!.tier, SubscriptionTier.scroll);
      expect(auth.requests, hasLength(3));
      c.dispose();
    },
  );

  testWidgets(
    'generation during a poll requests the new balance once afterwards',
    (tester) async {
      final auth = _Auth();
      final c = await _login(auth, _Memory(), _reading(80));
      c.updateArchiveConfig(const ArchiveConfig(autoSave: false));
      c.updateConfig(const GenerationConfig(model: NaiModel.v5Full));
      await tester.pump(interval);
      await c.generateImages();
      expect(auth.requests, hasLength(2));
      auth.requests.last.complete(_reading(80));
      await tester.pump();
      expect(auth.requests, hasLength(3));
      auth.requests.last.complete(_reading(78));
      await tester.pump();
      expect(c.subscription!.usage!.percent, 78);
      c.dispose();
      await tester.pump(interval * 3);
      expect(auth.requests, hasLength(3));
    },
  );

  testWidgets('an unknown V5 cost is separate from free and paid images', (
    tester,
  ) async {
    final auth = _Auth();
    final c = await _login(
      auth,
      _Memory(),
      _reading(40, at: DateTime.now().subtract(interval * 3)),
    );
    c.updateArchiveConfig(const ArchiveConfig(autoSave: false));
    c.updateConfig(const GenerationConfig(model: NaiModel.v5Full));
    await c.generateImages();
    expect(c.usageEvents.single.cost, isNull);
    auth.requests.last.complete(_reading(30));
    await tester.pump();
    await c.generateImages();
    auth.requests.last.complete(_reading(0, unavailable: true));
    await tester.pump();
    await c.generateImages();
    auth.requests.last.complete(_reading(0, unavailable: true));
    await tester.pump();
    final stats = UsageAnalytics.buildInsights(c.usageEvents, zh: true);
    expect(stats.totalImages, 3);
    expect(stats.unknownCostImages, 1);
    expect(stats.freeImages, 1);
    expect(stats.paidImages, 1);
    c.dispose();
  });

  testWidgets(
    'a late balance response from the previous endpoint is discarded',
    (tester) async {
      final auth = _Auth();
      final c = await _login(auth, _Memory(), _reading(65));
      final refresh = c.refreshSubscription();
      c.updateEndpoints(
        apiUrl: 'https://custom.example.invalid',
        imageUrl: c.imageBaseUrl,
      );
      auth.requests.last.complete(_reading(10));
      await refresh;
      expect(c.isAuthenticating, isFalse);
      expect(c.subscription?.usage?.percent, 65);
      await tester.pump(interval);
      expect(auth.requests, hasLength(3));
      auth.requests.last.complete(_reading(36));
      await tester.pump();
      expect(c.subscription?.usage?.percent, 36);
      c.dispose();
    },
  );

  test('V5 distinguishes rounded zero and explicit unavailability; V4.5 is unaffected', () {
    GenerationBillingEstimate estimate(
      AccountSubscription sub, {
      NaiModel model = NaiModel.v5Full,
    }) => NovelAiImageService.estimateBilling(
      GenerationConfig(model: model),
      isOpus: true,
      usage: sub.usage,
    );
    final empty = _reading(0, unavailable: true);
    expect(estimate(_reading(75)).zhBadge, contains('75%'));
    expect(estimate(_reading(0)).kind, GenerationBillingKind.opusQuotaFree);
    expect(estimate(empty).kind, GenerationBillingKind.paidAnlas);
    expect(estimate(empty).anlasCost, greaterThan(0));
    expect(
      estimate(empty, model: NaiModel.v45Full).kind,
      GenerationBillingKind.opusUnlimitedFree,
    );
  });
}
