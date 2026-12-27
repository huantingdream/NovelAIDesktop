import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../models/drive_models.dart';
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
  GoogleDriveService({http.Client? client}) : _client = client ?? http.Client();

  /// Full Drive scope so the Desktop app can read & merge existing folders,
  /// `nai-sync-v1-*.json` snapshots, and generated PNG images created earlier
  /// by `novelai-chrome-assistant` (even under a different OAuth Client ID).
  static const String driveScope = 'https://www.googleapis.com/auth/drive';
  static const String _apiBase = 'https://www.googleapis.com';
  static const String _folderMime = 'application/vnd.google-apps.folder';
  static const Uuid _uuid = Uuid();

  final http.Client _client;
  static const _storyAssetsFolder = 'StoryAssets';
  static const maxStoryAssetBytes = 32 * 1024 * 1024;
  static final _storyFileId = RegExp(r'^[a-zA-Z0-9_-]{1,512}$');
  final _storyFolders = <(String, String), Future<String>>{};
  final _storyUploads = <(String, String), Future<String>>{};
  Completer<String>? _pendingAuthCompleter;
  Map<String, String> _lastFolderPathsById = const {};
  String? _lastChangesStartPageToken;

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
    final clientId = current.clientId.trim();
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
        if (current.clientSecret.trim().isNotEmpty)
          'client_secret': current.clientSecret.trim(),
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
      // A Drive grant allows browsing. Never infer permission to publish this
      // computer's library to a different account from the OAuth grant alone.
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
  /// with `refresh_token` when expired.
  Future<({String accessToken, GoogleDriveConfig updatedConfig})>
  ensureValidToken(GoogleDriveConfig config) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (config.accessToken.isNotEmpty && config.tokenExpiresAtMs > now) {
      return (accessToken: config.accessToken, updatedConfig: config);
    }
    if (config.refreshToken.isEmpty || config.clientId.trim().isEmpty) {
      throw const GoogleDriveException('Google Drive 登录已过期，请在设置中重新连接');
    }

    final body = <String, String>{
      'client_id': config.clientId.trim(),
      'refresh_token': config.refreshToken,
      'grant_type': 'refresh_token',
      if (config.clientSecret.trim().isNotEmpty)
        'client_secret': config.clientSecret.trim(),
    };
    final resp = await _client
        .post(
          Uri.parse('https://oauth2.googleapis.com/token'),
          headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
          body: body,
        )
        .timeout(const Duration(seconds: 20));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '刷新 Google Drive 授权失败 (${resp.statusCode})，请重新连接',
        statusCode: resp.statusCode,
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final nextToken = (data['access_token'] ?? '').toString().trim();
    final scope = (data['scope'] ?? config.grantedScope).toString().trim();
    final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 3600;
    if (nextToken.isEmpty) {
      throw const GoogleDriveException('刷新 Google Token 返回空值');
    }

    final updated = config.copyWith(
      accessToken: nextToken,
      grantedScope: scope,
      tokenExpiresAtMs:
          DateTime.now().millisecondsSinceEpoch + (expiresIn - 60) * 1000,
    );
    return (accessToken: nextToken, updatedConfig: updated);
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
    final response = await _client
        .get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 20));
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
    final request = http.Request(
      'GET',
      Uri.https('www.googleapis.com', '/drive/v3/files/$id', {'alt': 'media'}),
    )..headers['Authorization'] = 'Bearer $token';
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 25));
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

  /// Discovers sync snapshots inside `config.rootFolderId` (`NovelAI/`) and
  /// any unmigrated legacy 12-hex subfolders. This device's own snapshot is not
  /// treated as a competing peer.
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
    final myFileName = 'nai-desktop-sync-$deviceId.json';

    final rootFiles = await _discoverSyncFiles(
      accessToken,
      config.rootFolderId,
    );
    final legacyChildren = (await _listChildFolders(accessToken, [
      config.rootFolderId,
    ])).where((f) => _legacyAccountFolderPattern.hasMatch(f.name)).toList();

    final legacyFiles = <({String id, String name})>[];
    for (final child in legacyChildren) {
      legacyFiles.addAll(await _discoverSyncFiles(accessToken, child.id));
    }

    final payloads = <String>[];
    String? myFileId;
    var total = 0;

    for (final f in rootFiles) {
      if (f.name == myFileName) {
        if (myFileId != null) {
          throw const GoogleDriveException('存在同名设备快照，已暂停同步');
        }
        myFileId = f.id;
        continue;
      }
      final raw = await _downloadSyncPayload(
        accessToken,
        fileId: f.id,
        accumulatedBytes: total,
        onBytes: (n) => total += n,
      );
      if (raw != null) payloads.add(raw);
    }

    // Read-only fallback for unmigrated legacy 12-hex folders so Chrome
    // snapshots remain readable even before running Cloud Migration.
    for (final f in legacyFiles) {
      if (f.name == myFileName) continue;
      final raw = await _downloadSyncPayload(
        accessToken,
        fileId: f.id,
        accumulatedBytes: total,
        onBytes: (n) => total += n,
      );
      if (raw != null) payloads.add(raw);
    }

    return (
      remotePayloads: payloads,
      fileId: myFileId,
      updatedConfig: tok.updatedConfig.copyWith(deviceId: deviceId),
    );
  }

  Future<Uint8List> _readSnapshotBytes(
    String accessToken, {
    required String fileId,
  }) async {
    final resp = await _client
        .get(
          Uri.parse('$_apiBase/drive/v3/files/$fileId?alt=media'),
          headers: {'Authorization': 'Bearer $accessToken'},
        )
        .timeout(const Duration(seconds: 25));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '无法读取 Drive 同步快照',
        statusCode: resp.statusCode,
      );
    }
    if (resp.bodyBytes.length > 24 * 1024 * 1024) {
      throw const GoogleDriveException('Drive 快照超过 24 MiB');
    }
    return resp.bodyBytes;
  }

  Future<String?> _downloadSyncPayload(
    String accessToken, {
    required String fileId,
    required int accumulatedBytes,
    required void Function(int added) onBytes,
  }) async {
    final bytes = await _readSnapshotBytes(accessToken, fileId: fileId);
    if (accumulatedBytes + bytes.length > 64 * 1024 * 1024) {
      throw const GoogleDriveException('Drive 同步快照合计超过 64 MiB');
    }
    onBytes(bytes.length);
    final raw = utf8.decode(bytes);
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return raw;
    } catch (_) {
      return null;
    }
  }

  Future<GoogleDriveConfig> writeSyncSnapshot({
    required GoogleDriveConfig config,
    required String? fileId,
    required String localPayloadJson,
  }) async {
    if (!config.isConnected || config.deviceId.isEmpty) {
      throw const GoogleDriveException('尚未绑定云端目录');
    }
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;
    // A Drive update replaces the entire file. Read this device's own copy
    // only for a partial sync, never as a peer in the conflict resolver.
    var payload = localPayloadJson;
    if (config.syncConfig != config.syncStats) {
      final previous = fileId == null
          ? null
          : await _readSnapshotBytes(accessToken, fileId: fileId);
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
    final uploadBytes = Uint8List.fromList(utf8.encode(payload));
    if (uploadBytes.length > 24 * 1024 * 1024) {
      throw const GoogleDriveException('Drive 快照超过 24 MiB');
    }
    if (fileId != null) {
      await _updateResumable(
        accessToken,
        fileId: fileId,
        mimeType: 'application/json',
        bytes: uploadBytes,
      );
    } else {
      await _uploadResumable(
        accessToken,
        parentId: config.rootFolderId,
        fileName: 'nai-desktop-sync-${config.deviceId}.json',
        mimeType: 'application/json',
        bytes: uploadBytes,
      );
    }

    return tok.updatedConfig.copyWith(
      lastSyncAtMs: DateTime.now().millisecondsSinceEpoch,
    );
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
    final resp = await _client
        .get(
          Uri.https('www.googleapis.com', '/drive/v3/changes/startPageToken', {
            'spaces': 'drive',
          }),
          headers: {'Authorization': 'Bearer ${tok.accessToken}'},
        )
        .timeout(const Duration(seconds: 15));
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
        'fields': 'nextPageToken,newStartPageToken,changes(fileId,removed,file(id,name,mimeType,size,modifiedTime,parents,trashed,thumbnailLink,webViewLink))',
      });
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
          .timeout(const Duration(seconds: 20));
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
    final resp = await _client
        .get(
          Uri.parse('$_apiBase/drive/v3/files/$fileId?alt=media'),
          headers: {'Authorization': 'Bearer ${tok.accessToken}'},
        )
        .timeout(const Duration(seconds: 45));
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
      final resp = await _client
          .delete(
            Uri.parse('$_apiBase/drive/v3/files/$fileId'),
            headers: {'Authorization': 'Bearer ${tok.accessToken}'},
          )
          .timeout(const Duration(seconds: 25));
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
    final resp = await _client
        .get(
          Uri.parse(
            '$_apiBase/drive/v3/about?fields=user(displayName,emailAddress)',
          ),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 20));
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
    final myFileName = config.deviceId.isNotEmpty
        ? 'nai-desktop-sync-${config.deviceId}.json'
        : '';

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
        if (myFileName.isNotEmpty &&
            targetFolderId == config.rootFolderId &&
            item.name == myFileName) {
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
    do {
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q': "'${_escapeQuery(parentId)}' in parents and trashed = false",
        'spaces': 'drive',
        'fields': 'nextPageToken,files(id,name,mimeType,modifiedTime)',
        'pageSize': '100',
        'pageToken': ?cursor,
      });
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 25));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw GoogleDriveException(
          '列出 Drive 目录内容失败 (${resp.statusCode})',
          statusCode: resp.statusCode,
        );
      }
      final data =
          jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      for (final f in (data['files'] as List? ?? const []).whereType<Map>()) {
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
    final resp = await _client
        .patch(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json; charset=UTF-8',
          },
          body: jsonEncode({'name': ?newName}),
        )
        .timeout(const Duration(seconds: 25));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '移动 Drive 文件失败 (${resp.statusCode})：${_extractErr(resp.body)}',
        statusCode: resp.statusCode,
      );
    }
  }

  Future<void> _trashFile(String token, String fileId) async {
    final resp = await _client
        .patch(
          Uri.parse('$_apiBase/drive/v3/files/$fileId'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json; charset=UTF-8',
          },
          body: jsonEncode({'trashed': true}),
        )
        .timeout(const Duration(seconds: 20));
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
        : 'id,name,size,modifiedTime,parents,thumbnailLink,webViewLink';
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
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 25));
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
  }) async {
    final q =
        "'${_escapeQuery(parentId)}' in parents and trashed = false "
        "and name = '${_escapeQuery(name)}'"
        "${isFolder ? " and mimeType = '$_folderMime'" : ''}";
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': q,
      'spaces': 'drive',
      'fields': 'files(id)',
      'pageSize': '1',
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
    if (files.isEmpty) return null;
    return (files.first as Map)['id']?.toString();
  }

  Future<String> _ensureFolder(
    String token, {
    required String parentId,
    required String name,
  }) async {
    final existing = await _findFile(
      token,
      parentId: parentId,
      name: name,
      isFolder: true,
    );
    if (existing != null) return existing;

    final resp = await _client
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
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw GoogleDriveException(
        '创建 Google Drive 目录「$name」失败 (${resp.statusCode})',
        statusCode: resp.statusCode,
      );
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return data['id'].toString();
  }

  Future<List<({String id, String name})>> _discoverSyncFiles(
    String token,
    String parent,
  ) async {
    final files = <({String id, String name})>[];
    String? cursor;
    do {
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q':
            "'${_escapeQuery(parent)}' in parents and trashed = false and (name contains 'nai-desktop-sync-' or name contains 'nai-sync-v1-')",
        'spaces': 'drive',
        'orderBy': 'modifiedTime desc',
        'fields': 'nextPageToken,incompleteSearch,files(id,name,size)',
        'pageSize': '100',
        'pageToken': ?cursor,
      });
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        throw GoogleDriveException(
          '无法列出 Drive 同步快照',
          statusCode: resp.statusCode,
        );
      }
      final data =
          jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      if (data['incompleteSearch'] == true) {
        throw const GoogleDriveException('Drive 列表不完整，请稍后再试');
      }
      for (final f in (data['files'] as List? ?? const []).whereType<Map>()) {
        final name = f['name'].toString();
        if (!RegExp(r'^nai-(desktop-sync|sync-v1)-[a-zA-Z0-9_-]+\.json$')
            .hasMatch(name)) {
          continue;
        }
        if ((int.tryParse(f['size'].toString()) ?? 0) > 24 * 1024 * 1024) {
          throw const GoogleDriveException('Drive 快照超过 24 MiB');
        }
        files.add((id: f['id'] as String, name: name));
      }
      cursor = data['nextPageToken'] as String?;
    } while (cursor != null && cursor.isNotEmpty);
    return files;
  }

  Future<String> _uploadResumable(
    String token, {
    required String parentId,
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    final initResp = await _client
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
        .timeout(const Duration(seconds: 25));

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

    final putResp = await _client
        .put(
          Uri.parse(uploadUrl),
          headers: {'Authorization': 'Bearer $token', 'Content-Type': mimeType},
          body: bytes,
        )
        .timeout(const Duration(seconds: 60));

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
  }) async {
    final initResp = await _client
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
        .timeout(const Duration(seconds: 25));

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

    final putResp = await _client
        .put(
          Uri.parse(uploadUrl),
          headers: {'Authorization': 'Bearer $token', 'Content-Type': mimeType},
          body: bytes,
        )
        .timeout(const Duration(seconds: 45));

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
