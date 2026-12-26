import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';

const _subscription = {
  'tier': 3,
  'active': true,
  'trainingStepsLeft': {
    'fixedTrainingStepsLeft': 600,
    'purchasedTrainingSteps': 17,
  },
};

const _usage = {
  'percent': 72,
  'purchasedPercent': 12,
  'isNegative': false,
  'timeUntilNextPercent': 86,
};

Future<AccountSubscription> _fetch(
  Map<String, dynamic> subscription, {
  bool nested = false,
}) async {
  final paths = <String>[];
  final client = MockClient((request) async {
    expect(request.method, 'GET');
    paths.add(request.url.path);
    if (nested && request.url.path == '/user/subscription') {
      return http.Response('', 404);
    }
    final response = nested
        ? {'subscription': subscription, 'information': <String, dynamic>{}}
        : subscription;
    return http.Response(jsonEncode(response), 200);
  });
  final account = await NovelAiAuthService(client: client)
      .fetchSubscription('fixture');
  expect(paths, ['/user/subscription', if (nested) '/user/data']);
  return account;
}

void main() {
  test(
    'direct subscription caches the measured usage separately from Anlas',
    () async {
      final account = await _fetch({..._subscription, 'usage': _usage});
      expect(account.tier, SubscriptionTier.opus);
      expect(account.active, isTrue);
      expect(account.totalAnlas, 617);
      expect(account.usage?.toJson(), _usage);
      expect(account.checkedAt, isNotNull);

      final cached = AccountSubscription.fromJson(
        jsonDecode(jsonEncode(account.toJson())) as Map<String, dynamic>,
      );
      expect(cached.usage?.toJson(), _usage);
      expect(
        cached.checkedAt?.millisecondsSinceEpoch,
        account.checkedAt!.millisecondsSinceEpoch,
      );
      expect(cached.totalAnlas, 617);
    },
  );

  test(
    'nested subscription preserves an above-cap level and paused refill',
    () async {
      final account = await _fetch({
        ..._subscription,
        'usage': {
          ..._usage,
          'percent': 137,
          'purchasedPercent': 400,
          'timeUntilNextPercent': 0,
        },
      }, nested: true);
      expect(account.usage?.percent, 137);
      expect(account.usage?.purchasedPercent, 400);
      expect(account.usage?.timeUntilNextPercent, 0);
      expect(account.usage?.isNegative, isFalse);
      expect(account.totalAnlas, 617);
    },
  );

  test('zero percent preserves the independent unavailable flag', () async {
    for (final unavailable in [false, true]) {
      final account = await _fetch({
        ..._subscription,
        'usage': {
          ..._usage,
          'percent': 0,
          'purchasedPercent': 0,
          'isNegative': unavailable,
        },
      });
      expect(account.usage?.percent, 0);
      expect(account.usage?.purchasedPercent, 0);
      expect(account.usage?.isNegative, unavailable);
      expect(account.usage?.timeUntilNextPercent, 86);
    }
  });

  test('missing usage remains unknown in the API and older caches', () async {
    final account = await _fetch(_subscription);
    expect(account.usage, isNull);
    expect(account.toJson().containsKey('usage'), isFalse);
    expect(AccountSubscription.fromJson(account.toJson()).usage, isNull);
    expect(account.totalAnlas, 617);
  });

  test(
    'malformed status never becomes a fabricated zero or breaks login',
    () async {
      for (final invalid in <Object?>[
        null,
        'invalid',
        [],
        for (final key in _usage.keys) {..._usage}..remove(key),
        {..._usage, 'percent': -1},
        {..._usage, 'percent': 0.5},
        {..._usage, 'percent': '0'},
        {..._usage, 'purchasedPercent': 401},
        {..._usage, 'isNegative': 0},
        {..._usage, 'timeUntilNextPercent': -1},
      ]) {
        final account = await _fetch({..._subscription, 'usage': invalid});
        expect(account.usage, isNull, reason: '$invalid');
        expect(account.totalAnlas, 617);
        expect(account.tier, SubscriptionTier.opus);
        final cached = AccountSubscription.fromJson({
          ...account.toJson(),
          'usage': invalid,
        });
        expect(cached.usage, isNull);
        expect(cached.totalAnlas, 617);
      }
    },
  );
}
