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
    GoogleDriveConfig current,
  ) async {
    final clientId = current.clientId.trim();
    if (clientId.isEmpty) {
      throw const GoogleDriveException(
        '请先填写 Google OAuth 客户端 ID（*.apps.googleusercontent.com）',
      );
    }

    final verifier = _randomUrlSafe(48);
    final challenge = _pkceChallenge(verifier);
    final state = _randomUrlSafe(24);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}/oauth2';
    final codeCompleter = Completer<String>();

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

      await PlatformOpener.openUrl(authUri.toString());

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
      final folderName = current.rootFolderName.trim().isEmpty
          ? 'NovelAI'
          : current.rootFolderName.trim();

      // Prefer an existing folder that already contains Chrome extension data
      // or files instead of creating an empty duplicate.
      final rootFolderId = await _resolveBestRootFolder(
        accessToken,
        folderName: folderName,
      );

      return current.copyWith(
        accessToken: accessToken,
        refreshToken: refreshToken.isNotEmpty
            ? refreshToken
            : current.refreshToken,
        tokenExpiresAtMs:
            DateTime.now().millisecondsSinceEpoch + (expiresIn - 60) * 1000,
        grantedScope: grantedScope,
        accountName: user.displayName,
        accountEmail: user.email,
        rootFolderId: rootFolderId,
        rootFolderName: folderName,
        deviceId: current.deviceId.isEmpty ? _uuid.v4() : current.deviceId,
        uploadImages: true,
        syncConfig: true,
        syncStats: true,
      );
    } finally {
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

  /// Discovers ALL sync snapshots across:
  /// 1) `rootFolderName` root folder(s) (`NovelAI/`)
  /// 2) Chrome Assistant's nested account subfolder(s) (`NovelAI/<owner12>/`)
  /// 3) Global Drive fallback for `nai-sync-v1-*.json` / `nai-desktop-sync-*.json`
  /// Downloads all remote snapshots and uploads/updates this device's snapshot.
  Future<({List<String> remotePayloads, GoogleDriveConfig updatedConfig})>
  exchangeSyncSnapshots({
    required GoogleDriveConfig config,
    required String localPayloadJson,
  }) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;
    final deviceId = config.deviceId.isEmpty ? _uuid.v4() : config.deviceId;
    final myFileName = 'nai-desktop-sync-$deviceId.json';

    final files = await _discoverAllSyncFiles(
      accessToken,
      rootFolderId: config.rootFolderId,
      rootFolderName: config.rootFolderName,
    );
    final payloads = <String>[];
    String? myFileId;

    for (final f in files) {
      if (f.name == myFileName) {
        myFileId = f.id;
      }
      final resp = await _client
          .get(
            Uri.parse('$_apiBase/drive/v3/files/${f.id}?alt=media'),
            headers: {'Authorization': 'Bearer $accessToken'},
          )
          .timeout(const Duration(seconds: 25));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        payloads.add(utf8.decode(resp.bodyBytes));
      }
    }

    final uploadBytes = Uint8List.fromList(utf8.encode(localPayloadJson));
    if (myFileId != null) {
      await _updateResumable(
        accessToken,
        fileId: myFileId,
        mimeType: 'application/json',
        bytes: uploadBytes,
      );
    } else {
      await _uploadResumable(
        accessToken,
        parentId: config.rootFolderId,
        fileName: myFileName,
        mimeType: 'application/json',
        bytes: uploadBytes,
      );
    }

    final updated = tok.updatedConfig.copyWith(
      deviceId: deviceId,
      lastSyncAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    return (remotePayloads: payloads, updatedConfig: updated);
  }

  /// Recursively lists generated images stored inside the Google Drive
  /// `NovelAI` folder hierarchy (including Chrome extension's `NovelAI/<owner12>/...`
  /// subfolders and Desktop's `{date}/{preset}/` subfolders).
  Future<({List<DriveCloudImage> images, GoogleDriveConfig updatedConfig})>
  listCloudImages({required GoogleDriveConfig config, int limit = 240}) async {
    if (!config.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final tok = await ensureValidToken(config);
    final accessToken = tok.accessToken;

    final folderName = config.rootFolderName.trim().isEmpty
        ? 'NovelAI'
        : config.rootFolderName.trim();
    final rootIds = <String>{
      config.rootFolderId,
      ...(await _findAllNamedFolders(
        accessToken,
        parentId: 'root',
        name: folderName,
      )),
    };

    // BFS folder traversal (up to 4 levels deep: NovelAI -> owner12 -> date -> preset)
    final folderPaths = <String, String>{};
    final queue = <({String id, String path, int depth})>[];
    for (final rid in rootIds) {
      folderPaths[rid] = '';
      queue.add((id: rid, path: '', depth: 0));
    }

    final visited = <String>{...rootIds};
    var scannedFolders = 0;
    while (queue.isNotEmpty && scannedFolders < 140) {
      final cur = queue.removeAt(0);
      scannedFolders++;
      if (cur.depth >= 4) continue;

      final children = await _listChildFolders(accessToken, cur.id);
      for (final ch in children) {
        if (visited.contains(ch.id)) continue;
        visited.add(ch.id);
        final nextPath = cur.path.isEmpty ? ch.name : '${cur.path}/${ch.name}';
        folderPaths[ch.id] = nextPath;
        queue.add((id: ch.id, path: nextPath, depth: cur.depth + 1));
      }
    }

    // Batch-query images whose parent is in our collected folder tree
    final allFolderIds = visited.toList();
    final images = <DriveCloudImage>[];
    final seenFileIds = <String>{};

    for (var offset = 0; offset < allFolderIds.length; offset += 15) {
      if (images.length >= limit) break;
      final batch = allFolderIds.skip(offset).take(15).toList();
      final parentClauses = batch
          .map((id) => "'${_escapeQuery(id)}' in parents")
          .join(' or ');
      final q =
          '($parentClauses) and trashed = false '
          "and (mimeType = 'image/png' or mimeType = 'image/webp' or mimeType = 'image/jpeg')";

      String? pageToken;
      for (var page = 0; page < 4 && images.length < limit; page++) {
        final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
          'q': q,
          'spaces': 'drive',
          'orderBy': 'modifiedTime desc',
          'fields': 'nextPageToken,files(id,name,size,modifiedTime,parents,thumbnailLink,webViewLink)',
          'pageSize': '100',
          'pageToken': ?pageToken,
        });
        final resp = await _client
            .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
            .timeout(const Duration(seconds: 25));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw GoogleDriveException(
            '读取 Google Drive 云端图片失败 (${resp.statusCode})',
            statusCode: resp.statusCode,
          );
        }
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final rawFiles = (data['files'] as List<dynamic>?) ?? const [];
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
        pageToken = data['nextPageToken']?.toString();
        if (pageToken == null || pageToken.isEmpty) break;
      }
    }

    images.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return (
      images: images.take(limit).toList(),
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
      return const [];
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return ((data['files'] as List<dynamic>?) ?? const [])
        .whereType<Map>()
        .map((e) => (e['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toList();
  }

  Future<String> _resolveBestRootFolder(
    String token, {
    required String folderName,
  }) async {
    final existingIds = await _findAllNamedFolders(
      token,
      parentId: 'root',
      name: folderName,
    );
    if (existingIds.isEmpty) {
      return _ensureFolder(token, parentId: 'root', name: folderName);
    }
    if (existingIds.length == 1) {
      return existingIds.first;
    }
    // If duplicate folders exist (e.g. one from Chrome extension + one from earlier
    // `drive.file` run), pick the folder that actually contains child folders/files.
    for (final id in existingIds) {
      final children = await _listChildFolders(token, id);
      if (children.isNotEmpty) return id;
    }
    return existingIds.first;
  }

  Future<List<({String id, String name})>> _listChildFolders(
    String token,
    String parentId,
  ) async {
    final q =
        "'${_escapeQuery(parentId)}' in parents and trashed = false "
        "and mimeType = '$_folderMime'";
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': q,
      'spaces': 'drive',
      'fields': 'files(id,name)',
      'pageSize': '100',
    });
    final resp = await _client
        .get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      return const [];
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    return ((data['files'] as List<dynamic>?) ?? const [])
        .whereType<Map>()
        .map(
          (f) => (
            id: (f['id'] ?? '').toString(),
            name: (f['name'] ?? '').toString(),
          ),
        )
        .where((f) => f.id.isNotEmpty)
        .toList();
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

  /// Discovers both `nai-sync-v1-*.json` (Chrome Assistant, stored inside
  /// `NovelAI/<owner12>/`) and `nai-desktop-sync-*.json` across the entire
  /// Drive root + nested NovelAI subfolders.
  Future<List<({String id, String name})>> _discoverAllSyncFiles(
    String token, {
    required String rootFolderId,
    required String rootFolderName,
  }) async {
    final byId = <String, ({String id, String name})>{};

    // 1. Direct global query for any non-trashed NovelAI sync JSONs accessible
    //    to this token — immediately catches `NovelAI/<owner12>/nai-sync-v1-*.json`!
    const globalQ =
        "trashed = false and (name contains 'nai-sync-v1-' or name contains 'nai-desktop-sync-')";
    final globalUri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': globalQ,
      'spaces': 'drive',
      'fields': 'files(id,name,mimeType)',
      'pageSize': '100',
    });
    final globalResp = await _client
        .get(globalUri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 20));
    if (globalResp.statusCode >= 200 && globalResp.statusCode < 300) {
      final data = jsonDecode(globalResp.body) as Map<String, dynamic>;
      for (final f
          in ((data['files'] as List<dynamic>?) ?? const []).whereType<Map>()) {
        final name = (f['name'] ?? '').toString();
        final id = (f['id'] ?? '').toString();
        if (id.isNotEmpty && name.endsWith('.json')) {
          byId[id] = (id: id, name: name);
        }
      }
    }

    // 2. Also explicitly check `rootFolderId` & its immediate child folders
    //    in case Drive search indexing is delayed for freshly created files.
    final foldersToCheck = <String>{
      rootFolderId,
      ...(await _findAllNamedFolders(
        token,
        parentId: 'root',
        name: rootFolderName.trim().isEmpty ? 'NovelAI' : rootFolderName.trim(),
      )),
    };
    final childFolders = <String>[];
    for (final fid in foldersToCheck) {
      final kids = await _listChildFolders(token, fid);
      childFolders.addAll(kids.map((k) => k.id));
    }
    foldersToCheck.addAll(childFolders);

    for (final fid in foldersToCheck) {
      final q =
          "'${_escapeQuery(fid)}' in parents and trashed = false "
          "and (name contains 'nai-desktop-sync-' or name contains 'nai-sync-v1-')";
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q': q,
        'spaces': 'drive',
        'fields': 'files(id,name)',
        'pageSize': '50',
      });
      final resp = await _client
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        for (final f
            in ((data['files'] as List<dynamic>?) ?? const [])
                .whereType<Map>()) {
          final name = (f['name'] ?? '').toString();
          final id = (f['id'] ?? '').toString();
          if (id.isNotEmpty && name.endsWith('.json')) {
            byId[id] = (id: id, name: name);
          }
        }
      }
    }

    return byId.values.toList();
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
