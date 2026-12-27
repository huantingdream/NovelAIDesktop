import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/services/image_clipboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('novelai_desktop/window');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  // A one-pixel PNG carrying a Description chunk.
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAD3RFWHREZXNjcmlw'
    'dGlvbgBza3nJbiECAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );
  final gif = base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
  final webp = base64Decode(
    'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA',
  );
  final jpg = base64Decode(
    '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDA'
    'sKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQU'
    'FBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAABAA'
    'EDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIE'
    'AwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJi'
    'coKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWW'
    'l5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09f'
    'b3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQA'
    'AQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKj'
    'U2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJma'
    'oqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9'
    'oADAMBAAIRAxEAPwD8qqKKKAP/2Q==',
  );

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets(
    'Explicit paste requests typed images once, without text or file names',
    (tester) async {
      final calls = <MethodCall>[];
      final platform = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platform.add(call.method);
        return null;
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return [
          png,
          'https://example.invalid/img.jpg',
          jpg,
          r'C:\Users\a\test.gif',
          gif,
          webp,
        ];
      });
      expect(calls, isEmpty);
      final images = await ImageClipboard.readImages();
      expect(calls.single.method, 'readImages');
      expect(calls.single.arguments, isNull);
      expect(platform, isEmpty);
      expect(images, [png, jpg, gif, webp]);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  test(
    'Unsupported hosts, denied paste and non-image clips return no images',
    () async {
      expect(await ImageClipboard.readImages(), isEmpty);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'denied'),
      );
      expect(await ImageClipboard.readImages(), isEmpty);
      for (final data in [
        null,
        'file:///Users/a/img.png',
        <Object?>[
          null,
          'image.png',
          Uint8List.fromList([1, 2, 3]),
        ],
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => data);
        expect(await ImageClipboard.readImages(), isEmpty);
      }
    },
  );

  test(
    'Bad dimensions, truncated images and extra files do not reach the decoder',
    () async {
      final oversized = Uint8List.fromList(png), tall = Uint8List.fromList(png);
      ByteData.sublistView(oversized)
        ..setUint32(16, 8000)
        ..setUint32(20, 8000);
      ByteData.sublistView(tall).setUint32(20, 16385);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => [
          oversized,
          tall,
          png.sublist(0, png.length - 1),
          Uint8List.fromList(png)..[33] = 255,
          ...List.filled(18, gif),
        ],
      );
      final images = await ImageClipboard.readImages();
      expect(images, hasLength(16));
      expect(images, everyElement(orderedEquals(gif)));
    },
  );

  test('Byte limits include 32 MiB per item and 96 MiB in total', () {
    // Reuse the same backing buffer instead of sending >96 MiB to a mock channel.
    const size = 32 * 1024 * 1024;
    final storage = Uint8List(size + 1);
    final full = Uint8List.sublistView(storage, 0, size);
    full.setRange(0, 33, png);
    ByteData.sublistView(full)
      ..setUint32(33, size - png.length - 12)
      ..setUint32(37, 0x74455874);
    full.setRange(size - png.length + 33, size, png, 33);
    final images = ImageClipboard.filterPastedImages([
      storage,
      full,
      full,
      full,
      gif,
    ]);
    expect(images, hasLength(3));
    expect(images, everyElement(same(full)));
  });
}
