import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../constants/app_constants.dart';
import 'platform_opener.dart';

class AppUpdate {
  const AppUpdate._(this.version, this.name, this.size, this.digest);
  final String version;
  final String name;
  final int size;
  final String digest;

  static const repository = 'huantingdream/NovelAIDesktop';
  static const releases = 'https://github.com/$repository/releases';
  static const _limit = 256 * 1024 * 1024;
  static final _version = RegExp(r'^v(\d+)\.(\d+)\.(\d+)$');
  Uri get url => Uri.parse('$releases/download/v$version/$name');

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
    String current = AppConstants.appVersion,
  }) {
    final version = _newerVersion(release, current);
    if (version == null) return null;
    final file = macOS
        ? 'NovelAI-Desktop-macOS.pkg'
        : 'NovelAI-Desktop-Windows-Setup.exe';
    final asset = (release['assets'] as List)
        .whereType<Map<String, dynamic>>()
        .singleWhere((a) => a['name'] == file && a['state'] == 'uploaded');
    final digest = asset['digest'] as String;
    final size = asset['size'] as int;
    if (!RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest) ||
        size <= 0 ||
        size > _limit) {
      throw const FormatException('Invalid release metadata');
    }
    final result = AppUpdate._(version, file, size, digest.substring(7));
    if (asset['browser_download_url'] != result.url.toString()) {
      throw const FormatException('Unexpected release URL');
    }
    return result;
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

  /// Mobile clients link to the release page and need no desktop installer.
  static Future<String?> checkVersion({required http.Client client}) async =>
      _newerVersion(await _fetchLatest(client), AppConstants.appVersion);

  static Future<AppUpdate?> check({
    required http.Client client,
    required bool macOS,
  }) async => parse(await _fetchLatest(client), macOS: macOS);

  Future<File> download(http.Client client) async {
    final response = await client
        .send(http.Request('GET', url))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 ||
        (response.contentLength != null && response.contentLength != size)) {
      throw const HttpException('Invalid installer response');
    }
    final dir = await Directory.systemTemp.createTemp('novelai-update-');
    final file = File(p.join(dir.path, name));
    try {
      var received = 0;
      final output = file.openWrite();
      try {
        await output.addStream(
          response.stream.timeout(const Duration(seconds: 30)).map((chunk) {
            received += chunk.length;
            if (received > size) {
              throw const FormatException('Installer too large');
            }
            return chunk;
          }),
        );
      } finally {
        await output.close();
      }
      if (received != size ||
          (await sha256.bind(file.openRead()).first).toString() != digest) {
        throw const FormatException('Installer verification failed');
      }
      return file;
    } catch (_) {
      if (await file.exists()) await file.delete();
      await dir.delete();
      rethrow;
    }
  }

  static bool get installedOnWindows =>
      Platform.isWindows &&
      File(p.join(p.dirname(Platform.resolvedExecutable), 'unins000.exe'))
          .existsSync();

  Future<void> launch(File file) async {
    if (Platform.isMacOS) {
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
      throw UnsupportedError('Unsupported desktop');
    }
  }
}
