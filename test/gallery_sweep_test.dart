import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/features/gallery/gallery_sweep.dart';

Future<ScrollController> _grid(
  WidgetTester tester,
  Set<String> selected,
) async {
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: SizedBox(
          width: 300,
          height: 300,
          child: GallerySweep(
            controller: controller,
            enabled: true,
            selected: selected,
            onChange: (ids, select) =>
                select ? selected.addAll(ids) : selected.removeAll(ids),
            child: GridView.builder(
              controller: controller,
              itemCount: 60,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
              ),
              itemBuilder: (_, i) =>
                  GallerySweepTile(id: '$i', child: const SizedBox.expand()),
            ),
          ),
        ),
      ),
    ),
  );
  return controller;
}

void main() {
  testWidgets(
    'sweep follows auto-scroll and stops cleanly on pointer cancellation',
    (tester) async {
      final selected = <String>{};
      final scroller = await _grid(tester, selected);
      final origin = tester.getTopLeft(find.byType(GallerySweep));
      final touch = DesktopPlatform.isMobile;
      final gesture = await tester.startGesture(
        origin + const Offset(50, 50),
        kind: touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse,
      );
      if (touch) await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(origin + const Offset(50, 295));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 24));
      }
      expect(scroller.offset, greaterThan(100));
      expect(selected, containsAll(['0', '3', '6', '9', '12']));
      await gesture.cancel();
      await tester.pump();
      final offset = scroller.offset;
      await tester.pump(const Duration(milliseconds: 200));
      expect(scroller.offset, offset);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'ordinary mobile vertical drag scrolls without selecting',
    (tester) async {
      final selected = <String>{};
      final scroller = await _grid(tester, selected);
      await tester.drag(find.byType(GallerySweep), const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(scroller.offset, greaterThan(0));
      expect(selected, isEmpty);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
