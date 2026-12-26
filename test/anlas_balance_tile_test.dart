import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/account/anlas_balance_tile.dart';

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

Future<CircularProgressIndicator> _show(
  WidgetTester tester, {
  int fixed = 10000,
  int paid = 23456,
  double width = 600,
  double scale = 1,
  bool zh = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(
        zh ? AppThemePreset.obsidian : AppThemePreset.porcelain,
      ),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Center(
            child: SizedBox(
              width: width,
              child: AnlasBalanceTile(
                total: fixed + paid,
                fixed: fixed,
                paid: paid,
                zh: zh,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  expect(find.text('${fixed + paid}'), findsOneWidget);
  return tester.widget<CircularProgressIndicator>(
    find.byType(CircularProgressIndicator),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });

  testWidgets(
    'the balance ring shows the exact total and both shares in one accessible summary',
    (tester) async {
      for (final width in [600.0, 254.0]) {
        final chart = await _show(tester, width: width);
        expect(chart.value, closeTo(10000 / 33456, 0.00001));
        final ring = tester.getRect(find.byType(CircularProgressIndicator));
        final total = tester.getRect(find.text('33456'));
        expect(total.center.dx, closeTo(ring.center.dx, 1));
        expect(total.left, greaterThan(ring.left));
        expect(total.right, lessThan(ring.right));
        expect(tester.getRect(find.text('订阅')).left, greaterThan(ring.right));
        expect(find.text('10000  29.9%'), findsOneWidget);
        expect(find.text('23456  70.1%'), findsOneWidget);
        expect(
          tester.getSize(find.byType(AnlasBalanceTile)).height,
          inInclusiveRange(136, 148),
        );
        expect(
          find.bySemanticsLabel(
            '总 Anlas 余额 33456，订阅 10000 (29.9%)，另购 23456 (70.1%)',
          ),
          findsOneWidget,
        );
      }
    },
    variant: _desktop,
  );

  testWidgets(
    'an empty balance has a neutral track and no invented percentage',
    (tester) async {
      final chart = await _show(tester, fixed: 0, paid: 0);
      final palette = StudioPalette.of(
        tester.element(find.byType(AnlasBalanceTile)),
      );
      expect(chart.value, 0);
      expect(chart.backgroundColor, palette.hairline);
      expect(find.textContaining('%'), findsNothing);
      expect(find.bySemanticsLabel('总 Anlas 余额 0，订阅 0，另购 0'), findsOneWidget);
      final fixed = await _show(tester, paid: 0);
      expect(fixed.value, 1);
      expect(find.text('10000  100%'), findsOneWidget);
      final paid = await _show(tester, fixed: 0);
      expect(paid.value, 0);
      expect(paid.backgroundColor, isNot(palette.hairline));
      expect(find.text('23456  100%'), findsOneWidget);
    },
    variant: _desktop,
  );

  testWidgets(
    'large English text and very unequal nonzero shares fit a phone width',
    (tester) async {
      await _show(
        tester,
        fixed: 1,
        paid: 123456789,
        width: 254,
        scale: 1.5,
        zh: false,
      );
      expect(find.text('Subscription'), findsOneWidget);
      expect(find.text('Purchased'), findsOneWidget);
      expect(find.text('1  <0.1%'), findsOneWidget);
      expect(find.text('123456789  >99.9%'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Total Anlas Balance 123456790, Subscription 1 (<0.1%), Purchased 123456789 (>99.9%)',
        ),
        findsOneWidget,
      );
    },
    variant: _desktop,
  );
}
