import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'png_metadata.dart';
import 'story_book_files.dart';

/// Image-only clipboard operations. Never interpret clipboard text as a file
/// name or a URL, or read clipboard content to decide whether to show a menu.
abstract final class ImageClipboard {
  static const _channel = MethodChannel('novelai_desktop/window');
  static const maxImages = 16;
  static const maxTotalBytes = 96 * 1024 * 1024;

  /// Call only after an explicit paste action. Native readers preserve the
  /// encoded bytes when available and convert system bitmaps to PNG.
  static Future<List<Uint8List>> readImages() async {
    final Object? response;
    try {
      response = await _channel.invokeMethod<Object>('readImages');
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
    return filterPastedImages(response);
  }

  @visibleForTesting
  static List<Uint8List> filterPastedImages(Object? response) {
    if (response is! List) return const [];
    final images = <Uint8List>[];
    var remaining = maxTotalBytes;
    for (final bytes in response.whereType<Uint8List>()) {
      if (images.length == maxImages || remaining == 0) break;
      if (bytes.length > remaining || bytes.length > 32 * 1024 * 1024) continue;
      try {
        // Bound dimensions and validate structure (including PNG IHDR/IDAT/IEND
        // + CRC32) from the encoded header before any pixel decode.
        BookPicture.validate(bytes);
      } on FormatException {
        continue;
      }
      images.add(bytes);
      remaining -= bytes.length;
    }
    return images;
  }

  /// Publishes the original PNG, including any embedded generation metadata.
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
