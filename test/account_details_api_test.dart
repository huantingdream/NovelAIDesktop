import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';

const _email = 'example.person@example.invalid';
const _fixture = 'synthetic-test-value';
const _perks = {
  'maxPriorityActions': 1000,
  'startPriority': 10,
  'contextTokens': 8192,
  'unlimitedMaxPriority': false,
  'moduleTrainingSteps': 0,
};
const _subscription = {
  'tier': 3,
  'active': true,
  'isGracePeriod': true,
  'accountType': 2,
  'isNewCustomer': false,
  'isPaypal': true,
  'paymentProcessor': 'PayPal',
  'paymentProcessorData': {
    'status': 'ACTIVE',
    'nextPaymentAt': 1900000000,
    'cancelAtPeriodEnd': false,
    'customerId': 'private-reference',
    'contact': _email,
  },
  'perks': _perks,
  'trainingStepsLeft': {
    'fixedTrainingStepsLeft': 20,
    'purchasedTrainingSteps': 5,
  },
};
const _priority = {
  'maxPriorityActions': 0,
  'nextRefillAt': 1900000000000,
  'taskPriority': 3.25,
};
const _information = {
  'emailVerified': true,
  'emailVerificationLetterSent': false,
  'hasPlaintextEmail': true,
  'plainTextEmail': _email,
  'allowMarketingEmails': false,
  'trialActivated': true,
  'trialActionsLeft': 5,
  'trialImagesLeft': 0,
  'accountCreatedAt': 1600000000,
  'banStatus': 'warning',
  'banMessage': 'private-notice',
  'needsAddressChange': false,
  'loginMethod': 'email',
};

http.Response _json(Object? body) => http.Response(jsonEncode(body), 200);

