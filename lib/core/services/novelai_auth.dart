import 'dart:convert';
import 'dart:math';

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

  static const String defaultApiBaseUrl = 'https://api.novelai.net';

  final http.Client _client;
  final String apiBaseUrl;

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
    final uri = Uri.parse('${_cleanBase(apiBaseUrl)}/user/login');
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

    if (response.statusCode == 401) {
      throw const NovelAiAuthException('邮箱或密码错误，认证失败 (401)', statusCode: 401);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw NovelAiAuthException(
        '登录失败 (HTTP ${response.statusCode}): ${_extractError(response.body)}',
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final token = (decoded['accessToken'] ?? '').toString().trim();
    if (token.isEmpty) {
      throw const NovelAiAuthException('服务器未返回有效的 accessToken');
    }
    return token;
  }

  /// Fetches subscription tier and Anlas balance for either a Persistent API
  /// Token (`pst-...`) or a login `accessToken` JWT.
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw const NovelAiAuthException('Token 不能为空');
    }

    final uri = Uri.parse('${_cleanBase(apiBaseUrl)}/user/subscription');
    final response = await _client
        .get(
          uri,
          headers: {
            'Authorization': 'Bearer $cleanToken',
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 20));

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw NovelAiAuthException(
        'Token 无效或已过期 (HTTP ${response.statusCode})',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw NovelAiAuthException(
        '获取账号订阅失败 (HTTP ${response.statusCode}): ${_extractError(response.body)}',
        statusCode: response.statusCode,
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final tierInt = (data['tier'] as num?)?.toInt() ?? 0;
    final active = data['active'] == true;
    final expiresAtSec = (data['expiresAt'] as num?)?.toInt();
    final trainingSteps =
        (data['trainingStepsLeft'] as Map<String, dynamic>?) ?? const {};
    final fixed =
        (trainingSteps['fixedTrainingStepsLeft'] as num?)?.toInt() ?? 0;
    final purchased =
        (trainingSteps['purchasedTrainingSteps'] as num?)?.toInt() ?? 0;

    return AccountSubscription(
      tier: SubscriptionTier.fromTierInt(tierInt),
      active: active,
      fixedAnlas: fixed,
      purchasedAnlas: purchased,
      expiresAt: expiresAtSec != null && expiresAtSec > 0
          ? DateTime.fromMillisecondsSinceEpoch(expiresAtSec * 1000)
          : null,
      checkedAt: DateTime.now(),
      accountHint: accountHint ?? _maskToken(cleanToken),
    );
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
