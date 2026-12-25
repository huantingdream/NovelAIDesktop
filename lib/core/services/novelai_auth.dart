import 'dart:convert';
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
    : _client = client ?? http.Client();

  /// NovelAI migrated `/user/subscription`, `/user/data`, and `/user/login`
  /// to `image.novelai.net` (old `api.novelai.net` paths return 404).
  static const String defaultApiBaseUrl = 'https://image.novelai.net';

  final http.Client _client;
  final String apiBaseUrl;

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
  }

  /// Logs in with email & password and returns the session accessToken JWT.
  Future<String> loginWithCredentials({
    required String email,
    required String password,
  }) async {
    final key = await deriveAccessKey(email: email, password: password);
    final bases = _candidateBases(apiBaseUrl);
    http.Response? lastResp;

    for (final base in bases) {
      final uri = Uri.parse('$base/user/login');
      final response = await _client
          .post(
            uri,
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'key': key}),
          )
          .timeout(const Duration(seconds: 25));
      lastResp = response;
      if (response.statusCode == 404) continue;
      if (response.statusCode == 401) {
        throw const NovelAiAuthException('邮箱或密码错误，认证失败 (401)', statusCode: 401);
      }
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final token = (decoded['accessToken'] ?? '').toString().trim();
        if (token.isEmpty) {
          throw const NovelAiAuthException('服务器未返回有效的 accessToken');
        }
        return token;
      }
      throw NovelAiAuthException(
        '登录失败 (HTTP ${response.statusCode}): ${_extractError(response.body)}',
        statusCode: response.statusCode,
      );
    }

    throw NovelAiAuthException(
      '登录接口不可用 (HTTP ${lastResp?.statusCode ?? 404})，建议使用 Persistent API Token 登录',
      statusCode: lastResp?.statusCode ?? 404,
    );
  }

  /// Fetches subscription tier and Anlas balance for either a Persistent API
  /// Token (`pst-...`) or a login `accessToken` JWT.
  /// Automatically tries `image.novelai.net/user/subscription`, `/user/data`,
  /// and fallback hosts so endpoint migrations never break login.
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw const NovelAiAuthException('Token 不能为空');
    }

    final bases = _candidateBases(apiBaseUrl);
    final paths = ['/user/subscription', '/user/data'];
    http.Response? lastResp;

    for (final base in bases) {
      for (final path in paths) {
        final uri = Uri.parse('$base$path');
        final response = await _client
            .get(
              uri,
              headers: {
                'Authorization': 'Bearer $cleanToken',
                'Accept': 'application/json',
              },
            )
            .timeout(const Duration(seconds: 20));
        lastResp = response;

        if (response.statusCode == 404) continue;
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw NovelAiAuthException(
            'Token 无效或已过期 (HTTP ${response.statusCode})',
            statusCode: response.statusCode,
          );
        }
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final decoded = jsonDecode(response.body) as Map<String, dynamic>;
          return _parseSubscriptionJson(
            decoded,
            cleanToken: cleanToken,
            accountHint: accountHint,
          );
        }
        throw NovelAiAuthException(
          '获取账号订阅失败 (HTTP ${response.statusCode}): ${_extractError(response.body)}',
          statusCode: response.statusCode,
        );
      }
    }

    throw NovelAiAuthException(
      '账号订阅接口返回 404（请检查「设置 → 接口与迁移」中的 API 地址是否为 https://image.novelai.net）',
      statusCode: lastResp?.statusCode ?? 404,
    );
  }

  static AccountSubscription _parseSubscriptionJson(
    Map<String, dynamic> decoded, {
    required String cleanToken,
    String? accountHint,
  }) {
    final sub = decoded['subscription'] is Map<String, dynamic>
        ? decoded['subscription'] as Map<String, dynamic>
        : decoded;
    final info = decoded['information'] is Map<String, dynamic>
        ? decoded['information'] as Map<String, dynamic>
        : decoded;

    final tierInt = (sub['tier'] as num?)?.toInt() ?? 0;
    final active = sub['active'] == true;
    final expiresAtRaw = (sub['expiresAt'] as num?)?.toInt();
    final trainingSteps =
        (sub['trainingStepsLeft'] as Map<String, dynamic>?) ?? const {};
    final fixed =
        (trainingSteps['fixedTrainingStepsLeft'] as num?)?.toInt() ?? 0;
    final purchased =
        (trainingSteps['purchasedTrainingSteps'] as num?)?.toInt() ?? 0;

    final emailHint = info['plainTextEmail']?.toString().trim();
    final resolvedHint = (accountHint != null && accountHint.isNotEmpty)
        ? accountHint
        : (emailHint != null && emailHint.isNotEmpty
              ? emailHint
              : _maskToken(cleanToken));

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
      expiresAt: expiresAt,
      checkedAt: DateTime.now(),
      accountHint: resolvedHint,
    );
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

  static String _maskToken(String token) {
    if (token.length <= 12) return 'API Token';
    return '${token.substring(0, 6)}...${token.substring(token.length - 4)}';
  }

  static String _extractError(String body) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map) {
        final msg = parsed['message'] ?? parsed['error'] ?? parsed['detail'];
        if (msg != null) return msg.toString();
      }
    } catch (_) {}
    final trimmed = body.trim();
    return trimmed.length > 160 ? '${trimmed.substring(0, 160)}...' : trimmed;
  }
}
