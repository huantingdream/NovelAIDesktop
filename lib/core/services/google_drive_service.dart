import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../models/drive_models.dart';
import 'credential_vault.dart';
import 'platform_opener.dart';
import 'storage_service.dart';

class GoogleDriveException implements Exception {
  const GoogleDriveException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class GoogleDriveService {
  GoogleDriveService({
    http.Client? client,
    Future<void> Function(Duration)? sleep,
    this.maxRateLimitRetries = 3,
    Random? random,
  }) : _ownsClient = client == null,
       _client = client ?? http.Client(),
       _sleep = sleep ?? Future<void>.delayed,
       _random = random ?? Random();

  /// Least-privilege scopes: visible `NovelAI/` images live under `drive.file`,
  /// while hidden app configuration, presets, stories and wildcards JSON live
  /// inside `appDataFolder` via `drive.appdata`.
  static const String driveFileScope =
      'https://www.googleapis.com/auth/drive.file';
  static const String appDataScope =
      'https://www.googleapis.com/auth/drive.appdata';
  static const String driveScope = '$driveFileScope $appDataScope';
  static const String appDataFolder = 'appDataFolder';

  /// Optional build-time OAuth client for zero-config sign-in
  /// (`--dart-define=GOOGLE_DRIVE_CLIENT_ID=...`).
  static const String defaultClientId = String.fromEnvironment(
    'GOOGLE_DRIVE_CLIENT_ID',
  );
  static const String defaultClientSecret = String.fromEnvironment(
    'GOOGLE_DRIVE_CLIENT_SECRET',
  );

  static bool get hasBuiltInOAuthClient => defaultClientId.trim().isNotEmpty;

  static String resolveClientId(GoogleDriveConfig config) {
    final custom = config.clientId.trim();
    return custom.isNotEmpty ? custom : defaultClientId.trim();
  }

  static String resolveClientSecret(GoogleDriveConfig config) {
    final custom = config.clientSecret.trim();
    return custom.isNotEmpty ? custom : defaultClientSecret.trim();
  }

  static const String _apiBase = 'https://www.googleapis.com';
  static const String _folderMime = 'application/vnd.google-apps.folder';
  static const Uuid _uuid = Uuid();

  final bool _ownsClient;
  final http.Client _client;
  final Future<void> Function(Duration) _sleep;
  final int maxRateLimitRetries;
  final Random _random;
  static const _storyAssetsFolder = 'StoryAssets';
  static const maxStoryAssetBytes = 32 * 1024 * 1024;
  static final _storyFileId = RegExp(r'^[a-zA-Z0-9_-]{1,512}$');
  final _storyFolders = <(String, String), Future<String>>{};
  final _storyUploads = <(String, String), Future<String>>{};
  final _inFlightFolders = <(String, String), Future<String>>{};
  final _inFlightTokenRefresh =
      <
        String,
        Future<({String accessToken, GoogleDriveConfig updatedConfig})>
      >{};
  final _booksContentDigests =
      <String, ({String rawDigest, String contentDigest})>{};
  Completer<String>? _pendingAuthCompleter;
  Map<String, String> _lastFolderPathsById = const {};
  String? _lastChangesStartPageToken;

  void close() {
    if (_ownsClient) _client.close();
  }

  /// Returns whether a Google Drive HTTP error response indicates rate limiting
  /// or temporary quota throttling rather than a permanent permission failure.
  static bool isRateLimitResponse(int statusCode, String body) {
    if (statusCode == 429) return true;
    if (statusCode != 403) return false;
    final lower = body.toLowerCase();
    const nonRetryableReasons = [
      'insufficientpermissions',
      'insufficientfilepermissions',
      'accessnotconfigured',
      'autherror',
      'domainpolicy',
      'cannotmodifyinheritedpermission',
    ];
    for (final reason in nonRetryableReasons) {
      if (lower.contains(reason)) return false;
    }
    const rateLimitReasons = [
      'ratelimitexceeded',
      'userratelimitexceeded',
      'sharingratelimitexceeded',
      'quotaexceeded',
      'rate limit',
      'too many requests',
    ];
    for (final reason in rateLimitReasons) {
      if (lower.contains(reason)) return true;
    }
    return lower.trim().isEmpty;
  }

  static Duration? _parseRetryAfter(String? header) {
    if (header == null) return null;
    final seconds = int.tryParse(header.trim());
    if (seconds == null || seconds < 0) return null;
    final ms = (seconds * 1000).clamp(200, 30000);
    return Duration(milliseconds: ms);
  }

  Duration _backoffDelay(int attempt, String? retryAfterHeader) {
    final baseMs = 500 * (1 << attempt.clamp(0, 5));
    final jitterMs = _random.nextInt(250);
    final computed = Duration(milliseconds: min(baseMs + jitterMs, 30000));
    final retryAfter = _parseRetryAfter(retryAfterHeader);
    if (retryAfter != null && retryAfter > computed) {
      return retryAfter;
    }
    return computed;
  }

  Future<http.Response> _requestWithRetry(
    Future<http.Response> Function() send,
  ) async {
    for (var attempt = 0; ; attempt++) {
      final resp = await send();
      if (attempt < maxRateLimitRetries &&
          isRateLimitResponse(resp.statusCode, resp.body)) {
        await _sleep(_backoffDelay(attempt, resp.headers['retry-after']));
        continue;
      }
      return resp;
    }
  }

  Future<http.StreamedResponse> _streamWithRetry(
    http.Request Function() buildRequest, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    for (var attempt = 0; ; attempt++) {
      final resp = await _client.send(buildRequest()).timeout(timeout);
      if (attempt < maxRateLimitRetries &&
          (resp.statusCode == 429 || resp.statusCode == 403)) {
        final body = await resp.stream.bytesToString().timeout(timeout);
        if (isRateLimitResponse(resp.statusCode, body)) {
          await _sleep(_backoffDelay(attempt, resp.headers['retry-after']));
          continue;
        }
        final encoded = utf8.encode(body);
        return http.StreamedResponse(
          Stream.value(encoded),
          resp.statusCode,
          headers: resp.headers,
          contentLength: encoded.length,
          isRedirect: resp.isRedirect,
          persistentConnection: resp.persistentConnection,
          reasonPhrase: resp.reasonPhrase,
          request: resp.request,
        );
      }
      return resp;
    }
  }

  /// Folder-ID -> relative path map captured on the most recent
  /// [listCloudImages] scan, used to resolve incremental Drive change events
  /// without rescanning the entire folder tree.
  Map<String, String> get lastFolderPathsById => _lastFolderPathsById;

  /// Drive Changes API start page token captured during [listCloudImages].
  String? get lastChangesStartPageToken => _lastChangesStartPageToken;

  void cancelPendingConnect() {
    final pending = _pendingAuthCompleter;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(const GoogleDriveException('已取消 Google Drive 授权'));
    }
  }

  static String _randomUrlSafe(int byteLen) {
    final rng = Random.secure();
    final bytes = List<int>.generate(byteLen, (_) => rng.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static String _pkceChallenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64Url.encode(digest.bytes).replaceAll('=', '');
  }

  static String _escapeQuery(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  /// Interactive desktop OAuth 2.0 loopback flow (`http://127.0.0.1:<port>/oauth2`)
  /// with PKCE S256 and offline refresh token support.
  Future<GoogleDriveConfig> connectInteractive(
    GoogleDriveConfig current, {
    void Function(String authUrl, bool browserOpened)? onAuthUrl,
    void Function(GoogleDriveConfig authorized)? onAuthorized,
  }) async {
    final clientId = resolveClientId(current);
    final clientSecret = resolveClientSecret(current);
    if (clientId.isEmpty) {
      throw const GoogleDriveException(
        '请先填写 Google OAuth 客户端 ID（*.apps.googleusercontent.com）',
      );
    }
    // Validate root folder path BEFORE opening the browser.
    _parseRootFolderParts(current.rootFolderName);

    final verifier = _randomUrlSafe(48);
    final challenge = _pkceChallenge(verifier);
    final state = _randomUrlSafe(24);

    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    } on SocketException catch (e) {
      throw GoogleDriveException('无法启动本机 OAuth 回调端口（127.0.0.1）：${e.message}');
    }
    final redirectUri = 'http://127.0.0.1:${server.port}/oauth2';
    final codeCompleter = Completer<String>();
    _pendingAuthCompleter = codeCompleter;

    final sub = server.listen((HttpRequest req) async {
      if (req.uri.path != '/oauth2') {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }
      final err = req.uri.queryParameters['error'];
      final gotState = req.uri.queryParameters['state'];
      final code = req.uri.queryParameters['code'];

      req.response.headers.contentType = ContentType.html;
      if (err != null) {
        req.response.write(_resultHtml(false, 'Google 授权已取消或失败：$err'));
        await req.response.close();
        if (!codeCompleter.isCompleted) {
          codeCompleter.completeError(GoogleDriveException('Google 授权失败：$err'));
        }
        return;
      }
      if (gotState != state || code == null || code.isEmpty) {
        req.response.write(_resultHtml(false, '授权校验失败（state 不匹配）'));
        await req.response.close();
        if (!codeCompleter.isCompleted) {
          codeCompleter.completeError(
            const GoogleDriveException('OAuth state 校验失败'),
          );
        }
        return;
      }

      req.response.write(
        _resultHtml(true, 'Google Drive 授权成功！你可以关闭此页面并返回 NovelAI Desktop。'),
      );
      await req.response.close();
      if (!codeCompleter.isCompleted) {
        codeCompleter.complete(code);
      }
    });

    try {
      final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': clientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'scope': driveScope,
        'access_type': 'offline',
        'prompt': 'consent',
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
      });

      final authUrl = authUri.toString();
      final browserOpened = await PlatformOpener.openUrl(authUrl);
      onAuthUrl?.call(authUrl, browserOpened);
      if (!browserOpened && onAuthUrl == null) {
        throw const GoogleDriveException('无法自动打开系统浏览器，请检查默认浏览器设置后重试');
      }

      final code = await codeCompleter.future.timeout(
        const Duration(minutes: 3),
        onTimeout: () =>
            throw const GoogleDriveException('等待浏览器授权超时（3 分钟），请重试'),
      );

      final tokenBody = <String, String>{
        'client_id': clientId,
        'code': code,
        'code_verifier': verifier,
        'grant_type': 'authorization_code',
        'redirect_uri': redirectUri,
        if (clientSecret.isNotEmpty) 'client_secret': clientSecret,
      };

      final tokenResp = await _client
          .post(
            Uri.parse('https://oauth2.googleapis.com/token'),
            headers: const {
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: tokenBody,
          )
          .timeout(const Duration(seconds: 25));

      if (tokenResp.statusCode < 200 || tokenResp.statusCode >= 300) {
        throw GoogleDriveException(
          '换取 Google Token 失败 (${tokenResp.statusCode})：${_extractErr(tokenResp.body)}',
          statusCode: tokenResp.statusCode,
        );
      }

      final tokenJson = jsonDecode(tokenResp.body) as Map<String, dynamic>;
      final accessToken = (tokenJson['access_token'] ?? '').toString().trim();
      final refreshToken = (tokenJson['refresh_token'] ?? '').toString().trim();
      final grantedScope = (tokenJson['scope'] ?? driveScope).toString().trim();
      final expiresIn = (tokenJson['expires_in'] as num?)?.toInt() ?? 3600;
      if (accessToken.isEmpty) {
        throw const GoogleDriveException('Google 未返回有效的 access_token');
      }

      final user = await _fetchAboutUser(accessToken);
      // A Drive grant allows browsing. Enable config sync by default for a
      // fresh sign-in so users can sync immediately without extra setup.
      final sameAccount =
          current.hasGrant &&
          current.accountEmail.isNotEmpty &&
          current.accountEmail.toLowerCase() == user.email.toLowerCase();
      final previous = sameAccount ? current : current.disconnected();
      final authorized = previous.copyWith(
        accessToken: accessToken,
        refreshToken: refreshToken.isNotEmpty
            ? refreshToken
            : previous.refreshToken,
        tokenExpiresAtMs:
            DateTime.now().millisecondsSinceEpoch + (expiresIn - 60) * 1000,
        grantedScope: grantedScope,
        accountName: user.displayName,
        accountEmail: user.email,
        deviceId: current.deviceId.isEmpty ? _uuid.v4() : current.deviceId,
        syncConfig: sameAccount ? previous.syncConfig : true,
        autoSync: sameAccount ? previous.autoSync : true,
      );
      onAuthorized?.call(authorized);
      return await bindRootFolder(authorized);
    } finally {
      if (identical(_pendingAuthCompleter, codeCompleter)) {
        _pendingAuthCompleter = null;
      }
      await sub.cancel();
      await server.close(force: true);
    }
  }

