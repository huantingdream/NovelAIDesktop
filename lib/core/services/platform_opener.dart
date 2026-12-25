import 'dart:io';

abstract final class PlatformOpener {
  static Future<void> revealFile(String filePath) async {
    if (Platform.isMacOS) {
      await Process.run('open', ['-R', filePath]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', ['/select,', filePath]);
    } else {
      await Process.run('xdg-open', [File(filePath).parent.path]);
    }
  }

  static Future<void> openDirectory(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (Platform.isMacOS) {
      await Process.run('open', [dirPath]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', [dirPath]);
    } else {
      await Process.run('xdg-open', [dirPath]);
    }
  }

  static Future<void> openUrl(String url) async {
    if (Platform.isMacOS) {
      await Process.run('open', [url]);
    } else if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', url]);
    } else {
      await Process.run('xdg-open', [url]);
    }
  }
}
