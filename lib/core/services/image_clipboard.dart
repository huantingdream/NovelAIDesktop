import 'package:flutter/services.dart';

import 'png_metadata.dart';

/// Publishes the original PNG, including any embedded generation metadata.
abstract final class ImageClipboard {
  static const _channel = MethodChannel('novelai_desktop/window');

  static Future<void> copyPng(Uint8List bytes) async {
    if (!_hasPngData(bytes)) {
      throw const FormatException('Invalid or incomplete PNG image');
    }
    try {
      if (await _channel.invokeMethod<bool>('copyPng', bytes) != true) {
        throw PlatformException(code: 'image_clipboard_failed');
      }
    } on MissingPluginException {
      throw UnsupportedError('Image clipboard is unavailable on this platform');
    }
  }

  // Check the header and chunk boundaries without decoding or re-encoding
  // the pixels. In particular, don't publish a truncated download as a URI.
  static bool _hasPngData(Uint8List bytes) {
    if (!PngMetadataParser.isPng(bytes) || bytes.length < 33) return false;
    final data = ByteData.sublistView(bytes);
    if (data.getUint32(8) != 13 ||
        data.getUint32(12) != 0x49484452 || // IHDR
        data.getUint32(16) == 0 ||
        data.getUint32(20) == 0) {
      return false;
    }
    var hasPixels = false;
    var offset = 33;
    while (offset + 12 <= bytes.length) {
      final length = data.getUint32(offset);
      final type = data.getUint32(offset + 4);
      offset += 12 + length;
      if (offset > bytes.length) return false;
      if (type == 0x49444154 && length > 0) hasPixels = true; // IDAT
      if (type == 0x49454e44) return hasPixels && length == 0; // IEND
    }
    return false;
  }
}
