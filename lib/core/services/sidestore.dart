import 'package:flutter/services.dart';

import '../platform/desktop_platform.dart';
import 'app_update_service.dart';

enum SideStoreResult { opened, unavailable, failed }

/// Only the app's fixed source and an IPA from a checked stable release may
/// leave the app. SideStore downloads and signs the IPA itself.
abstract final class SideStore {
  static const source =
      'https://raw.githubusercontent.com/${AppUpdate.repository}/update-feeds/sidestore.json';
  static const _channel = MethodChannel('novelai_desktop/window');

  static Future<SideStoreResult> open({
    AppUpdate? update,
    bool manual = false,
  }) async {
    if (!DesktopPlatform.isIOS ||
        manual && update == null ||
        update != null && update.name != AppUpdate.iosAsset) {
      return SideStoreResult.failed;
    }
    try {
      if (manual) {
        final opened = await _channel.invokeMethod<bool>(
          'openUrl',
          update!.url.toString(),
        );
        return opened == true ? SideStoreResult.opened : SideStoreResult.failed;
      }
      final link = Uri(
        scheme: 'sidestore',
        host: update == null ? 'source' : 'install',
        queryParameters: {'url': update?.url.toString() ?? source},
      );
      final status = await _channel.invokeMethod<String>(
        'openSideStore',
        link.toString(),
      );
      return switch (status) {
        'opened' => SideStoreResult.opened,
        'unavailable' => SideStoreResult.unavailable,
        _ => SideStoreResult.failed,
      };
    } on PlatformException {
      return SideStoreResult.failed;
    } on MissingPluginException {
      return SideStoreResult.failed;
    }
  }
}
