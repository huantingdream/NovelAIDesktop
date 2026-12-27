import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/network_proxy.dart';
import 'package:novel_ai_desktop/core/services/story_book_files.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';

void main() {
  test('SystemProxySnapshot accepts mobile http/https fallback keys', () {
    final mobile = SystemProxySnapshot.fromNativeMap({
      'enabled': true,
      'http': '127.0.0.1:7890',
      'https': '127.0.0.1:7891',
    });
    expect(mobile.hasAnyProxy, isTrue);
    expect(mobile.httpProxy?.authority, '127.0.0.1:7890');
    expect(mobile.httpsProxy?.authority, '127.0.0.1:7891');

    final standard = SystemProxySnapshot.fromNativeMap({
      'httpProxy': '127.0.0.1:8080',
      'httpsProxy': '127.0.0.1:8443',
      'bypass': 'localhost, 127.0.0.1',
    });
    expect(standard.httpProxy?.authority, '127.0.0.1:8080');
    expect(standard.httpsProxy?.authority, '127.0.0.1:8443');
    expect(standard.bypassRules, containsAll(['localhost', '127.0.0.1']));
  });

  test('Preset.copyWith clears customDirTemplate and customFileTemplate', () {
    const preset = Preset(
      id: 'p1',
      name: 'Test',
      customDirTemplate: '{date}',
      customFileTemplate: '{seed}',
    );
    final cleared = preset.copyWith(
      clearCustomDirTemplate: true,
      clearCustomFileTemplate: true,
    );
    expect(cleared.customDirTemplate, isNull);
    expect(cleared.customFileTemplate, isNull);
  });

  testWidgets('StudioParamSlider clamps out-of-range values without crashing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: StudioParamSlider(
            label: 'Steps',
            valueText: '99',
            value: 99,
            min: 10,
            max: 50,
            divisions: 40,
            onChanged: (_) {},
          ),
        ),
      ),
    );
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.value, 50.0);
  });

  test('StoryBookFiles accepts JPEG/PNG with benign trailing bytes', () {
    final png = Uint8List.fromList([
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
      // IHDR chunk (length 13)
      0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x10,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0xf3, 0xff, 0x61,
      // IEND chunk (length 0)
      0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44,
      0xae, 0x42, 0x60, 0x82,
      // trailing benign bytes
      0x00, 0x00, 0x01, 0x02,
    ]);
    expect(BookPicture.validate(png), 'png');

    final jpeg = Uint8List.fromList([
      0xff, 0xd8, // SOI
      0xff, 0xc0, 0x00, 0x0b, 0x08, 0x00, 0x10, 0x00, 0x10,
      0x01, 0x01, 0x11, 0x00, // SOF0 16x16
      0xff, 0xda, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3f, 0x00, // SOS
      0x00, 0xff, 0xd9, // EOI
      // trailing motion-photo / XMP padding
      0x58, 0x4d, 0x50,
    ]);
    expect(BookPicture.validate(jpeg), 'jpg');
  });
}
