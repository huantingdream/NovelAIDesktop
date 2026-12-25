import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'app_controller.dart';

Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    if (kDebugMode) {
      debugPrintStack(stackTrace: details.stack);
    }
  };

  // Hide system title bar cleanly on both macOS and Windows for our custom chrome.
  try {
    final win = WindowManager.instance.getCurrent();
    if (win != null) {
      win.titleBarStyle = TitleBarStyle.hidden;
    }
  } catch (_) {}

  final controller = AppController();
  await controller.initialize();
  runApp(NovelAiDesktopApp(controller: controller));
}