void main() {
  test('subscription caches only grace and perks among new fields', () async {
    final api = NovelAiAuthService(
      client: MockClient((request) async {
        expect(request.url.path, '/user/subscription');
        return _json(_subscription);
      }),
    );
    final account = await api.fetchSubscription(_fixture, accountHint: _email);
    expect(account.isGracePeriod, isTrue);
    expect(account.perks?.toJson(), _perks);
    expect(account.isNewCustomer, isFalse);
    expect(account.accountType, 2);
    expect(account.paymentProcessor, 'paypal');
    expect(account.isPaypal, isTrue);
    expect(account.paymentDetails?.status, 'active');
    expect(
      account.paymentDetails?.nextPaymentAt?.millisecondsSinceEpoch,
      1900000000000,
    );
    expect(account.paymentDetails?.cancelAtPeriodEnd, isFalse);
    expect(account.totalAnlas, 25);
    expect(account.accountHint, 'e***@e***');
    expect(account.priority, isNull);
    expect(account.information, isNull);
    final json = account.toJson();
    expect(
      json.keys,
      unorderedEquals([
        'tier',
        'active',
        'fixedAnlas',
        'purchasedAnlas',
        'expiresAt',
        'checkedAt',
        'accountHint',
        'perks',
        'isGracePeriod',
      ]),
    );
    final cached = AccountSubscription.fromJson(json);
    expect(cached.perks?.toJson(), _perks);
    expect(cached.isGracePeriod, isTrue);
    expect(cached.isNewCustomer, isNull);
    expect(cached.paymentDetails, isNull);
    expect(cached.accountHint, account.accountHint);
  });

  test(
    'individual calls only use the requested lightweight endpoint',
    () async {
      final calls = <String>[];
      final api = NovelAiAuthService(
        apiBaseUrl: 'https://api.novelai.net',
        client: MockClient((request) async {
          calls.add(request.url.path);
          expect(request.url.host, 'image.novelai.net');
          expect(request.method, 'GET');
          expect(request.headers['Authorization'], 'Bearer $_fixture');
          return _json(
            request.url.path == '/user/priority' ? _priority : _information,
          );
        }),
      );
      final priority = await api.fetchPriority(' $_fixture ');
      final info = await api.fetchAccountInformation(_fixture);
      expect(calls, ['/user/priority', '/user/information']);
      expect(priority.maxPriorityActions, 0);
      expect(priority.taskPriority, 3.25);
      expect(priority.nextRefillAt?.millisecondsSinceEpoch, 1900000000000);
      expect(info.emailVerified, isTrue);
      expect(info.emailVerificationLetterSent, isFalse);
      expect(info.hasPlaintextEmail, isTrue);
      expect(info.maskedEmail, 'e***@e***');
      expect(info.allowMarketingEmails, isFalse);
      expect(info.trialActivated, isTrue);
      expect(info.trialActionsLeft, 5);
      expect(info.trialImagesLeft, 0);
      expect(info.accountCreatedAt?.millisecondsSinceEpoch, 1600000000000);
      expect(info.banStatus, 'warning');
      expect(info.hasBanMessage, isTrue);
      expect(info.needsAddressChange, isFalse);
      expect(info.loginMethod, 'email');
    },
  );

  test(
    '404 fallback reuses nested data without persisting profile fields',
    () async {
      final calls = <String>[];
      final api = NovelAiAuthService(
        client: MockClient((request) async {
          calls.add(request.url.path);
          if (request.url.path == '/user/subscription') {
            return http.Response('', 404);
          }
          return _json({
            'subscription': _subscription,
            'information': _information,
            'priority': _priority,
            'settings': 'private-settings',
            'keystore': {'keystore': 'private-key-data'},
          });
        }),
      );
      final sub = await api.fetchSubscription(_fixture);
      expect(calls, ['/user/subscription', '/user/data']);
      expect(sub.priority?.taskPriority, 3.25);
      expect(sub.information?.trialActionsLeft, 5);
      expect(sub.accountHint, 'e***@e***');
      final saved = jsonEncode(sub.toJson());
      for (final secret in [
        _email,
        _fixture,
        'private-',
        'information',
        'priority',
        'paymentProcessor',
        'paymentDetails',
        'banMessage',
      ]) {
        expect(saved, isNot(contains(secret)));
      }
    },
  );

  test(
    'missing or unrecognized fields do not expose text or infer status',
    () async {
      final api = NovelAiAuthService(
        client: MockClient((request) async {
          return _json({
            'tier': 3,
            'perks': {'contextTokens': 'unknown', 'startPriority': 1},
            'paymentProcessor': 'private-reference',
            'paymentProcessorData': {
              'status': _email,
              'expiresAt': 1900000000,
              'nextPaymentAt': 'invalid',
              'cancelAtPeriodEnd': 'false',
              'customerId': 123,
            },
            'trialActionsLeft': false,
            'plainTextEmail': 'not an email',
            'accountCreatedAt': 9000000000000000,
            'banMessage': null,
            'banStatus': _email,
            'loginMethod': 'private-reference',
            'taskPriority': 'bad',
          });
        }),
      );
      final sub = await api.fetchSubscription(_fixture);
      expect(sub.accountHint, 'API Token');
      expect(sub.isGracePeriod, isNull);
      expect(sub.perks?.startPriority, 1);
      expect(sub.perks?.contextTokens, isNull);
      expect(sub.paymentProcessor, isNull);
      expect(sub.paymentDetails, isNull);
      expect(sub.accountType, isNull);
      expect(sub.isPaypal, isNull);
      expect(sub.isNewCustomer, isNull);
      final info = await api.fetchAccountInformation(_fixture);
      expect(info.maskedEmail, isNull);
      expect(info.trialActionsLeft, isNull);
      expect(info.trialImagesLeft, isNull);
      expect(info.accountCreatedAt, isNull);
      expect(info.hasBanMessage, isFalse);
      expect(info.loginMethod, isNull);
      expect(info.banStatus, isNull);
      final priority = await api.fetchPriority(_fixture);
      expect(priority.taskPriority, isNull);
      expect(priority.nextRefillAt, isNull);
      expect(priority.maxPriorityActions, isNull);
    },
  );

  test('legacy caches redact account hints and ignore transient fields', () {
    final old = AccountSubscription.fromJson({
      'tier': 'opus',
      'accountHint': _email,
      'information': _information,
      'priority': _priority,
      'paymentProcessor': 'paypal',
    });
    expect(old.accountHint, 'e***@e***');
    expect(old.information, isNull);
    expect(old.priority, isNull);
    expect(old.paymentProcessor, isNull);
    expect(old.perks, isNull);
    expect(old.isGracePeriod, isNull);
    expect(
      AccountSubscription.fromJson({'accountHint': _fixture}).accountHint,
      'API Token',
    );
    expect(jsonEncode(old.toJson()), isNot(contains(_email)));
  });

  test('lightweight 404 retries the same path on the fallback host', () async {
    final hosts = <String>[];
    final api = NovelAiAuthService(
      apiBaseUrl: 'https://custom.example.invalid/',
      client: MockClient((request) async {
        expect(request.url.path, '/user/priority');
        hosts.add(request.url.host);
        if (hosts.length == 1) return http.Response('', 404);
        return _json(_priority);
      }),
    );
    expect((await api.fetchPriority(_fixture)).taskPriority, 3.25);
    expect(hosts, ['custom.example.invalid', 'image.novelai.net']);
  });

  test('HTTP, transport and decoding errors never echo raw data', () async {
    for (final status in [401, 403, 404, 429, 500, 200, -1]) {
      final api = NovelAiAuthService(
        client: MockClient((_) async {
          if (status < 0) throw Exception('$_email $_fixture');
          return http.Response('$_email $_fixture', status);
        }),
      );
      final failure = isA<NovelAiAuthException>()
          .having((e) => e.toString(), 'message', isNot(contains(_email)))
          .having((e) => e.toString(), 'message', isNot(contains(_fixture)))
          .having(
            (e) => e.statusCode,
            'HTTP status',
            status >= 400 ? status : null,
          );
      await expectLater(api.fetchPriority(_fixture), throwsA(failure));
      await expectLater(
        api.fetchAccountInformation(_fixture),
        throwsA(failure),
      );
      await expectLater(api.fetchSubscription(_fixture), throwsA(failure));
    }
  });
}
