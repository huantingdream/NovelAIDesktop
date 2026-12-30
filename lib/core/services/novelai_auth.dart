import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import '../models/account_models.dart';

class NovelAiAuthException implements Exception {
  const NovelAiAuthException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class NovelAiAuthService {
  NovelAiAuthService({http.Client? client, this.apiBaseUrl = defaultApiBaseUrl})
    : _ownsClient = client == null,
      _client = client ?? http.Client();

  /// NovelAI migrated `/user/subscription`, `/user/data`, and `/user/login`
  /// to `image.novelai.net` (old `api.novelai.net` paths return 404).
  static const String defaultApiBaseUrl = 'https://image.novelai.net';

  final bool _ownsClient;
  final http.Client _client;
  final String apiBaseUrl;

  void close() {
    if (_ownsClient) _client.close();
  }

  /// Match novelai-chrome-assistant/src/wire.ts accountId exactly.
  static String? driveOwner(Map<String, dynamic> data) {
    final info = data['information'] ?? data;
    if (info is! Map) return null;
    final id = info['id'];
    final email = info['plainTextEmail'];
    final created = info['accountCreatedAt'];
    String? identity;
    if (id is String && id.isNotEmpty || id is num && id != 0) {
      identity = id.toString();
    } else if (email is String && email.trim().isNotEmpty) {
      identity = email.trim().toLowerCase();
    } else if (created is num && created.isFinite && created > 0) {
      identity =
          'created:${created == created.toInt() ? created.toInt() : created}';
    }
    if (identity == null) return null;
    return sha256
        .convert(utf8.encode('nai-assistant/v1/$identity'))
        .toString()
        .substring(0, 32);
  }

  Future<String> fetchDriveOwner(String token) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw const NovelAiAuthException('请先登录 NovelAI，再连接 Google Drive');
    }
    var sawAuthError = false;
    var sawNetworkError = false;
    for (final base in _candidateBases(apiBaseUrl)) {
      for (final path in ['/user/data', '/user/information']) {
        try {
          final r = await _client
              .get(
                Uri.parse('$base$path'),
                headers: {
                  'Authorization': 'Bearer $cleanToken',
                  'Accept': 'application/json',
                },
              )
              .timeout(const Duration(seconds: 15));
          if (r.statusCode == 401 || r.statusCode == 403) {
            sawAuthError = true;
            continue;
          }
          if (r.statusCode != 200) continue;
          final decoded = jsonDecode(utf8.decode(r.bodyBytes));
          if (decoded is! Map<String, dynamic>) continue;
          final owner = driveOwner(decoded);
          if (owner != null) return owner;
        } catch (_) {
          sawNetworkError = true;
        }
      }
    }
    if (sawAuthError) {
      throw const NovelAiAuthException(
        'NovelAI 登录已过期或 Token 无效，请先在「用量」页重新登录后再连接 Google Drive。',
        statusCode: 401,
      );
    }
    if (sawNetworkError) {
      throw const NovelAiAuthException('无法连接 NovelAI 账号接口，请检查网络或代理设置后重试。');
    }
    throw const NovelAiAuthException('无法识别 NovelAI 账号，已暂停 Drive 同步。请重新登录后重试。');
  }

  /// Derives the NovelAI login access key using Blake2b + Argon2id, matching
  /// NovelAI's official client authentication protocol.
  Future<String> deriveAccessKey({
    required String email,
    required String password,
  }) async {
    final normalizedEmail = email.trim();
    if (normalizedEmail.isEmpty || password.isEmpty) {
      throw const NovelAiAuthException('邮箱和密码不能为空');
    }

    final prefix = password.substring(0, min(6, password.length));
    final preSalt = '$prefix${normalizedEmail}novelai_data_access_key';
    return Isolate.run(() async {
      final blake2b = Blake2b(hashLengthInBytes: 16);
      final saltHash = await blake2b.hash(utf8.encode(preSalt));

      final argon2 = Argon2id(
        parallelism: 1,
        memory: 2000000 ~/ 1024,
        iterations: 2,
        hashLength: 64,
      );

      final derived = await argon2.deriveKeyFromPassword(
        password: password,
        nonce: saltHash.bytes,
      );
      final rawBytes = await derived.extractBytes();
      final encoded = base64Url.encode(rawBytes);
      return encoded.substring(0, min(64, encoded.length));
    });
  }

  /// Logs in with email & password and returns the session accessToken JWT.
  Future<String> loginWithCredentials({
    required String email,
    required String password,
  }) async {
    final key = await deriveAccessKey(email: email, password: password);
    final bases = _loginCandidateBases(apiBaseUrl);
    http.Response? lastResp;

    for (final base in bases) {
      final uri = Uri.parse('$base/user/login');
      final http.Response response;
      try {
        response = await _client
            .post(
              uri,
              headers: const {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode({'key': key}),
            )
            .timeout(const Duration(seconds: 25));
      } on TimeoutException {
        throw const NovelAiAuthException('登录请求超时，请检查网络连接后重试');
      } on http.ClientException {
        throw const NovelAiAuthException('无法连接登录服务，请检查网络或接口地址');
      }
      lastResp = response;
      if (response.statusCode == 404) continue;
      if (response.statusCode == 401) {
        throw const NovelAiAuthException('邮箱或密码错误，认证失败 (401)', statusCode: 401);
      }
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final Object? decoded;
        try {
          decoded = jsonDecode(
            utf8.decode(response.bodyBytes, allowMalformed: true),
          );
        } on FormatException {
          throw const NovelAiAuthException('服务器返回了无法解析的登录响应');
        }
        final token = decoded is Map
            ? (decoded['accessToken'] ?? '').toString().trim()
            : '';
        if (token.isEmpty) {
          throw const NovelAiAuthException('服务器未返回有效的 accessToken');
        }
        return token;
      }
      throw NovelAiAuthException(
        '登录失败 (HTTP ${response.statusCode})',
        statusCode: response.statusCode,
      );
    }

    throw NovelAiAuthException(
      '登录接口不可用 (HTTP ${lastResp?.statusCode ?? 404})，建议使用 Persistent API Token 登录',
      statusCode: lastResp?.statusCode ?? 404,
    );
  }

  /// Fetches subscription tier, Anlas and optional Opus usage for a Persistent API
  /// Token (`pst-...`) or a login `accessToken` JWT.
  /// Automatically tries `image.novelai.net/user/subscription`, `/user/data`,
  /// and fallback hosts so endpoint migrations never break login.
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) async {
    final data = await _fetchAccountJson(token, const [
      '/user/subscription',
      '/user/data',
    ], '账号订阅');
    return _parseSubscriptionJson(data, accountHint: accountHint);
  }

  Future<AccountPriority> fetchPriority(String token) async =>
      AccountPriority.fromJson(
        await _fetchAccountJson(token, const ['/user/priority'], '任务优先级'),
      );

  Future<AccountInformation> fetchAccountInformation(String token) async =>
      AccountInformation.fromJson(
        await _fetchAccountJson(token, const ['/user/information'], '账号信息'),
      );

  /// Server error bodies and network exceptions may contain personal data.
  Future<Map<String, dynamic>> _fetchAccountJson(
    String token,
    List<String> paths,
    String label,
  ) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw const NovelAiAuthException('Token 不能为空');
    }

    for (final base in _candidateBases(apiBaseUrl)) {
      for (final path in paths) {
        final http.Response response;
        try {
          response = await _client
              .get(
                Uri.parse('$base$path'),
                headers: {
                  'Authorization': 'Bearer $cleanToken',
                  'Accept': 'application/json',
                },
              )
              .timeout(const Duration(seconds: 20));
        } catch (_) {
          throw NovelAiAuthException('无法连接 NovelAI$label接口，请检查网络或代理设置。');
        }

        if (response.statusCode == 404) continue;
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw NovelAiAuthException(
            'Token 无效或已过期 (HTTP ${response.statusCode})',
            statusCode: response.statusCode,
          );
        }
        if (response.statusCode >= 200 && response.statusCode < 300) {
          try {
            final decoded = jsonDecode(utf8.decode(response.bodyBytes));
            if (decoded is Map<String, dynamic>) return decoded;
          } on FormatException {
            // Do not include the raw response in the error.
          }
          throw NovelAiAuthException('NovelAI$label接口返回格式异常。');
        }
        throw NovelAiAuthException(
          '获取$label失败 (HTTP ${response.statusCode})',
          statusCode: response.statusCode,
        );
      }
    }

    throw NovelAiAuthException(
      '$label接口返回 404（请检查「设置 → 接口与迁移」中的 API 地址是否为 https://image.novelai.net）',
      statusCode: 404,
    );
  }

  static AccountSubscription _parseSubscriptionJson(
    Map<String, dynamic> decoded, {
    String? accountHint,
  }) {
    final sub = decoded['subscription'] is Map<String, dynamic>
        ? decoded['subscription'] as Map<String, dynamic>
        : decoded;
    final info = decoded['information'];
    final priority = decoded['priority'];
    final information = info is Map<String, dynamic>
        ? AccountInformation.fromJson(info)
        : null;

    final tierInt = (sub['tier'] as num?)?.toInt() ?? 0;
    final active = sub['active'] == true;
    final expiresAtRaw = (sub['expiresAt'] as num?)?.toInt();
    final trainingSteps =
        (sub['trainingStepsLeft'] as Map<String, dynamic>?) ?? const {};
    final fixed =
        (trainingSteps['fixedTrainingStepsLeft'] as num?)?.toInt() ?? 0;
    final purchased =
        (trainingSteps['purchasedTrainingSteps'] as num?)?.toInt() ?? 0;

    final resolvedHint =
        AccountInformation.maskEmail(accountHint) ??
        information?.maskedEmail ??
        'API Token';

    DateTime? expiresAt;
    if (expiresAtRaw != null && expiresAtRaw > 0) {
      final ms = expiresAtRaw < 1000000000000
          ? expiresAtRaw * 1000
          : expiresAtRaw;
      expiresAt = DateTime.fromMillisecondsSinceEpoch(ms);
    }

    return AccountSubscription(
      tier: SubscriptionTier.fromTierInt(tierInt),
      active: active,
      fixedAnlas: fixed,
      purchasedAnlas: purchased,
      usage: OpusUsage.tryFromJson(sub['usage']),
      expiresAt: expiresAt,
      checkedAt: DateTime.now(),
      accountHint: resolvedHint,
      isGracePeriod: sub['isGracePeriod'] is bool ? sub['isGracePeriod'] : null,
      perks: SubscriptionPerks.tryFromJson(sub['perks']),
      accountType: sub['accountType'] is int ? sub['accountType'] : null,
      isNewCustomer: sub['isNewCustomer'] is bool ? sub['isNewCustomer'] : null,
      isPaypal: sub['isPaypal'] is bool ? sub['isPaypal'] : null,
      paymentProcessor: PaymentDetails.processorName(sub['paymentProcessor']),
      paymentDetails: PaymentDetails.tryFromJson(sub['paymentProcessorData']),
      priority: priority is Map<String, dynamic>
          ? AccountPriority.fromJson(priority)
          : null,
      information: information,
    );
  }

  static List<String> _loginCandidateBases(String configured) {
    final clean = _cleanBase(configured);
    // Never forward email/derived key from a custom proxy URL to the official
    // endpoint. Only fall back from empty or the deprecated api.novelai.net host.
    if (clean.isEmpty) return const [defaultApiBaseUrl];
    if (clean == 'https://api.novelai.net') {
      return const [defaultApiBaseUrl, 'https://api.novelai.net'];
    }
    return [clean];
  }

  static List<String> _candidateBases(String configured) {
    final clean = _cleanBase(configured);
    final list = <String>[];
    // If legacy api.novelai.net was persisted, prioritize image.novelai.net first.
    if (clean == 'https://api.novelai.net') {
      list.add(defaultApiBaseUrl);
      list.add(clean);
    } else {
      if (clean.isNotEmpty) list.add(clean);
      if (!list.contains(defaultApiBaseUrl)) list.add(defaultApiBaseUrl);
    }
    return list;
  }

  static String _cleanBase(String url) =>
      url.trim().replaceAll(RegExp(r'/+$'), '');
}
