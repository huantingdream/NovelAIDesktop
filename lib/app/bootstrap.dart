import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/services/network_proxy.dart';
import 'app.dart';
import 'app_controller.dart';

Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Install global HttpOverrides BEFORE constructing AppController/services
  // so every HttpClient (NovelAI, Google Drive, AI, updates, thumbnails)
  // dynamically follows the active system or custom proxy configuration.
  NetworkProxyManager.installGlobalOverrides();
  await NetworkProxyManager.refreshSystemProxy();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    if (kDebugMode) {
      debugPrintStack(stackTrace: details.stack);
    }
  };

  final controller = AppController();
  await controller.initialize();
  runApp(NovelAiDesktopApp(controller: controller));
}