  /// Ensures a valid, non-expired Google Drive access token, refreshing silently
  /// with `refresh_token` when expired. Concurrent callers share one in-flight
  /// refresh per `(clientId, refreshToken)`.
  Future<({String accessToken, GoogleDriveConfig updatedConfig})>
  ensureValidToken(GoogleDriveConfig config) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (config.accessToken.isNotEmpty && config.tokenExpiresAtMs > now) {
      return (accessToken: config.accessToken, updatedConfig: config);
    }
    final clientId = resolveClientId(config);
    final clientSecret = resolveClientSecret(config);
    if (config.refreshToken.isEmpty || clientId.isEmpty) {
      throw const GoogleDriveException('Google Drive 登录已过期，请在设置中重新连接');
    }

    final key = '$clientId\u0000${config.refreshToken}';
    final existing = _inFlightTokenRefresh[key];
    if (existing != null) {
      final shared = await existing;
      return (
        accessToken: shared.accessToken,
        updatedConfig: config.copyWith(
          accessToken: shared.updatedConfig.accessToken,
          refreshToken: shared.updatedConfig.refreshToken,
          grantedScope: shared.updatedConfig.grantedScope,
          tokenExpiresAtMs: shared.updatedConfig.tokenExpiresAtMs,
        ),
      );
    }

    Future<({String accessToken, GoogleDriveConfig updatedConfig})>
    run() async {
      final body = <String, String>{
        'client_id': clientId,
        'refresh_token': config.refreshToken,
        'grant_type': 'refresh_token',
        if (clientSecret.isNotEmpty) 'client_secret': clientSecret,
      };
      final resp = await _client
          .post(
            Uri.parse('https://oauth2.googleapis.com/token'),
            headers: const {
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: body,
          )
          .timeout(const Duration(seconds: 20));

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw GoogleDriveException(
          '刷新 Google Drive 授权失败 (${resp.statusCode})，请重新连接',
          statusCode: resp.statusCode,
        );
      }
      final data =
          jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final nextToken = (data['access_token'] ?? '').toString().trim();
      final rotatedRefresh = (data['refresh_token'] ?? '').toString().trim();
      final scope = (data['scope'] ?? config.grantedScope).toString().trim();
      final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 3600;
      if (nextToken.isEmpty) {
        throw const GoogleDriveException('刷新 Google Token 返回空值');
      }

      final updated = config.copyWith(
        accessToken: nextToken,
        refreshToken: rotatedRefresh.isNotEmpty
            ? rotatedRefresh
            : config.refreshToken,
        grantedScope: scope,
        tokenExpiresAtMs:
            DateTime.now().millisecondsSinceEpoch + (expiresIn - 60) * 1000,
      );
      return (accessToken: nextToken, updatedConfig: updated);
    }

