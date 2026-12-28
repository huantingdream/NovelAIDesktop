import 'dart:io';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

enum StartupStatus {
  enabled,
  disabled,
  blocked,
  moved,
  unsupported,
  development,
  unavailable,
}

/// Zero-dependency native window chrome controller backed by lightweight
/// Swift (macOS) and Win32 (Windows) MethodChannel handlers.
abstract final class WindowChrome {
  static const MethodChannel _channel = MethodChannel('novelai_desktop/window');

  static Future<String?> archiveFolder(
    String path, {
    bool selected = false,
  }) async {
    if (!Platform.isMacOS) return path;
    try {
      return await _channel.invokeMethod<String>(
        selected ? 'selectArchiveFolder' : 'restoreArchiveFolder',
        path,
      );
    } on MissingPluginException {
      return path;
    } catch (_) {
      return null;
    }
  }

  static Future<void> showWindow() async {
    try {
      await _channel.invokeMethod<void>('showWindow');
    } catch (_) {}
  }

  static Future<void> startDragging() async {
    try {
      await _channel.invokeMethod<void>('startDragging');
    } catch (_) {}
  }

  static Future<bool> toggleMaximize() async {
    try {
      final res = await _channel.invokeMethod<bool>('toggleMaximize');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isMaximized() async {
    try {
      final res = await _channel.invokeMethod<bool>('isMaximized');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> minimize() async {
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  static Future<void> hideToTray({required bool zh}) async {
    try {
      await _channel.invokeMethod<void>('hideToTray', zh);
    } on PlatformException {
      await minimize();
    } on MissingPluginException {
      await minimize();
    }
  }

  static Future<void> configure({
    required bool closeToTray,
    required bool alwaysShowTrayIcon,
    required bool rememberWindow,
    bool startMinimized = false,
    required bool zh,
  }) async {
    try {
      await _channel.invokeMethod<void>('setWindowPreferences', {
        'closeToTray': closeToTray,
        'alwaysShowTrayIcon': alwaysShowTrayIcon,
        'rememberWindow': rememberWindow,
        'startMinimized': startMinimized,
        'zh': zh,
      });
    } on PlatformException {
      // A window preference must not prevent startup.
    } on MissingPluginException {
      // No native window in widget tests.
    }
  }

  static Future<bool> resetWindow() async {
    try {
      return await _channel.invokeMethod<bool>('resetWindow') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<StartupStatus> startupStatus({bool? enable}) async {
    try {
      final status = await _channel.invokeMethod<Object>(
        enable == null ? 'getStartupStatus' : 'setStartupEnabled',
        enable,
      );
      return StartupStatus.values.asNameMap()[status] ??
          StartupStatus.unavailable;
    } on PlatformException {
      return StartupStatus.unavailable;
    } on MissingPluginException {
      return StartupStatus.unavailable;
    }
  }

  static Future<bool> openStartupSettings() =>
      _runNative('openStartupSettings');

  /// Send counts only. Prompts, paths and account details must stay private
  /// even when a notification is displayed on the system lock screen.
  static Future<bool> notifyGenerationComplete({
    required bool zh,
    required int count,
    required bool notify,
    required bool sound,
  }) async {
    if (count <= 0 || (!notify && !sound)) return false;
    return _runNative('notifyGenerationComplete', {
      'zh': zh,
      'count': count,
      'notify': notify,
      'sound': sound,
    });
  }

  static Future<bool> _runNative(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  // Exit explicitly (including after launching the update installer).
  static Future<void> close() async {
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }
}

/// Interactive region in our custom frameless titlebar that drags the window
/// on pointer drag and zooms/maximizes on double-click.
class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => unawaited(WindowChrome.startDragging()),
      onDoubleTap: () => unawaited(WindowChrome.toggleMaximize()),
      child: child,
    );
  }
}
