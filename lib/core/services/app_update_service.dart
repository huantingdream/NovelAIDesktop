import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants/app_constants.dart';
import 'platform_opener.dart';

class AppUpdate {
  const AppUpdate._(
    this.version,
    this.name,
    this.size,
    this.digest,
    this.sparkleSize,
  );
  final String version;
  final String name;
  final int size;
  final String digest;

  /// Only set for a macOS release with a matching signed-feed asset and ZIP.
  /// Sparkle checks the actual signatures with the embedded public key.
  final int? sparkleSize;

  static const repository = 'huantingdream/NovelAIDesktop';
  static const releases = 'https://github.com/$repository/releases';
  static const iosAsset = 'NovelAI-Studio-iOS-unsigned.ipa';
  static const _limit = 256 * 1024 * 1024;
  static final _version = RegExp(r'^v(\d+)\.(\d+)\.(\d+)$');
  Uri get url => Uri.parse('$releases/download/v$version/$name');
  bool get isAndroidApk => name.toLowerCase().endsWith('.apk');

  static String? _newerVersion(Map<String, dynamic> release, String current) {
    if (release['draft'] != false || release['prerelease'] != false) {
      return null;
    }
    final tag = release['tag_name'] as String;
    final target = _version.firstMatch(tag);
    if (target == null) return null;
    final installed = _version.firstMatch('v$current')!;
    for (var i = 1; i <= 3; i++) {
      final diff = int.parse(target[i]!) - int.parse(installed[i]!);
      if (diff > 0) break;
      if (diff < 0 || i == 3) return null;
    }
    return tag.substring(1);
  }

  static AppUpdate? parse(
    Map<String, dynamic> release, {
    required bool macOS,
    bool android = false,
    bool iOS = false,
    String current = AppConstants.appVersion,
  }) {
    final version = _newerVersion(release, current);
    if (version == null) return null;
    final file = iOS
        ? iosAsset
        : android
        ? 'NovelAI-Studio-Android.apk'
        : (macOS
              ? 'NovelAI-Desktop-macOS.pkg'
              : 'NovelAI-Desktop-Windows-Setup.exe');
    final rawAssets = release['assets'];
    if (rawAssets is! List) {
      throw const FormatException('Missing release assets');
    }
    ({int size, String digest}) metadata(String name) {
      final asset = rawAssets.whereType<Map<String, dynamic>>().singleWhere(
        (a) => a['name'] == name && a['state'] == 'uploaded',
      );
      final digest = asset['digest'] as String;
      final size = asset['size'] as int;
      if (!RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest) ||
          size <= 0 ||
          size > _limit) {
        throw const FormatException('Invalid release metadata');
      }
      if (asset['browser_download_url'] !=
          '$releases/download/v$version/$name') {
        throw const FormatException('Unexpected release URL');
      }
      return (size: size, digest: digest.substring(7));
    }