    final future = run();
    _inFlightTokenRefresh[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightTokenRefresh[key], future)) {
        _inFlightTokenRefresh.remove(key);
      }
    }
  }

  /// Uploads an original PNG directly to Google Drive under `rootFolderId`,
  /// creating nested `{date}/{preset}` subfolders automatically.
  Future<({String fileId, String fileName, GoogleDriveConfig updatedConfig})>
  uploadPng({
    required GoogleDriveConfig config,
    required String relativePath,
    required Uint8List bytes,
  }) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;

    final segments = relativePath
        .replaceAll(r'\', '/')
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) {
      throw const GoogleDriveException('无效的上传路径');
    }
    final baseName = segments.removeLast();

    var parentId = config.rootFolderId;
    for (final dirName in segments) {
      parentId = await _ensureFolder(
        accessToken,
        parentId: parentId,
        name: dirName,
      );
    }

    var finalName = baseName;
    for (var i = 1; i <= 50; i++) {
      final exists = await _findFile(
        accessToken,
        parentId: parentId,
        name: finalName,
      );
      if (exists == null) break;
      final dot = baseName.lastIndexOf('.');
      finalName = dot > 0
          ? '${baseName.substring(0, dot)}_$i${baseName.substring(dot)}'
          : '${baseName}_$i';
    }

    final fileId = await _uploadResumable(
      accessToken,
      parentId: parentId,
      fileName: finalName,
      mimeType: 'image/png',
      bytes: bytes,
    );

    return (
      fileId: fileId,
      fileName: finalName,
      updatedConfig: tok.updatedConfig,
    );
  }

  static String _assetDigest(Uint8List bytes) =>
      sha256.convert(bytes).toString();

  static String? _assetExtension(Uint8List bytes) {
    bool matches(int start, List<int> pattern) {
      if (bytes.length < start + pattern.length) return false;
      for (var i = 0; i < pattern.length; i++) {
        if (bytes[start + i] != pattern[i]) return false;
      }
      return true;
    }

    if (matches(0, const [137, 80, 78, 71, 13, 10, 26, 10])) return 'png';
    if (matches(0, const [255, 216, 255])) return 'jpg';
    if (matches(0, 'GIF87a'.codeUnits) || matches(0, 'GIF89a'.codeUnits)) {
      return 'gif';
    }
    if (matches(0, 'RIFF'.codeUnits) && matches(8, 'WEBP'.codeUnits)) {
      return 'webp';
    }
    return null;
  }

  /// A content-addressed original shared across stories. Keep the bytes out
  /// of both the v1 JSON snapshots and the generated-image gallery.
  Future<({String fileId, GoogleDriveConfig updatedConfig})> uploadStoryAsset({
    required GoogleDriveConfig config,
    required String sha256,
    required Uint8List bytes,
    required String extension,
  }) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    if (bytes.isEmpty || bytes.length > maxStoryAssetBytes) {
      throw const GoogleDriveException('故事插图为空或超过 32 MiB');
    }
    var ext = extension.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    if (ext == 'jpeg') ext = 'jpg';
    const types = {
      'jpg': 'image/jpeg',
      'png': 'image/png',
      'webp': 'image/webp',
      'gif': 'image/gif',
    };
    if (!types.containsKey(ext) || _assetExtension(bytes) != ext) {
      throw const GoogleDriveException('故事插图格式不受支持或与扩展名不符');
    }
    final hash = sha256.toLowerCase();
    if (hash != _assetDigest(bytes)) {
      throw const GoogleDriveException('故事插图校验失败');
    }
    final tok = await ensureValidToken(config);
    final scope = (config.accountEmail, config.rootFolderId);
    final parent = await _storyFolders.putIfAbsent(
      scope,
      () =>
          _ensureFolder(
            tok.accessToken,
            parentId: config.rootFolderId,
            name: _storyAssetsFolder,
          ).whenComplete(() {
            _storyFolders.remove(scope);
          }),
    );
    final key = (parent, hash);
    final id = await _storyUploads.putIfAbsent(
      key,
      () =>
          _uploadStoryOriginal(
            tok.accessToken,
            parent,
            hash,
            '$hash.$ext',
            types[ext]!,
            bytes,
          ).whenComplete(() {
            _storyUploads.remove(key);
          }),
    );
    if (!_storyFileId.hasMatch(id) || id == 'null') {
      throw const GoogleDriveException('未取得故事插图的 Drive 文件 ID');
    }
    return (fileId: id, updatedConfig: tok.updatedConfig);
  }

  Future<String> _uploadStoryOriginal(
    String token,
    String parent,
    String hash,
    String name,
    String mime,
    Uint8List bytes,
  ) async {
    final q =
        "'${_escapeQuery(parent)}' in parents and trashed = false "
        "and name = '$name' and mimeType = '$mime'";
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': q,
      'spaces': 'drive',
      'pageSize': '100',
      'fields': 'files(id,size,sha256Checksum)',
      'orderBy': 'createdTime asc',
    });
    final response = await _requestWithRetry(
      () => _client
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20)),
    );
    if (response.statusCode != 200) {
      throw GoogleDriveException(
        '查询 Drive 故事插图失败 (${response.statusCode})',
        statusCode: response.statusCode,
      );
    }
    final files =
        (jsonDecode(response.body) as Map)['files'] as List? ?? const [];
    for (final row in files.whereType<Map>()) {
      final id = row['id']?.toString() ?? '';
      if (!_storyFileId.hasMatch(id)) continue;
      final size = int.tryParse(row['size']?.toString() ?? '');
      if (size != null && size != bytes.length) continue;
      final checksum = row['sha256Checksum']?.toString().toLowerCase();
      if (checksum != null && checksum.isNotEmpty) {
        if (checksum == hash) return id;
        continue;
      }
      // A Drive checksum isn't always available. A file with the same name
      // alone is insufficient evidence to bind an existing original.
      if (_assetDigest(await _readStoryAsset(token, id)) == hash) return id;
    }
    return _uploadResumable(
      token,
      parentId: parent,
      fileName: name,
      mimeType: mime,
      bytes: bytes,
    );
  }

  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadStoryAsset({
    required GoogleDriveConfig config,
    required String fileId,
  }) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    if (!_storyFileId.hasMatch(fileId)) {
      throw const GoogleDriveException('无效的 Drive 故事插图 ID');
    }
    final tok = await ensureValidToken(config);
    final bytes = await _readStoryAsset(tok.accessToken, fileId);
    return (bytes: bytes, updatedConfig: tok.updatedConfig);
  }

  Future<Uint8List> _readStoryAsset(String token, String id) async {
    final response = await _streamWithRetry(
      () => http.Request(
        'GET',
        Uri.https('www.googleapis.com', '/drive/v3/files/$id', {
          'alt': 'media',
        }),
      )..headers['Authorization'] = 'Bearer $token',
      timeout: const Duration(seconds: 25),
    );
    const tooLarge = GoogleDriveException('故事插图超过 32 MiB');
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > maxStoryAssetBytes) {
      await response.stream.listen(null).cancel();
      if (response.statusCode != 200) {
        throw GoogleDriveException(
          '下载 Drive 故事插图失败 (${response.statusCode})',
          statusCode: response.statusCode,
        );
      }
      throw tooLarge;
    }
    final data = BytesBuilder(copy: false);
    final timer = Stopwatch()..start();
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 25),
    )) {
      if (data.length + chunk.length > maxStoryAssetBytes) throw tooLarge;
      if (timer.elapsed > const Duration(seconds: 90)) {
        throw const GoogleDriveException('下载 Drive 故事插图超时');
      }
      data.add(chunk);
    }
    final bytes = data.takeBytes();
    if (_assetExtension(bytes) == null) {
      throw const GoogleDriveException('无法识别 Drive 故事插图格式');
    }
    return bytes;
  }

  // Both names match the snapshot pattern used by older desktop clients.
  // Reserve the books namespace so a device can never name its main file
  // after another device's story file. New device IDs are UUIDs.
  static const _booksNamespace = 'books-v1-';
  static const _booksPrefix = 'nai-desktop-sync-$_booksNamespace';
  static const _snapshotLimit = 24 * 1024 * 1024;
  static const _metadata = {
    'kind',
    'source',
    'version',
    'exportedAt',
    'updatedAt',
  };
  // Keep all 5 _metadata keys in uploaded books files for backward
  // compatibility, while hashing only stable keys + stories to skip redundant
  // re-uploads when only volatile timestamps changed.
  static const _booksMetadata = {'kind', 'source', 'version'};

  static String? _booksContentDigest(Object? decoded) {
    if (decoded is! Map<String, dynamic> || decoded['stories'] is! List) {
      return null;
    }
    return sha256
        .convert(
          utf8.encode(
            jsonEncode({
              for (final key in _booksMetadata) key: ?decoded[key],
              'stories': decoded['stories'],
            }),
          ),
        )
        .toString();
  }

  // Two windows in one isolate can have separate service instances.
  static final _snapshotWrites = <(String, String)>{};
  static const _changedSnapshot = GoogleDriveException('云端设备快照已变更，请重新同步后再试');

  static String _mainName(String deviceId) {
    if (deviceId.startsWith(_booksNamespace) ||
        !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(deviceId)) {
      throw const GoogleDriveException('无法识别同步设备标识，已暂停同步');
    }
    return 'nai-desktop-sync-$deviceId.json';
  }

  static String _booksName(String deviceId) => '$_booksPrefix$deviceId.json';

  /// Discovers sync snapshots stored in the hidden `appDataFolder` space
  /// (`spaces: 'appDataFolder'`). A restored backup may have the same device ID
  /// as a newer snapshot; skip only bytes that this installation has already
  /// merged and persisted.
  Future<
    ({
      List<String> remotePayloads,
      String? fileId,
      GoogleDriveConfig updatedConfig,
    })
  >
  readSyncSnapshots({required GoogleDriveConfig config}) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;
    final deviceId = config.deviceId.isEmpty ? _uuid.v4() : config.deviceId;
    final myFileName = _mainName(deviceId);
    final myBooksName = _booksName(deviceId);

    final appDataFiles = await _discoverAppDataSyncFiles(accessToken);

    final mainFiles = appDataFiles.where((f) => f.name == myFileName);
    final booksFiles = appDataFiles.where((f) => f.name == myBooksName);
    if (mainFiles.length > 1 || booksFiles.length > 1) {
      throw const GoogleDriveException('存在同名设备快照，已暂停同步');
    }

    final mainId = mainFiles.firstOrNull?.id;
    final booksId = booksFiles.firstOrNull?.id;
    if (mainId != null && mainId == booksId) throw _changedSnapshot;
    var mainDigest = '';
    var booksDigest = '';
    final payloads = <String>{};
    var total = 0;
    for (final f in appDataFiles) {
      final bytes = await _readSnapshotBytes(accessToken, fileId: f.id);
      try {
        final raw = utf8.decode(bytes);
        _checkPeer(raw, books: f.name.startsWith(_booksPrefix));
        if (f.id == mainId) {
          mainDigest = sha256.convert(bytes).toString();
          if (mainDigest == config.ownConfigDigest &&
              _scopeCovers(config.ownConfigScope, config)) {
            continue;
          }
        } else if (f.id == booksId) {
          booksDigest = sha256.convert(bytes).toString();
          final contentDigest = _booksContentDigest(jsonDecode(raw));
          if (contentDigest != null) {
            _booksContentDigests[booksId!] = (
              rawDigest: booksDigest,
              contentDigest: contentDigest,
            );
          }
          if (booksDigest == config.ownBooksDigest) continue;
        }
        total += bytes.length;
        if (total > 64 * 1024 * 1024) {
          throw const GoogleDriveException('Drive 同步快照合计超过 64 MiB');
        }
        payloads.add(raw);
      } on FormatException {
        // Skipping an unreadable peer could bring back records it deleted.
        throw const GoogleDriveException('Drive 同步快照损坏，已暂停同步以保护现有数据');
      }
    }

    return (
      remotePayloads: payloads.toList(),
      fileId: mainId,
      updatedConfig: tok.updatedConfig.copyWith(
        deviceId: deviceId,
        configFileId: mainId ?? '',
        booksFileId: booksId ?? '',
        ownConfigDigest: mainDigest,
        ownBooksDigest: booksDigest,
      ),
    );
  }

  Future<Uint8List> _readSnapshotBytes(
    String accessToken, {
    required String fileId,
  }) async {
    if (!_storyFileId.hasMatch(fileId)) {
      throw const GoogleDriveException('无法识别 Drive 快照文件标识');
    }
    const timeout = Duration(seconds: 25);
    final resp = await _streamWithRetry(
      () => http.Request(
        'GET',
        Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {
          'alt': 'media',
        }),
      )..headers['Authorization'] = 'Bearer $accessToken',
      timeout: timeout,
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      await resp.stream.listen(null).cancel();
      throw GoogleDriveException(
        '无法读取 Drive 同步快照',
        statusCode: resp.statusCode,
      );
    }
    const tooLarge = GoogleDriveException('Drive 快照超过 24 MiB');
    if ((resp.contentLength ?? 0) > _snapshotLimit) {
      await resp.stream.listen(null).cancel();
      throw tooLarge;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in resp.stream.timeout(timeout)) {
      if (bytes.length + chunk.length > _snapshotLimit) throw tooLarge;
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  static void _checkPeer(String raw, {required bool books}) {
    final data = jsonDecode(raw);
    const arrays = {
      'presets',
      'items',
      'snippets',
      'stories',
      'events',
      'usageEvents',
      'storyEvents',
      'galleryCollections',
    };
    const sections = {
      ...arrays,
      'categories',
      'prefs',
      'settings',
      'deletedSnippetCategories',
      'snippetCategoryUpdatedAt',
      'galleryImageCollections',
      'galleryImageCollectionsUpdatedAt',
    };
    if (data is! Map<String, dynamic> || !data.keys.any(sections.contains)) {
      throw const FormatException();
    }
    if (books &&
        (data['stories'] is! List ||
            data.keys.any(
              (key) => key != 'stories' && !_metadata.contains(key),
            ))) {
      throw const FormatException();
    }
    void checkRows(Object? records, {bool categories = false}) {
      if (records is! List) throw const FormatException();
      for (final record in records) {
        if (record is! Map ||
            (record['deleted'] != null && record['deleted'] is! bool)) {
          throw const FormatException();
        }
        if (record['deleted'] != true) continue;
        final id = categories ? record['name'] ?? record['id'] : record['id'];
        if ((id ?? '').toString().trim().isEmpty) throw const FormatException();
      }
    }

    for (final key in arrays) {
      if (data.containsKey(key)) checkRows(data[key]);
    }
    if (data.containsKey('categories')) {
      checkRows(data['categories'], categories: true);
    }
    for (final prefs in [data, data['prefs'], data['settings']]) {
      if (prefs == null) continue;
      if (prefs is! Map) throw const FormatException();
      if (prefs.containsKey('snippetCategories')) {
        checkRows(prefs['snippetCategories'], categories: true);
      }
      if (prefs != data && prefs.containsKey('galleryCollections')) {
        checkRows(prefs['galleryCollections']);
      }
      final deleted = prefs['deletedSnippetCategories'];
      if (deleted != null &&
          (deleted is! Map ||
              deleted.entries.any(
                (entry) =>
                    entry.key.toString().trim().isEmpty ||
                    (int.tryParse(entry.value.toString()) ?? 0) <= 0,
              ))) {
        throw const FormatException();
      }
    }
  }

  // Deliberately outside both Chrome and desktop snapshot namespaces.
  static const privateFileName = 'nai-private-credentials-v1.json';

  Future<({String? payload, GoogleDriveConfig updatedConfig})>
  transferCredentials({
    required GoogleDriveConfig config,
    required bool Function() stillCurrent,
    String? encrypted,
    Future<void> Function(String existing)? verifyReplacement,
  }) async {
    if (!config.isConnected || !stillCurrent()) throw const VaultUnavailable();
    final auth = await ensureValidToken(config);
    if (!stillCurrent()) throw const VaultUnavailable();
    final id = await _findAppDataFile(
      auth.accessToken,
      name: privateFileName,
      requireUnique: true,
    );
    if (!stillCurrent()) throw const VaultUnavailable();
    String? previous;
    if (id != null) {
      if (!_storyFileId.hasMatch(id)) throw const VaultUnavailable();
      final res = await _streamWithRetry(
        () => http.Request(
          'GET',
          Uri.https('www.googleapis.com', '/drive/v3/files/$id', {
            'alt': 'media',
          }),
        )..headers['Authorization'] = 'Bearer ${auth.accessToken}',
        timeout: const Duration(seconds: 25),
      );
      if (res.statusCode != 200 ||
          (res.contentLength ?? 0) > CredentialVault.maxLength) {
        await res.stream.listen(null).cancel();
        throw const VaultUnavailable();
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in res.stream.timeout(
        const Duration(seconds: 25),
      )) {
        if (chunk.length + data.length > CredentialVault.maxLength) {
          throw const VaultUnavailable();
        }
        data.add(chunk);
      }
      previous = utf8.decode(data.takeBytes());
    }
    if (encrypted != null) {
      if (encrypted.length > CredentialVault.maxLength || !stillCurrent()) {
        throw const VaultUnavailable();
      }
      final obj = jsonDecode(encrypted) as Map<String, dynamic>;
      // Serialize only the encrypted envelope. Never send arbitrary JSON.
      if (obj['kind'] != CredentialVault.portable ||
          obj['box'] is! String ||
          obj['salt'] is! String) {
        throw const VaultUnavailable();
      }
      final bytes = utf8.encode(
        jsonEncode({
          'kind': CredentialVault.portable,
          'box': obj['box'],
          'salt': obj['salt'],
        }),
      );
      if (id == null) {
        await _uploadResumable(
          auth.accessToken,
          parentId: appDataFolder,
          fileName: privateFileName,
          mimeType: 'application/json',
          bytes: bytes,
          stillCurrent: stillCurrent,
          beforeCommit: () async {
            if (await _findAppDataFile(
                  auth.accessToken,
                  name: privateFileName,
                  requireUnique: true,
                ) !=
                null) {
              throw const VaultUnavailable();
            }
          },
        );
      } else {
        if (verifyReplacement == null || previous == null) {
          throw const VaultUnavailable();
        }
        await verifyReplacement(previous);
        if (!stillCurrent()) throw const VaultUnavailable();
        await _updateResumable(
          auth.accessToken,
          fileId: id,
          mimeType: 'application/json',
          bytes: bytes,
          stillCurrent: stillCurrent,
        );
      }
    }
    if (!stillCurrent()) throw const VaultUnavailable();
    return (payload: previous, updatedConfig: auth.updatedConfig);
  }

  Future<GoogleDriveConfig> writeSyncSnapshot({
    required GoogleDriveConfig config,
    required String? fileId,
    required String localPayloadJson,
    bool verifyRemote = true,
  }) async {
    if (!config.isConnected || config.deviceId.isEmpty) {
      throw const GoogleDriveException('尚未绑定云端目录');
    }
    final key = (appDataFolder, config.deviceId);
    if (!_snapshotWrites.add(key)) throw _changedSnapshot;
    try {
      return await _writeSyncSnapshot(
        config,
        fileId,
        localPayloadJson,
        verifyRemote: verifyRemote,
      );
    } finally {
      _snapshotWrites.remove(key);
    }
  }

  Future<GoogleDriveConfig> _writeSyncSnapshot(
    GoogleDriveConfig config,
    String? fileId,
    String localPayloadJson, {
    required bool verifyRemote,
  }) async {
    final mainName = _mainName(config.deviceId);
    final booksName = _booksName(config.deviceId);
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;
    var mainId = (fileId != null && fileId.isNotEmpty)
        ? fileId
        : (config.configFileId.isNotEmpty ? config.configFileId : null);
    var booksId = config.booksFileId.isNotEmpty ? config.booksFileId : null;

    // Verify by direct `fileId` GET whenever known to avoid unnecessary
    // `files.list` calls. Only fall back to listing `appDataFolder` when no
    // `fileId` is cached yet.
    Future<({String? id, Uint8List? bytes})> verify({
      required bool books,
    }) async {
      final knownId = books ? booksId : mainId;
      final expected = books ? config.ownBooksDigest : config.ownConfigDigest;
      if (knownId != null && knownId.isNotEmpty) {
        if (books && knownId == mainId) throw _changedSnapshot;
        if (expected.isEmpty) throw _changedSnapshot;
        final Uint8List bytes;
        try {
          bytes = await _readSnapshotBytes(accessToken, fileId: knownId);
        } on GoogleDriveException catch (e) {
          if (e.statusCode == 404) throw _changedSnapshot;
          rethrow;
        }
        if (sha256.convert(bytes).toString() != expected) {
          throw _changedSnapshot;
        }
        return (id: knownId, bytes: bytes);
      }
      final found = await _findAppDataFile(
        accessToken,
        name: books ? booksName : mainName,
        requireUnique: true,
      );
      if ((books ? found != null && found == mainId : found != mainId) ||
          (found == null) != expected.isEmpty) {
        throw _changedSnapshot;
      }
      if (found == null) return (id: null, bytes: null);
      final bytes = await _readSnapshotBytes(accessToken, fileId: found);
      if (sha256.convert(bytes).toString() != expected) throw _changedSnapshot;
      return (id: found, bytes: bytes);
    }

    final partial = config.syncConfig != config.syncStats;
    Uint8List? previous;
    if (verifyRemote) {
      final verified = await verify(books: false);
      mainId = verified.id;
      previous = verified.bytes;
    } else if (partial && mainId != null) {
      try {
        previous = await _readSnapshotBytes(accessToken, fileId: mainId);
      } on GoogleDriveException catch (e) {
        if (e.statusCode == 404) {
          mainId = await _findAppDataFile(
            accessToken,
            name: mainName,
            requireUnique: true,
          );
          if (mainId != null) {
            previous = await _readSnapshotBytes(accessToken, fileId: mainId);
          }
        } else {
          rethrow;
        }
      }
    } else if (partial) {
      mainId = await _findAppDataFile(
        accessToken,
        name: mainName,
        requireUnique: true,
      );
      if (mainId != null) {
        previous = await _readSnapshotBytes(accessToken, fileId: mainId);
      }
    }

    // A Drive update replaces the entire file, including disabled sections.
    var payload = localPayloadJson;
    if (partial) {
      try {
        payload = StorageService.buildPartialDriveSnapshot(
          localPayloadJson: localPayloadJson,
          previousPayloadJson: previous == null ? null : utf8.decode(previous),
          syncConfig: config.syncConfig,
        );
      } on FormatException {
        throw const GoogleDriveException('无法解析 Drive 快照，已停止写入以保留原有数据');
      }
    }
    // A stats-only sync must leave the existing book file alone. A legacy
    // combined file keeps its stories until configuration sync is enabled.
    Map<String, dynamic>? books;
    if (config.syncConfig) {
      try {
        final main = jsonDecode(payload);
        if (main is! Map<String, dynamic>) throw const FormatException();
        final stories = main.containsKey('stories')
            ? main.remove('stories')
            : const [];
        if (stories is! List) throw const FormatException();
        books = {
          for (final key in _metadata) key: ?main[key],
          'stories': stories,
        };
        payload = jsonEncode(main);
      } on FormatException {
        throw const GoogleDriveException('无法解析 Drive 快照，已停止写入以保留原有数据');
      }
    }
    final mainBytes = _snapshotBytes(payload);
    // A stats-only write leaves the books file unconfirmed so re-enabling
    // config sync later still pulls and merges it.
    var booksDigest = config.syncConfig ? config.ownBooksDigest : '';
    if (books != null) {
      final bytes = _snapshotBytes(jsonEncode(books));
      final nextBooksDigest = sha256.convert(bytes).toString();
      final nextContentDigest = _booksContentDigest(books);
      if (verifyRemote) {
        booksId = (await verify(books: true)).id;
      }
      final cachedBooks = booksId == null
          ? null
          : _booksContentDigests[booksId];
      final skipBooksUpload =
          !verifyRemote &&
          booksId != null &&
          booksDigest.isNotEmpty &&
          (nextBooksDigest == booksDigest ||
              (nextContentDigest != null &&
                  cachedBooks != null &&
                  cachedBooks.rawDigest == booksDigest &&
                  cachedBooks.contentDigest == nextContentDigest));
      // Upload the complete story set first, including deletion markers. If
      // it fails, the combined snapshot is still intact for the next retry.
      if (!skipBooksUpload &&
          (booksId != null || (books['stories'] as List).isNotEmpty)) {
        booksId = await _writeAppDataSnapshotFile(
          accessToken,
          booksName,
          booksId,
          bytes,
          allowRecreateOn404: !verifyRemote,
        );
        booksDigest = nextBooksDigest;
        if (nextContentDigest != null) {
          _booksContentDigests[booksId] = (
            rawDigest: booksDigest,
            contentDigest: nextContentDigest,
          );
        }
        if (verifyRemote) {
          // The first upload can take a minute. Do not overwrite changes that
          // arrived in the main file while the books were in flight.
          await verify(books: false);
        }
      } else if (booksId == null && (books['stories'] as List).isEmpty) {
        booksDigest = '';
      }
    }
    final savedMainId = await _writeAppDataSnapshotFile(
      accessToken,
      mainName,
      mainId,
      mainBytes,
      allowRecreateOn404: !verifyRemote,
    );

    return tok.updatedConfig.copyWith(
      lastSyncAtMs: DateTime.now().millisecondsSinceEpoch,
      configFileId: savedMainId,
      booksFileId: booksId ?? '',
      // Always track the exact digest we just wrote along with the scope it
      // covered so partial syncs skip our own snapshot while revisiting it if
      // the omitted section is later re-enabled.
      ownConfigDigest: sha256.convert(mainBytes).toString(),
      ownConfigScope: !partial ? '' : (config.syncConfig ? 'config' : 'stats'),
      ownBooksDigest: booksDigest,
    );
  }

  static bool _scopeCovers(String savedScope, GoogleDriveConfig config) {
    return switch (savedScope) {
      '' => true,
      'config' => !config.syncStats,
      'stats' => !config.syncConfig,
      _ => false,
    };
  }

  static Uint8List _snapshotBytes(String data) {
    final bytes = utf8.encode(data);
    if (bytes.length > _snapshotLimit) {
      throw const GoogleDriveException('Drive 快照超过 24 MiB');
    }
    return bytes;
  }

  Future<String> _writeAppDataSnapshotFile(
    String token,
    String name,
    String? id,
    Uint8List bytes, {
    required bool allowRecreateOn404,
  }) async {
    Future<String> create() => _uploadResumable(
      token,
      parentId: appDataFolder,
      fileName: name,
      mimeType: 'application/json',
      bytes: bytes,
      beforeCommit: () async {
        // Drive allows duplicate names. A second device may have created
        // this name while we were obtaining a resumable upload session.
        if (await _findAppDataFile(token, name: name, requireUnique: true) !=
            null) {
          throw _changedSnapshot;
        }
      },
    );

    if (id == null) return create();
    try {
      await _updateResumable(
        token,
        fileId: id,
        mimeType: 'application/json',
        bytes: bytes,
      );
      return id;
    } on GoogleDriveException catch (e) {
      if (!allowRecreateOn404 || e.statusCode != 404) rethrow;
      final existing = await _findAppDataFile(
        token,
        name: name,
        requireUnique: true,
      );
      if (existing == null) return create();
      await _updateResumable(
        token,
        fileId: existing,
        mimeType: 'application/json',
        bytes: bytes,
      );
      return existing;
    }
  }

  /// Walk the configured root in bounded batches. A caller-supplied [limit]
  /// applies to the newest files across the whole tree, never to a single batch.
  Future<({List<DriveCloudImage> images, GoogleDriveConfig updatedConfig})>
  listCloudImages({required GoogleDriveConfig config, int limit = -1}) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;

    // Capture a Changes API checkpoint before walking folders so concurrent
    // uploads/deletes during this scan are never missed on the next delta check.
    String? checkpoint;
    try {
      checkpoint = (await fetchChangesStartPageToken(config: tok.updatedConfig))
          .pageToken;
    } catch (_) {
      // Non-fatal: incremental check falls back to diff-merged full listing.
    }

    final root = config.rootFolderId;
    final folderPaths = <String, String>{root: ''};
    final queue = [root];
    final images = <DriveCloudImage>[];
    final seenFileIds = <String>{};
    var offset = 0;
    while (offset < queue.length) {
      final end = min(offset + 15, queue.length);
      final batch = queue.sublist(offset, end);
      offset = end;
      final children = await _listChildFolders(accessToken, batch);
      for (final child in children) {
        if (child.parentId == root && child.name == _storyAssetsFolder) {
          continue;
        }
        if (folderPaths.containsKey(child.id)) continue;
        final parent = folderPaths[child.parentId]!;
        folderPaths[child.id] = parent.isEmpty
            ? child.name
            : '$parent/${child.name}';
        queue.add(child.id);
      }

      await for (final rawFiles in _listChildPages(
        accessToken,
        batch,
        folders: false,
      )) {
        for (final item in rawFiles.whereType<Map>()) {
          final id = (item['id'] ?? '').toString();
          if (id.isEmpty || seenFileIds.contains(id)) continue;
          seenFileIds.add(id);

          final parents = (item['parents'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .toList();
          final folderPath = parents
              .map((pid) => folderPaths[pid])
              .whereType<String>()
              .firstWhere((p) => p.isNotEmpty, orElse: () => '根目录');
          final modStr = (item['modifiedTime'] ?? '').toString();
          final mod = DateTime.tryParse(modStr)?.toLocal() ?? DateTime.now();

          images.add(
            DriveCloudImage(
              id: id,
              name: (item['name'] ?? 'image.png').toString(),
              folderPath: folderPath,
              size: int.tryParse((item['size'] ?? '0').toString()) ?? 0,
              sha256Checksum: item['sha256Checksum']?.toString(),
              modifiedAt: mod,
              thumbnailLink: item['thumbnailLink']?.toString(),
              webViewLink: item['webViewLink']?.toString(),
            ),
          );
        }
      }
    }

    images.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    _lastFolderPathsById = Map<String, String>.unmodifiable(folderPaths);
    _lastChangesStartPageToken = checkpoint;
    return (
      images: limit < 0 ? images : images.take(limit).toList(),
      updatedConfig: tok.updatedConfig,
    );
  }

  /// Fetches the current Google Drive Changes API start page token so future
  /// background checks only query incremental file changes.
  Future<({String? pageToken, GoogleDriveConfig updatedConfig})>
  fetchChangesStartPageToken({required GoogleDriveConfig config}) async {
    if (!config.isConnected) {
      return (pageToken: null, updatedConfig: config);
    }
    final tok = await ensureValidToken(config);
    final resp = await _requestWithRetry(
      () => _client
          .get(
            Uri.https(
              'www.googleapis.com',
              '/drive/v3/changes/startPageToken',
              {'spaces': 'drive'},
            ),
            headers: {'Authorization': 'Bearer ${tok.accessToken}'},
          )
          .timeout(const Duration(seconds: 15)),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      return (pageToken: null, updatedConfig: tok.updatedConfig);
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final token = (data['startPageToken'] ?? '').toString().trim();
    return (
      pageToken: token.isEmpty ? null : token,
      updatedConfig: tok.updatedConfig,
    );
  }

  /// Lists incremental changes on Google Drive since [pageToken] via the
  /// official Drive Changes API.
  Future<
    ({
      String newStartPageToken,
      List<DriveFileChange> changes,
      GoogleDriveConfig updatedConfig,
    })
  >
  listDriveChanges({
    required GoogleDriveConfig config,
    required String pageToken,
  }) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;
    final changes = <DriveFileChange>[];
    final seenTokens = <String>{};
    var cursor = pageToken;
    while (seenTokens.add(cursor)) {
      final uri = Uri.https('www.googleapis.com', '/drive/v3/changes', {
        'pageToken': cursor,
        'includeRemoved': 'true',
        'spaces': 'drive',
        'pageSize': '100',
        'fields': 'nextPageToken,newStartPageToken,changes(fileId,removed,file(id,name,mimeType,size,sha256Checksum,modifiedTime,parents,trashed,thumbnailLink,webViewLink))',
      });
      final resp = await _requestWithRetry(
        () => _client
            .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
            .timeout(const Duration(seconds: 20)),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw GoogleDriveException(
          '检测 Google Drive 变更失败 (${resp.statusCode})',
          statusCode: resp.statusCode,
        );
      }
      final data =
          jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final rawChanges = (data['changes'] as List<dynamic>?) ?? const [];
      for (final item in rawChanges.whereType<Map>()) {
        final fileId = (item['fileId'] ?? '').toString().trim();
        if (fileId.isEmpty) continue;
        final removed = item['removed'] == true;
        final fileMap = item['file'] as Map?;
        final trashed = fileMap?['trashed'] == true;
        final modStr = (fileMap?['modifiedTime'] ?? '').toString();
        final parents = (fileMap?['parents'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();
        changes.add(
          DriveFileChange(
            fileId: fileId,
            removed: removed,
            trashed: trashed,
            mimeType: (fileMap?['mimeType'] ?? '').toString(),
            name: (fileMap?['name'] ?? '').toString(),
            size: int.tryParse((fileMap?['size'] ?? '0').toString()) ?? 0,
            sha256Checksum: fileMap?['sha256Checksum']?.toString(),
            modifiedAt: DateTime.tryParse(modStr)?.toLocal(),
            parents: parents,
            thumbnailLink: fileMap?['thumbnailLink']?.toString(),
            webViewLink: fileMap?['webViewLink']?.toString(),
          ),
        );
      }
      final nextToken = data['nextPageToken']?.toString();
      if (nextToken != null && nextToken.isNotEmpty) {
        cursor = nextToken;
        continue;
      }
      final nextStart = data['newStartPageToken']?.toString();
      if (nextStart == null || nextStart.isEmpty) break;
      return (
        newStartPageToken: nextStart,
        changes: changes,
        updatedConfig: tok.updatedConfig,
      );
    }
    // Do not apply a partial change set or repeatedly revisit the same pages.
    throw const GoogleDriveException('Drive 变更分页不完整，需要重新扫描');
  }

  /// Fetches thumbnail bytes (`=s640`) for caching so unchanged Drive images
  /// never re-download across refreshes or tab switches. Automatically refreshes
  /// an expired signed `thumbnailLink` once when [fileId] is provided.
  Future<
    ({
      Uint8List? bytes,
      String? refreshedThumbnailLink,
      GoogleDriveConfig updatedConfig,
    })
  >
  fetchThumbnailBytes({
    required GoogleDriveConfig config,
    required String thumbnailLink,
    String? fileId,
  }) async {
    if (!config.isConnected || thumbnailLink.trim().isEmpty) {
      return (bytes: null, refreshedThumbnailLink: null, updatedConfig: config);
    }
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;

    Future<Uint8List?> downloadUrl(String rawLink) async {
      final hiRes = rawLink.replaceFirst(RegExp(r'=s\d+$'), '=s640');
      final resp = await _client
          .get(
            Uri.parse(hiRes),
            headers: {'Authorization': 'Bearer $accessToken'},
          )
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode >= 200 &&
          resp.statusCode < 300 &&
          resp.bodyBytes.isNotEmpty) {
        return resp.bodyBytes;
      }
      return null;
    }

    final firstTry = await downloadUrl(thumbnailLink);
    if (firstTry != null) {
      return (
        bytes: firstTry,
        refreshedThumbnailLink: null,
        updatedConfig: tok.updatedConfig,
      );
    }

    // Expired temporary thumbnailLink: fetch fresh link for this single file.
    if (fileId != null && fileId.isNotEmpty) {
      final metaResp = await _client
          .get(
            Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {
              'fields': 'thumbnailLink',
            }),
            headers: {'Authorization': 'Bearer $accessToken'},
          )
          .timeout(const Duration(seconds: 15));
      if (metaResp.statusCode >= 200 && metaResp.statusCode < 300) {
        final meta = jsonDecode(metaResp.body) as Map<String, dynamic>;
        final freshLink = (meta['thumbnailLink'] ?? '').toString().trim();
        if (freshLink.isNotEmpty && freshLink != thumbnailLink) {
          final secondTry = await downloadUrl(freshLink);
          if (secondTry != null) {
            return (
              bytes: secondTry,
              refreshedThumbnailLink: freshLink,
              updatedConfig: tok.updatedConfig,
            );
          }
        }
      }
    }

    return (
      bytes: null,
      refreshedThumbnailLink: null,
      updatedConfig: tok.updatedConfig,
    );
  }

  /// Downloads raw file bytes from Google Drive (e.g. original PNG with metadata).
  Future<({Uint8List bytes, GoogleDriveConfig updatedConfig})>
  downloadFileBytes({
    required GoogleDriveConfig config,
    required String fileId,
  }) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    final resp = await _requestWithRetry(
      () => _client
          .get(
            Uri.parse('$_apiBase/drive/v3/files/$fileId?alt=media'),
            headers: {'Authorization': 'Bearer ${tok.accessToken}'},
          )
          .timeout(const Duration(seconds: 45)),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '下载 Google Drive 文件失败 (${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }
    return (bytes: resp.bodyBytes, updatedConfig: tok.updatedConfig);
  }

  /// Moves a file to Google Drive Trash (default, recoverable) or permanently
  /// deletes it when [permanent] is true.
  Future<GoogleDriveConfig> deleteFile({
    required GoogleDriveConfig config,
    required String fileId,
    bool permanent = false,
  }) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    if (permanent) {
      final resp = await _requestWithRetry(
        () => _client
            .delete(
              Uri.parse('$_apiBase/drive/v3/files/$fileId'),
              headers: {'Authorization': 'Bearer ${tok.accessToken}'},
            )
            .timeout(const Duration(seconds: 25)),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw GoogleDriveException(
          '永久删除 Google Drive 文件失败 (${resp.statusCode})：${_extractErr(resp.body)}',
          statusCode: resp.statusCode,
        );
      }
    } else {
      await _trashFile(tok.accessToken, fileId);
    }
    return tok.updatedConfig;
  }

  Future<({String displayName, String email})> _fetchAboutUser(
    String token,
  ) async {
    final resp = await _requestWithRetry(
      () => _client
          .get(
            Uri.parse(
              '$_apiBase/drive/v3/about?fields=user(displayName,emailAddress)',
            ),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 20)),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '获取 Google Drive 账号信息失败 (${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final user = (data['user'] as Map<String, dynamic>?) ?? const {};
    return (
      displayName: (user['displayName'] ?? 'Google Drive').toString(),
      email: (user['emailAddress'] ?? '').toString(),
    );
  }

  Future<List<String>> _findAllNamedFolders(
    String token, {
    required String parentId,
    required String name,
  }) async {
    final q =
        "'${_escapeQuery(parentId)}' in parents and trashed = false "
        "and name = '${_escapeQuery(name)}' and mimeType = '$_folderMime'";
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': q,
      'spaces': 'drive',
      'fields': 'files(id,createdTime)',
      'orderBy': 'createdTime asc',
      'pageSize': '20',
    });
    final resp = await _client
        .get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '查询 Drive 账号目录失败',
        statusCode: resp.statusCode,
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return ((data['files'] as List<dynamic>?) ?? const [])
        .whereType<Map>()
        .map((e) => (e['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toList();
  }

  static final RegExp _legacyAccountFolderPattern = RegExp(r'^[a-f0-9]{12}$');

  static List<String> _parseRootFolderParts(String rootFolderName) {
    final parts = rootFolderName
        .replaceAll(r'\', '/')
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    // Strip trailing legacy 12-hex account folder if user previously entered it.
    if (parts.length > 1 && _legacyAccountFolderPattern.hasMatch(parts.last)) {
      parts.removeLast();
    }
    if (parts.isEmpty) parts.add('NovelAI');
    if (parts.any((s) => s == '.' || s == '..')) {
      throw const GoogleDriveException('云端根目录名不能包含 . 或 ..');
    }
    return parts;
  }

  Future<bool> _folderHasAnyChild(String token, String folderId) async {
    final q = "'${_escapeQuery(folderId)}' in parents and trashed = false";
    final seenTokens = <String>{};
    String? cursor;
    do {
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q': q,
        'spaces': 'drive',
        'fields': 'nextPageToken,incompleteSearch,files(id)',
        'pageSize': '1',
        'pageToken': ?cursor,
      });
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        throw GoogleDriveException(
          '无法确认 Drive 目录是否为空',
          statusCode: resp.statusCode,
        );
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final files = data['files'];
      cursor = data['nextPageToken'] as String?;
      if (data['incompleteSearch'] == true ||
          files is! List ||
          (cursor != null && cursor.isNotEmpty && !seenTokens.add(cursor))) {
        throw const GoogleDriveException('Drive 目录列表不完整，无法确认目录是否为空');
      }
      if (files.isNotEmpty) return true;
    } while (cursor != null && cursor.isNotEmpty);
    return false;
  }

  /// Resolves or creates the configured root folder (e.g. `NovelAI/`) directly
  /// under Google Drive root — without appending any per-account subfolder.
  Future<GoogleDriveConfig> bindRootFolder(GoogleDriveConfig config) async {
    final parts = _parseRootFolderParts(config.rootFolderName);
    final tok = await ensureValidToken(config);
    final token = tok.accessToken;
    var parents = ['root'];
    for (final name in parts) {
      final matches = <String>[];
      for (final parent in parents) {
        matches.addAll(
          await _findAllNamedFolders(token, parentId: parent, name: name),
        );
      }
      if (matches.isEmpty) {
        matches.add(
          await _ensureFolder(token, parentId: parents.first, name: name),
        );
      }
      parents = matches;
    }
    String id;
    if (parents.length == 1) {
      id = parents.single;
    } else if (config.rootFolderId.isNotEmpty &&
        parents.contains(config.rootFolderId)) {
      id = config.rootFolderId;
    } else {
      // If duplicate `NovelAI` folders exist, prefer the first populated one;
      // the remaining duplicate(s) can be merged via Cloud Migration.
      String? populated;
      for (final candidate in parents) {
        if (await _folderHasAnyChild(token, candidate)) {
          populated = candidate;
          break;
        }
      }
      id = populated ?? parents.first;
    }
    return tok.updatedConfig.copyWith(
      rootFolderName: parts.join('/'),
      rootFolderId: id,
      owner: '',
      lastSyncAtMs: id == config.rootFolderId ? config.lastSyncAtMs : 0,
      syncBaseline: id == config.rootFolderId ? config.syncBaseline : const {},
      ownConfigDigest: id == config.rootFolderId ? config.ownConfigDigest : '',
      ownConfigScope: id == config.rootFolderId ? config.ownConfigScope : '',
      ownBooksDigest: id == config.rootFolderId ? config.ownBooksDigest : '',
      configFileId: id == config.rootFolderId ? config.configFileId : '',
      booksFileId: id == config.rootFolderId ? config.booksFileId : '',
      lastSyncedContentHash: id == config.rootFolderId
          ? config.lastSyncedContentHash
          : '',
      lastSyncedUpdatedAtMs: id == config.rootFolderId
          ? config.lastSyncedUpdatedAtMs
          : 0,
      resolvedConflictHash: id == config.rootFolderId
          ? config.resolvedConflictHash
          : '',
    );
  }

  /// Scans for legacy 12-char hex account subfolders under `NovelAI/` and any
  /// duplicate `NovelAI` folders at Drive root that can be consolidated.
  Future<({List<DriveLegacyFolder> folders, GoogleDriveConfig updatedConfig})>
  scanLegacyFolders({required GoogleDriveConfig config}) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    final token = tok.accessToken;
    final found = <DriveLegacyFolder>[];

    // 1. Legacy 12-hex account subfolders directly inside `rootFolderId`.
    final children = await _listChildFolders(token, [config.rootFolderId]);
    for (final child in children) {
      if (!_legacyAccountFolderPattern.hasMatch(child.name)) continue;
      final items = await _listDirectChildren(token, child.id);
      found.add(
        DriveLegacyFolder(
          id: child.id,
          name: child.name,
          isDuplicateRoot: false,
          itemCount: items.length,
        ),
      );
    }

    // 2. Duplicate root folders with the same top-level name (e.g. from older
    //    `drive.file` runs alongside Chrome's `NovelAI` folder).
    final parts = _parseRootFolderParts(config.rootFolderName);
    if (parts.length == 1) {
      final roots = await _findAllNamedFolders(
        token,
        parentId: 'root',
        name: parts.first,
      );
      for (final rid in roots) {
        if (rid == config.rootFolderId) continue;
        final items = await _listDirectChildren(token, rid);
        found.add(
          DriveLegacyFolder(
            id: rid,
            name: '${parts.first} (重复目录)',
            isDuplicateRoot: true,
            itemCount: items.length,
          ),
        );
      }
    }

    return (folders: found, updatedConfig: tok.updatedConfig);
  }

  /// Moves all files and subfolders from legacy 12-hex account folders (and any
  /// duplicate `NovelAI` root folders) directly into `config.rootFolderId`
  /// using server-side Drive moves (no re-uploading, no overwrites). Empty
  /// source folders are moved to Drive Trash only after verifying zero items
  /// remain inside.
  Future<DriveMigrationResult> migrateLegacyFolders({
    required GoogleDriveConfig config,
  }) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final scanned = await scanLegacyFolders(config: config);
    final token = scanned.updatedConfig.accessToken;
    final myFiles = {
      if (config.deviceId.isNotEmpty) ...[
        _mainName(config.deviceId),
        _booksName(config.deviceId),
      ],
    };

    var migratedFolders = 0;
    var movedFiles = 0;
    var movedFolders = 0;
    var mergedFolders = 0;
    var trashedEmpty = 0;

    Future<void> mergeInto({
      required String sourceFolderId,
      required String targetFolderId,
      required String sourceTag,
    }) async {
      final sourceItems = await _listDirectChildren(token, sourceFolderId);
      if (sourceItems.isEmpty) return;
      final targetItems = await _listDirectChildren(token, targetFolderId);
      final targetFoldersByName = <String, String>{};
      final targetFilesByName = <String, ({String id, DateTime modifiedAt})>{};
      for (final t in targetItems) {
        if (t.isFolder) {
          targetFoldersByName.putIfAbsent(t.name, () => t.id);
        } else {
          targetFilesByName.putIfAbsent(
            t.name,
            () => (id: t.id, modifiedAt: t.modifiedAt),
          );
        }
      }

      for (final item in sourceItems) {
        if (item.isFolder) {
          // If a duplicate root itself contains a legacy 12-hex folder, flatten
          // its contents directly into the target root too.
          if (targetFolderId == config.rootFolderId &&
              _legacyAccountFolderPattern.hasMatch(item.name)) {
            await mergeInto(
              sourceFolderId: item.id,
              targetFolderId: targetFolderId,
              sourceTag: item.name,
            );
            if (!await _folderHasAnyChild(token, item.id)) {
              await _trashFile(token, item.id);
              trashedEmpty++;
            }
            continue;
          }

          final existingTargetFolder = targetFoldersByName[item.name];
          if (existingTargetFolder == null) {
            await _moveItem(
              token,
              fileId: item.id,
              oldParentId: sourceFolderId,
              newParentId: targetFolderId,
            );
            targetFoldersByName[item.name] = item.id;
            movedFolders++;
          } else {
            await mergeInto(
              sourceFolderId: item.id,
              targetFolderId: existingTargetFolder,
              sourceTag: sourceTag,
            );
            mergedFolders++;
            if (!await _folderHasAnyChild(token, item.id)) {
              await _trashFile(token, item.id);
              trashedEmpty++;
            }
          }
          continue;
        }

        // File item: check name collision in target folder.
        final existing = targetFilesByName[item.name];
        if (existing == null) {
          await _moveItem(
            token,
            fileId: item.id,
            oldParentId: sourceFolderId,
            newParentId: targetFolderId,
          );
          targetFilesByName[item.name] = (
            id: item.id,
            modifiedAt: item.modifiedAt,
          );
          movedFiles++;
          continue;
        }

        // Duplicate snapshot of THIS exact desktop device: keep the newer one
        // and trash the older duplicate so sync won't see two files with the
        // same deviceId.
        if (targetFolderId == config.rootFolderId &&
            myFiles.contains(item.name)) {
          if (item.modifiedAt.isAfter(existing.modifiedAt)) {
            await _trashFile(token, existing.id);
            await _moveItem(
              token,
              fileId: item.id,
              oldParentId: sourceFolderId,
              newParentId: targetFolderId,
            );
            targetFilesByName[item.name] = (
              id: item.id,
              modifiedAt: item.modifiedAt,
            );
            movedFiles++;
          } else {
            await _trashFile(token, item.id);
          }
          continue;
        }

        // Regular file or peer snapshot with name collision: pick a unique name
        // before moving so nothing is ever overwritten.
        final safeName = _pickNonCollidingName(
          item.name,
          targetFilesByName.keys.toSet(),
          tag: sourceTag,
        );
        await _moveItem(
          token,
          fileId: item.id,
          oldParentId: sourceFolderId,
          newParentId: targetFolderId,
          newName: safeName,
        );
        targetFilesByName[safeName] = (
          id: item.id,
          modifiedAt: item.modifiedAt,
        );
        movedFiles++;
      }
    }

    for (final legacy in scanned.folders) {
      await mergeInto(
        sourceFolderId: legacy.id,
        targetFolderId: config.rootFolderId,
        sourceTag: legacy.isDuplicateRoot ? 'dup' : legacy.name,
      );
      migratedFolders++;
      if (!await _folderHasAnyChild(token, legacy.id)) {
        await _trashFile(token, legacy.id);
        trashedEmpty++;
      }
    }

    return DriveMigrationResult(
      migratedFolders: migratedFolders,
      movedFiles: movedFiles,
      movedFolders: movedFolders,
      mergedFolders: mergedFolders,
      trashedEmptyFolders: trashedEmpty,
      updatedConfig: scanned.updatedConfig,
    );
  }

  static String _pickNonCollidingName(
    String fileName,
    Set<String> existingNames, {
    required String tag,
  }) {
    final dot = fileName.lastIndexOf('.');
    final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    final ext = dot > 0 ? fileName.substring(dot) : '';
    final cleanTag = tag.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    if (cleanTag.isNotEmpty) {
      final tagged = '${stem}_$cleanTag$ext';
      if (!existingNames.contains(tagged)) return tagged;
    }
    for (var i = 1; i <= 200; i++) {
      final candidate = '${stem}_$i$ext';
      if (!existingNames.contains(candidate)) return candidate;
    }
    return '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext';
  }

  Future<List<({String id, String name, bool isFolder, DateTime modifiedAt})>>
  _listDirectChildren(String token, String parentId) async {
    final items =
        <({String id, String name, bool isFolder, DateTime modifiedAt})>[];
    String? cursor;
    final seenTokens = <String>{};
    do {
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q': "'${_escapeQuery(parentId)}' in parents and trashed = false",
        'spaces': 'drive',
        'fields': 'nextPageToken,incompleteSearch,files(id,name,mimeType,modifiedTime)',
        'pageSize': '100',
        'pageToken': ?cursor,
      });
      final resp = await _requestWithRetry(
        () => _client
            .get(uri, headers: {'Authorization': 'Bearer $token'})
            .timeout(const Duration(seconds: 25)),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw GoogleDriveException(
          '列出 Drive 目录内容失败 (${resp.statusCode})',
          statusCode: resp.statusCode,
        );
      }
      final data =
          jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      if (data['incompleteSearch'] == true || data['files'] is! List) {
        throw const GoogleDriveException('Drive 目录列表不完整，请稍后再试');
      }
      for (final f in (data['files'] as List).whereType<Map>()) {
        final id = (f['id'] ?? '').toString();
        final name = (f['name'] ?? '').toString();
        if (id.isEmpty || name.isEmpty) continue;
        final isFolder = f['mimeType'] == _folderMime;
        final mod =
            DateTime.tryParse((f['modifiedTime'] ?? '').toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0);
        items.add((id: id, name: name, isFolder: isFolder, modifiedAt: mod));
      }
      cursor = data['nextPageToken'] as String?;
      if (cursor != null && cursor.isNotEmpty && !seenTokens.add(cursor)) {
        break;
      }
    } while (cursor != null && cursor.isNotEmpty);
    return items;
  }

  Future<void> _moveItem(
    String token, {
    required String fileId,
    required String oldParentId,
    required String newParentId,
    String? newName,
  }) async {
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {
      'addParents': newParentId,
      'removeParents': oldParentId,
      'fields': 'id,parents',
    });
    final resp = await _requestWithRetry(
      () => _client
          .patch(
            uri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json; charset=UTF-8',
            },
            body: jsonEncode({'name': ?newName}),
          )
          .timeout(const Duration(seconds: 25)),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '移动 Drive 文件失败 (${resp.statusCode})：${_extractErr(resp.body)}',
        statusCode: resp.statusCode,
      );
    }
  }

  Future<void> _trashFile(String token, String fileId) async {
    final resp = await _requestWithRetry(
      () => _client
          .patch(
            Uri.parse('$_apiBase/drive/v3/files/$fileId'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json; charset=UTF-8',
            },
            body: jsonEncode({'trashed': true}),
          )
          .timeout(const Duration(seconds: 20)),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '清理空旧目录失败 (${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }
  }

  Stream<List<dynamic>> _listChildPages(
    String token,
    List<String> parentIds, {
    required bool folders,
  }) async* {
    final parents = parentIds
        .map((id) => "'${_escapeQuery(id)}' in parents")
        .join(' or ');
    final filter = folders
        ? "mimeType = '$_folderMime'"
        : "(mimeType = 'image/png' or mimeType = 'image/webp' or mimeType = 'image/jpeg')";
    final fields = folders
        ? 'id,name,parents'
        : 'id,name,size,sha256Checksum,modifiedTime,parents,thumbnailLink,webViewLink';
    final seenTokens = <String>{};
    String? cursor;
    do {
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q': '($parents) and trashed = false and $filter',
        'spaces': 'drive',
        'fields': 'nextPageToken,incompleteSearch,files($fields)',
        'pageSize': '100',
        'pageToken': ?cursor,
      });
      final resp = await _requestWithRetry(
        () => _client
            .get(uri, headers: {'Authorization': 'Bearer $token'})
            .timeout(const Duration(seconds: 25)),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw GoogleDriveException(
          '读取 Google Drive ${folders ? '子目录' : '云端图片'}失败 (${resp.statusCode})',
          statusCode: resp.statusCode,
        );
      }
      final data =
          jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      cursor = data['nextPageToken'] as String?;
      if (data['incompleteSearch'] == true ||
          (cursor != null && cursor.isNotEmpty && !seenTokens.add(cursor))) {
        throw const GoogleDriveException('Drive 文件列表不完整，请稍后重试');
      }
      yield (data['files'] as List<dynamic>?) ?? const [];
    } while (cursor != null && cursor.isNotEmpty);
  }

  Future<List<({String id, String name, String parentId})>> _listChildFolders(
    String token,
    List<String> parentIds,
  ) async {
    final result = <({String id, String name, String parentId})>[];
    final seen = <String>{};
    await for (final page in _listChildPages(token, parentIds, folders: true)) {
      for (final folder in page.whereType<Map>()) {
        final id = (folder['id'] ?? '').toString();
        if (id.isEmpty || !seen.add(id)) continue;
        final parentId = parentIds.length == 1
            ? parentIds.single
            : (folder['parents'] as List? ?? const [])
                  .whereType<String>()
                  .where(parentIds.contains)
                  .firstOrNull;
        if (parentId == null) {
          throw const GoogleDriveException('Drive 子目录缺少父目录信息，请重新扫描');
        }
        result.add((
          id: id,
          name: (folder['name'] ?? '').toString(),
          parentId: parentId,
        ));
      }
    }
    return result;
  }

  Future<String?> _findFile(
    String token, {
    required String parentId,
    required String name,
    bool isFolder = false,
    bool requireUnique = false,
  }) async {
    final q =
        "'${_escapeQuery(parentId)}' in parents and trashed = false "
        "and name = '${_escapeQuery(name)}'"
        "${isFolder ? " and mimeType = '$_folderMime'" : ''}";
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': q,
      'spaces': 'drive',
      'fields': requireUnique
          ? 'nextPageToken,incompleteSearch,files(id)'
          : 'files(id)',
      'pageSize': requireUnique ? '2' : '1',
    });
    final resp = await _client
        .get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '查询 Google Drive 文件失败 (${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final files = (data['files'] as List<dynamic>?) ?? const [];
    const ambiguous = GoogleDriveException('无法唯一确定设备快照，已暂停同步');
    if (requireUnique &&
        (data['incompleteSearch'] == true ||
            data['files'] == null ||
            data['nextPageToken'] != null ||
            files.length > 1)) {
      throw ambiguous;
    }
    if (files.isEmpty) return null;
    final id = (files.first as Map)['id']?.toString();
    if (requireUnique && !_storyFileId.hasMatch(id ?? '')) throw ambiguous;
    return id;
  }

  Future<String> _ensureFolder(
    String token, {
    required String parentId,
    required String name,
  }) async {
    final key = (parentId, name);
    final pending = _inFlightFolders[key];
    if (pending != null) return pending;

    Future<String> createOrFind() async {
      final existing = await _findFile(
        token,
        parentId: parentId,
        name: name,
        isFolder: true,
      );
      if (existing != null) return existing;

      final resp = await _requestWithRetry(
        () => _client
            .post(
              Uri.parse('$_apiBase/drive/v3/files?fields=id'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json; charset=UTF-8',
              },
              body: jsonEncode({
                'name': name,
                'parents': [parentId],
                'mimeType': _folderMime,
              }),
            )
            .timeout(const Duration(seconds: 20)),
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw GoogleDriveException(
          '创建 Google Drive 目录「$name」失败 (${resp.statusCode})',
          statusCode: resp.statusCode,
        );
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return data['id'].toString();
    }

    final future = createOrFind();
    _inFlightFolders[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightFolders[key], future)) {
        _inFlightFolders.remove(key);
      }
    }
  }

  Future<String?> _findAppDataFile(
    String token, {
    required String name,
    bool requireUnique = false,
  }) async {
    final q =
        "'$appDataFolder' in parents and trashed = false "
        "and name = '${_escapeQuery(name)}'";
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': q,
      'spaces': appDataFolder,
      'fields': requireUnique
          ? 'nextPageToken,incompleteSearch,files(id)'
          : 'files(id)',
      'pageSize': requireUnique ? '2' : '1',
    });
    final resp = await _requestWithRetry(
      () => _client
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20)),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '查询 appDataFolder 文件失败 (${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final files = (data['files'] as List<dynamic>?) ?? const [];
    const ambiguous = GoogleDriveException('无法唯一确定设备快照，已暂停同步');
    if (requireUnique &&
        (data['incompleteSearch'] == true ||
            data['files'] == null ||
            data['nextPageToken'] != null ||
            files.length > 1)) {
      throw ambiguous;
    }
    if (files.isEmpty) return null;
    final id = (files.first as Map)['id']?.toString();
    if (requireUnique && !_storyFileId.hasMatch(id ?? '')) throw ambiguous;
    return id;
  }

  Future<List<({String id, String name})>> _discoverAppDataSyncFiles(
    String token,
  ) async {
    final files = <({String id, String name})>[];
    String? cursor;
    final seenTokens = <String>{};
    do {
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q':
            "'$appDataFolder' in parents and trashed = false and (name contains 'nai-desktop-sync-' or name contains 'nai-sync-v1-')",
        'spaces': appDataFolder,
        'orderBy': 'modifiedTime desc',
        'fields': 'nextPageToken,incompleteSearch,files(id,name,size)',
        'pageSize': '100',
        'pageToken': ?cursor,
      });
      final resp = await _requestWithRetry(
        () => _client
            .get(uri, headers: {'Authorization': 'Bearer $token'})
            .timeout(const Duration(seconds: 20)),
      );
      if (resp.statusCode != 200) {
        throw GoogleDriveException(
          '无法列出 appDataFolder 同步快照',
          statusCode: resp.statusCode,
        );
      }
      final data =
          jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final rows = data['files'];
      if (data['incompleteSearch'] == true || rows is! List) {
        throw const GoogleDriveException('Drive 列表不完整，请稍后再试');
      }
      for (final f in rows) {
        if (f is! Map ||
            f['name'] is! String ||
            f['id'] is! String ||
            !_storyFileId.hasMatch(f['id'])) {
          throw const GoogleDriveException('无法识别 Drive 快照文件，已暂停同步');
        }
        final name = f['name'] as String;
        if (!RegExp(r'^nai-(desktop-sync|sync-v1)-[a-zA-Z0-9_-]+\.json$')
            .hasMatch(name)) {
          continue;
        }
        if ((int.tryParse(f['size'].toString()) ?? 0) > _snapshotLimit) {
          throw const GoogleDriveException('Drive 快照超过 24 MiB');
        }
        files.add((id: f['id'] as String, name: name));
      }
      cursor = data['nextPageToken'] as String?;
      if (cursor != null && cursor.isNotEmpty && !seenTokens.add(cursor)) {
        break;
      }
    } while (cursor != null && cursor.isNotEmpty);
    return files;
  }

  Future<String> _uploadResumable(
    String token, {
    required String parentId,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
    bool Function()? stillCurrent,
    Future<void> Function()? beforeCommit,
  }) async {
    final initResp = await _requestWithRetry(
      () => _client
          .post(
            Uri.parse(
              '$_apiBase/upload/drive/v3/files?uploadType=resumable&fields=id',
            ),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json; charset=UTF-8',
              'X-Upload-Content-Type': mimeType,
              'X-Upload-Content-Length': bytes.length.toString(),
            },
            body: jsonEncode({
              'name': fileName,
              'parents': [parentId],
              'mimeType': mimeType,
            }),
          )
          .timeout(const Duration(seconds: 25)),
    );

    if (initResp.statusCode < 200 || initResp.statusCode >= 300) {
      throw GoogleDriveException(
        '发起 Google Drive 上传失败 (${initResp.statusCode})：${_extractErr(initResp.body)}',
        statusCode: initResp.statusCode,
      );
    }
    final uploadUrl = initResp.headers['location'];
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw const GoogleDriveException('Drive 未返回上传地址');
    }

    if (beforeCommit != null) await beforeCommit();
    if (stillCurrent?.call() == false) throw const VaultUnavailable();
    final putResp = await _requestWithRetry(
      () => _client
          .put(
            Uri.parse(uploadUrl),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': mimeType,
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 60)),
    );

    if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
      throw GoogleDriveException(
        '写入 Google Drive 文件失败 (${putResp.statusCode})',
        statusCode: putResp.statusCode,
      );
    }
    final data = jsonDecode(putResp.body) as Map<String, dynamic>;
    return data['id'].toString();
  }

  Future<void> _updateResumable(
    String token, {
    required String fileId,
    required String mimeType,
    required Uint8List bytes,
    bool Function()? stillCurrent,
  }) async {
    final initResp = await _requestWithRetry(
      () => _client
          .patch(
            Uri.parse(
              '$_apiBase/upload/drive/v3/files/$fileId?uploadType=resumable&fields=id',
            ),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json; charset=UTF-8',
              'X-Upload-Content-Type': mimeType,
              'X-Upload-Content-Length': bytes.length.toString(),
            },
            body: '{}',
          )
          .timeout(const Duration(seconds: 25)),
    );

    if (initResp.statusCode < 200 || initResp.statusCode >= 300) {
      throw GoogleDriveException(
        '更新 Google Drive 同步文件失败 (${initResp.statusCode})',
        statusCode: initResp.statusCode,
      );
    }
    final uploadUrl = initResp.headers['location'];
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw const GoogleDriveException('Drive 未返回更新地址');
    }

    if (stillCurrent?.call() == false) throw const VaultUnavailable();
    final putResp = await _requestWithRetry(
      () => _client
          .put(
            Uri.parse(uploadUrl),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': mimeType,
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 45)),
    );

    if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
      throw GoogleDriveException(
        '写入 Google Drive 同步数据失败 (${putResp.statusCode})',
        statusCode: putResp.statusCode,
      );
    }
  }

  static String _extractErr(String body) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map) {
        final msg =
            parsed['error_description'] ??
            (parsed['error'] is Map
                ? parsed['error']['message']
                : parsed['error']);
        if (msg != null) return msg.toString();
      }
    } catch (_) {}
    return body.trim();
  }

  static String _resultHtml(bool ok, String msg) {
    final color = ok ? '#4ade80' : '#f87171';
    return '''<!doctype html><html><head><meta charset="utf-8"><title>NovelAI Desktop</title>
<style>body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#0e1017;color:#eef0f8;display:flex;align-items:center;justify-content:center;height:100vh;margin:0}
.box{background:#151823;border:1px solid #262b3d;border-radius:16px;padding:32px 36px;max-width:440px;text-align:center}
.dot{width:12px;height:12px;border-radius:50%;background:$color;display:inline-block;margin-right:8px}
h2{margin:0 0 10px;font-size:18px}p{color:#9aa1ba;font-size:14px;line-height:1.6;margin:0}</style></head>
<body><div class="box"><h2><span class="dot"></span>NovelAI Desktop</h2><p>$msg</p></div></body></html>''';
  }
}
