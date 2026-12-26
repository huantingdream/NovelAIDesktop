import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Zero-dependency native window chrome controller backed by lightweight
/// Swift (macOS) and Win32 (Windows) MethodChannel handlers.
abstract final class WindowChrome {
  static const MethodChannel _channel = MethodChannel('novelai_desktop/window');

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

  static Future<void> setMacCloseToTray(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setCloseToTray', enabled);
    } on MissingPluginException {
      // No native window in widget tests.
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
