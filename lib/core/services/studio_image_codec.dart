import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Turns picked files into pixel-only PNGs. In particular, old prompts and
/// arbitrary EXIF/text chunks aren't forwarded to the image service.
abstract final class StudioImageCodec {
  static const maxBytes = 32 * 1024 * 1024;

  static (int, int)? pngSize(Uint8List png) {
    if (png.length < 24) return null;
    final header = ByteData.sublistView(png);
    if (header.getUint32(0) != 0x89504e47 ||
        header.getUint32(4) != 0x0d0a1a0a ||
        header.getUint32(12) != 0x49484452) {
      return null;
    }
    final width = header.getUint32(16);
    final height = header.getUint32(20);
    return width > 0 && height > 0 ? (width, height) : null;
  }

  static final List<(int, int)> _v5Sizes = {
    for (var h = 4096; h >= 1024; h -= 64) ...[
      (1048576 ~/ h ~/ 64 * 64, h),
      (h, 1048576 ~/ h ~/ 64 * 64),
    ],
  }.toList();

  static (int, int) referenceSize(int width, int height, {required bool v5}) {
    final sizes = v5
        ? _v5Sizes
        : const [(1024, 1536), (1536, 1024), (1472, 1472)];
    double aspect(int w, int h) => v5 ? math.log(w / h) : w / h;
    final ratio = aspect(width, height);
    double distance((int, int) pair) =>
        (aspect(pair.$1, pair.$2) - ratio).abs();
    return sizes.reduce((a, b) => distance(a) <= distance(b) ? a : b);
  }

  static Future<ui.Image> _decode(
    Uint8List bytes, {
    void Function(int, int)? onResize,
  }) async {
    if (bytes.isEmpty || bytes.length > maxBytes) throw const FormatException();
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final desc = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (desc.width * desc.height > 64000000) throw const FormatException();
        final scale = math.min(1.0, 4096 / math.max(desc.width, desc.height));
        if (scale < 1) onResize?.call(desc.width, desc.height);
        final codec = await desc.instantiateCodec(
          targetWidth: math.max(1, (desc.width * scale).round()),
          targetHeight: math.max(1, (desc.height * scale).round()),
        );
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        desc.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  static Future<Uint8List> _png(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const FormatException();
    return Uint8List.sublistView(data);
  }

  static Future<Uint8List> importImage(
    Uint8List bytes, {
    void Function(int, int)? onResize,
  }) async {
    final source = await _decode(bytes, onResize: onResize);
    try {
      // Remove almost-transparent/opaque LSB noise from generated images.
      final rgba = await source.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (rgba == null) throw const FormatException();
      final pixels = Uint8List.sublistView(rgba);
      var changed = false;
      for (var i = 3; i < pixels.length; i += 4) {
        if (pixels[i] == 254 || pixels[i] == 1) {
          if (pixels[i] == 1) {
            pixels[i - 3] = pixels[i - 2] = pixels[i - 1] = pixels[i] = 0;
          } else {
            pixels[i] = 255;
          }
          changed = true;
        }
      }
      if (!changed) return await _png(source);
      final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
      final desc = ui.ImageDescriptor.raw(
        buffer,
        width: source.width,
        height: source.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      try {
        final codec = await desc.instantiateCodec();
        try {
          final clean = (await codec.getNextFrame()).image;
          try {
            return await _png(clean);
          } finally {
            clean.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        desc.dispose();
        buffer.dispose();
      }
    } finally {
      source.dispose();
    }
  }

  /// A base image follows output size. Precise references use generation-
  /// specific aspect ratios, with black letterboxing only on V4.5.
  static Future<Uint8List> render(
    Uint8List bytes, {
    required bool v5,
    (int, int)? outputSize,
  }) async {
    final source = await _decode(bytes);
    try {
      final (width, height) =
          outputSize ?? referenceSize(source.width, source.height, v5: v5);
      if (width <= 0 || height <= 0 || width > 4096 || height > 4096) {
        throw const FormatException();
      }
      final contain = outputSize == null && !v5;
      final scale = (contain ? math.min : math.max)(
        width / source.width,
        height / source.height,
      );
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      if (contain) {
        canvas.drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);
      }
      canvas.drawImageRect(
        source,
        ui.Rect.fromLTWH(
          0,
          0,
          source.width.toDouble(),
          source.height.toDouble(),
        ),
        ui.Rect.fromCenter(
          center: ui.Offset(width / 2, height / 2),
          width: source.width * scale,
          height: source.height * scale,
        ),
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );
      final picture = recorder.endRecording();
      try {
        final result = await picture.toImage(width, height);
        try {
          return await _png(result);
        } finally {
          result.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      source.dispose();
    }
  }
}
