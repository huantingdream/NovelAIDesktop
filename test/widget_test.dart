import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';

void main() {
  testWidgets('Desktop shell boots and switches between sections', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = AppController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(NovelAiDesktopApp(controller: controller));

    expect(find.text('Prompt Composer'), findsOneWidget);
    expect(find.text('Preview Canvas'), findsOneWidget);

    await tester.tap(find.text('Gallery'));
    await tester.pumpAndSettle();
    expect(controller.destination, AppDestination.gallery);
    expect(find.text('Local Gallery'), findsOneWidget);

    await tester.tap(find.text('Presets'));
    await tester.pumpAndSettle();
    expect(controller.destination, AppDestination.presets);
    expect(find.text('Prompt & Parameter Presets'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(controller.destination, AppDestination.settings);
    expect(find.text('Appearance'), findsOneWidget);
  });

  testWidgets('Settings page updates theme mode on controller', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = AppController();
    addTearDown(controller.dispose);
    controller.selectDestination(AppDestination.settings);

    await tester.pumpWidget(NovelAiDesktopApp(controller: controller));

    expect(controller.themeMode, ThemeMode.system);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(controller.themeMode, ThemeMode.dark);
  });
}
