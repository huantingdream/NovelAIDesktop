import 'dart:io';

abstract final class PlatformOpener {
  static Future<void> revealFile(String filePath) async {
    if (Platform.isMacOS) {
      await Process.run('open', ['-R', filePath]);
    } else if (Platform.isWindows) {
      // Pass `/select,<path>` as a single argument so Windows Explorer reliably
      // highlights files even when paths contain spaces or CJK characters.
      final normalized = filePath.replaceAll('/', '\\');
      await Process.run('explorer', ['/select,$normalized']);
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
      final normalized = dirPath.replaceAll('/', '\\');
      await Process.run('explorer', [normalized]);
    } else {
      await Process.run('xdg-open', [dirPath]);
    }
  }

  static Future<void> openUrl(String url) async {
    if (Platform.isMacOS) {
      await Process.run('open', [url]);
    } else if (Platform.isWindows) {
      // Avoid `cmd /c start`, which truncates OAuth URLs at `&` characters and
      // flashes a console window. `rundll32 url.dll,FileProtocolHandler` passes
      // the full query string directly to the default browser silently.
      await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
    } else {
      await Process.run('xdg-open', [url]);
    }
  }
}
