import 'dart:io';

import 'package:flutter/services.dart';

enum AndroidApkInstallResult { launched, needsPermission, failed }

abstract final class PlatformOpener {
  static const MethodChannel _channel = MethodChannel('novelai_desktop/window');

  /// Invokes Android's native PackageInstaller via `FileProvider` for a
  /// verified APK file stored under the app's `updates/` cache directory.
  static Future<AndroidApkInstallResult> installAndroidApk(
    String apkFilePath,
  ) async {
    try {
      final res = await _channel.invokeMethod<String>(
        'installApk',
        apkFilePath,
      );
      return switch (res) {
        'launched' => AndroidApkInstallResult.launched,
        'needs_permission' => AndroidApkInstallResult.needsPermission,
        _ => AndroidApkInstallResult.failed,
      };
    } on MissingPluginException {
      return AndroidApkInstallResult.failed;
    } on PlatformException {
      return AndroidApkInstallResult.failed;
    } catch (_) {
      return AndroidApkInstallResult.failed;
    }
  }

  static Future<bool?> _invokeNativeBool(String method, String argument) async {
    if (!Platform.isMacOS &&
        !Platform.isWindows &&
        !Platform.isAndroid &&
        !Platform.isIOS) {
      return null;
    }
    try {
      return await _channel.invokeMethod<bool>(method, argument);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return false;
    } catch (_) {
      return null;
    }
  }

  static bool isAllowedWebUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.host.isEmpty) return false;
    return uri.scheme == 'https' || uri.scheme == 'http';
  }

  static Future<void> revealFile(String filePath) async {
    final nativeOk = await _invokeNativeBool('revealFile', filePath);
    if (nativeOk != null) return;
    if (Platform.isAndroid || Platform.isIOS) {
      return;
    }
    if (Platform.isMacOS) {
      await Process.run('/usr/bin/open', ['-R', filePath]);
    } else if (Platform.isWindows) {
      // Pass `/select,<path>` as a single argument so Windows Explorer reliably
      // highlights files even when paths contain spaces or CJK characters.
      final normalized = filePath.replaceAll('/', '\\');
      await Process.run('explorer', ['/select,$normalized']);
    } else {
      await Process.run('xdg-open', [File(filePath).parent.path]);
    }
  }

  static Future<bool> openPath(String filePath) async {
    final nativeOk = await _invokeNativeBool('openPath', filePath);
    if (nativeOk != null) return nativeOk;
    if (Platform.isAndroid || Platform.isIOS) {
      return false;
    }
    if (Platform.isMacOS) {
      final res = await Process.run('/usr/bin/open', [filePath]);
      return res.exitCode == 0;
    } else if (Platform.isWindows) {
      final normalized = filePath.replaceAll('/', '\\');
      final res = await Process.run('explorer', [normalized]);
      return res.exitCode == 0;
    } else {
      final res = await Process.run('xdg-open', [filePath]);
      return res.exitCode == 0;
    }
  }

  static Future<void> openDirectory(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    await openPath(dirPath);
  }

  static Future<bool> openUrl(String url) async {
    final trimmed = url.trim();
    if (!isAllowedWebUrl(trimmed)) return false;
    final nativeOk = await _invokeNativeBool('openUrl', trimmed);
    if (nativeOk != null) return nativeOk;
    if (Platform.isAndroid || Platform.isIOS) {
      return false;
    }
    if (Platform.isMacOS) {
      final res = await Process.run('/usr/bin/open', [trimmed]);
      return res.exitCode == 0;
    } else if (Platform.isWindows) {
      // Fallback when running without native MethodChannel (e.g. headless):
      // avoid `cmd /c start`, which truncates OAuth URLs at `&` characters.
      final res = await Process.run('rundll32', [
        'url.dll,FileProtocolHandler',
        trimmed,
      ]);
      return res.exitCode == 0;
    } else {
      final res = await Process.run('xdg-open', [trimmed]);
      return res.exitCode == 0;
    }
  }

  /// Opens the native OS share sheet for plain text on Android & iOS.
  /// Returns `false` on desktop or if unavailable so callers can fall back to
  /// clipboard copy cleanly.
  static Future<bool> shareText(String text, {String? subject}) async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('shareText', {
        'text': text,
        if (subject != null && subject.isNotEmpty) 'subject': subject,
      });
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
