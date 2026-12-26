import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/services/image_clipboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = MethodChannel('novelai_desktop/window');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  // A one-pixel PNG with a Description tEXt chunk, as in generated images.
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAD3RFWHREZXNjcmlw'
    'dGlvbgBza3nJbiECAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );
  final textWrites = <MethodCall>[];

  setUp(() {
    textWrites.clear();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') textWrites.add(call);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(native, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    expect(textWrites, isEmpty);
  });

  test('sends exactly the selected PNG bytes including metadata', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(native, (call) async {
      calls.add(call);
      return true;
    });
    final padded = Uint8List.fromList([0, ...png, 1]);
    await ImageClipboard.copyPng(
      Uint8List.sublistView(padded, 1, padded.length - 1),
    );
    expect(calls.single.method, 'copyPng');
    expect(calls.single.arguments, isA<Uint8List>());
    expect(calls.single.arguments, orderedEquals(png));
  });

  test('invalid or truncated images leave the clipboard untouched', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(native, (call) async {
      calls++;
      return true;
    });
    for (final bytes in [
      Uint8List(0),
      Uint8List.fromList('image.png'.codeUnits),
      png.sublist(0, 8),
      png.sublist(0, png.length - 1),
      Uint8List.fromList(png)..[33] = 255,
    ]) {
      await expectLater(ImageClipboard.copyPng(bytes), throwsFormatException);
    }
    expect(calls, 0);
  });

  test(
    'native refusal and unsupported platforms propagate to the caller',
    () async {
      await expectLater(ImageClipboard.copyPng(png), throwsUnsupportedError);
      for (final reply in [false, null]) {
        messenger.setMockMethodCallHandler(native, (call) async => reply);
        await expectLater(
          ImageClipboard.copyPng(png),
          throwsA(isA<PlatformException>()),
        );
      }
    },
  );
}
