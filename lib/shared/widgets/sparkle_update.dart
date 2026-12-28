import 'package:flutter/services.dart';

import '../../app/app_controller.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/app_update_service.dart';
import 'app_update_tasks.dart';

enum SparkleResult { finished, blocked, unavailable }

/// Own the Flutter side of a single interactive Sparkle session. Sparkle
/// requests a normal quit, so the desktop exit observer can still veto it.
abstract final class SparkleUpdate {
  static const _channel = MethodChannel('novelai_desktop/sparkle');
  static bool _active = false;
  static bool get active => _active;

  static Future<bool> prepare(AppController controller) async {
    if (!controller.initialized ||
        AppTaskProgress.active(controller).isNotEmpty ||
        !await controller.saveNow()) {
      return false;
    }
    await controller.flushStudioDraft();
    return !controller.saveFailed &&
        !(controller.draftRecoveryEnabled && controller.draftRecoveryFailed) &&
        AppTaskProgress.active(controller).isEmpty;
  }

  static Future<SparkleResult> start(
    AppController controller,
    AppUpdate update, {
    required bool Function() mounted,
  }) async {
    if (!DesktopPlatform.isMacOS || update.sparkleSize == null || _active) {
      return SparkleResult.unavailable;
    }
    _active = true;
    try {
      if (!await prepare(controller) || !mounted()) {
        return SparkleResult.blocked;
      }
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'prepareInstall' ||
            call.arguments != update.version ||
            !mounted()) {
          return false;
        }
        return await prepare(controller) && mounted();
      });
      final result = await _channel.invokeMethod<String>('start', {
        'version': update.version,
        'size': update.sparkleSize,
      });
      return switch (result) {
        'finished' => SparkleResult.finished,
        'blocked' => SparkleResult.blocked,
        _ => SparkleResult.unavailable,
      };
    } on PlatformException {
      return SparkleResult.unavailable;
    } on MissingPluginException {
      return SparkleResult.unavailable;
    } finally {
      _channel.setMethodCallHandler(null);
      _active = false;
    }
  }
}