    final installer = metadata(file);
    int? sparkleSize;
    if (file.endsWith('.pkg') &&
        rawAssets.whereType<Map>().any((a) => a['name'] == 'appcast.xml')) {
      metadata('appcast.xml');
      sparkleSize = metadata('NovelAI-Desktop-macOS.zip').size;
    }
    return AppUpdate._(
      version,
      file,
      installer.size,
      installer.digest,
      sparkleSize,
    );
  }

  static Future<Map<String, dynamic>> _fetchLatest(http.Client client) async {
    final response = await client
        .get(
          Uri.https('api.github.com', '/repos/$repository/releases/latest'),
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'NovelAI-Desktop/${AppConstants.appVersion}',
          },
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw HttpException('Release check failed (${response.statusCode})');
    }
    final release =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    // An unusable response must not be reported as "up to date".
    if (release['draft'] != false ||
        release['prerelease'] != false ||
        !_version.hasMatch(release['tag_name'] as String)) {
      throw const FormatException('Invalid stable release');
    }
    return release;
  }

  /// Checks whether a newer stable release exists without requiring a platform
  /// installer asset (used by iOS and as a fallback when an asset is absent).
  static Future<String?> checkVersion({required http.Client client}) async =>
      _newerVersion(await _fetchLatest(client), AppConstants.appVersion);

  static Future<AppUpdate?> check({
    required http.Client client,
    required bool macOS,
    bool android = false,
  }) async => parse(await _fetchLatest(client), macOS: macOS, android: android);

  /// Fetches the latest release once, returning both the newer version tag
  /// (if any) and the verified platform installer [AppUpdate] when available.
  static Future<({String? version, AppUpdate? update})> checkWithFallback({
    required http.Client client,
    required bool macOS,
    bool android = false,
    bool iOS = false,
  }) async {
    final release = await _fetchLatest(client);
    final version = _newerVersion(release, AppConstants.appVersion);
    if (version == null) return (version: null, update: null);
    try {
      final update = parse(release, macOS: macOS, android: android, iOS: iOS);
      return (version: version, update: update);
    } catch (_) {
      return (version: version, update: null);
    }
  }

  Future<({Directory dir, bool persistent})> _resolveDownloadDir({
    Directory? targetDir,
  }) async {
    if (targetDir != null) {
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      return (dir: targetDir, persistent: true);
    }
    if (isAndroidApk) {
      try {
        final cacheRoot = await getTemporaryDirectory();
        final updatesDir = Directory(p.join(cacheRoot.path, 'updates'));
        if (!await updatesDir.exists()) {
          await updatesDir.create(recursive: true);
        }
        return (dir: updatesDir, persistent: true);
      } catch (_) {
        // Fallback for headless tests without path_provider.
      }
    }
    return (
      dir: await Directory.systemTemp.createTemp('novelai-update-'),
      persistent: false,
    );
  }

  Future<bool> verifyFile(File file) async {
    if (!await file.exists()) return false;
    final len = await file.length();
    if (len != size) return false;
    final actual = (await sha256.bind(file.openRead()).first).toString();
    return actual == digest;
  }

  Future<File> download(
    http.Client client, {
    void Function(int received, int total)? onProgress,
    Directory? targetDir,
  }) async {
    final resolved = await _resolveDownloadDir(targetDir: targetDir);
    final dir = resolved.dir;
    final isPersistentApkDir = isAndroidApk && resolved.persistent;
    final targetName = isAndroidApk ? 'NovelAI-Studio-v$version.apk' : name;
    final file = File(p.join(dir.path, targetName));

    // Reuse an already-downloaded and SHA-256-verified APK (e.g. after user
    // grants Android's "Install unknown apps" permission and retries).
    if (isPersistentApkDir && await verifyFile(file)) {
      onProgress?.call(size, size);
      return file;
    }

    // Clean stale APKs from the updates cache directory before downloading.
    if (isPersistentApkDir && targetDir == null && await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }

    final response = await client
        .send(http.Request('GET', url))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 ||
        (response.contentLength != null && response.contentLength != size)) {
      await response.stream.listen(null).cancel();
      if (!resolved.persistent && await dir.exists()) {
        await dir.delete(recursive: true);
      }
      throw const HttpException('Invalid installer response');
    }

    try {
      var received = 0;
      onProgress?.call(0, size);
      final output = file.openWrite();
      try {
        await output.addStream(
          response.stream.timeout(const Duration(seconds: 45)).map((chunk) {
            received += chunk.length;
            if (received > size) {
              throw const FormatException('Installer too large');
            }
            onProgress?.call(received, size);
            return chunk;
          }),
        );
      } finally {
        await output.close();
      }
      if (received != size || !await verifyFile(file)) {
        throw const FormatException('Installer verification failed');
      }
      return file;
    } catch (_) {
      if (await file.exists()) await file.delete();
      if (!resolved.persistent && await dir.exists()) {
        await dir.delete(recursive: true);
      }
      rethrow;
    }
  }

  static bool get installedOnWindows =>
      Platform.isWindows &&
      File(p.join(p.dirname(Platform.resolvedExecutable), 'unins000.exe'))
          .existsSync();

  Future<AndroidApkInstallResult> launchAndroid(File file) =>
      PlatformOpener.installAndroidApk(file.path);

  Future<void> launch(File file) async {
    if (Platform.isAndroid || isAndroidApk) {
      final res = await launchAndroid(file);
      if (res != AndroidApkInstallResult.launched) {
        throw ProcessException('installApk', [file.path], res.name);
      }
    } else if (Platform.isMacOS) {
      final opened = await PlatformOpener.openPath(file.path);
      if (!opened) throw const ProcessException('open', []);
    } else if (Platform.isWindows) {
      // Portable builds use the regular wizard, never replace an arbitrary folder.
      await Process.start(file.path, [
        '/NORESTART',
        '/NOCLOSEAPPLICATIONS',
        if (installedOnWindows) ...[
          '/SILENT',
          '/APPUPDATE=1',
          '/DIR=${p.dirname(Platform.resolvedExecutable)}',
        ],
      ], mode: ProcessStartMode.detached);
    } else {
      throw UnsupportedError('Unsupported platform');
    }
  }
}
