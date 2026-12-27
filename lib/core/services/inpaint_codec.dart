import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/generation_models.dart';
import 'studio_image_codec.dart';

/// All distances in the editor refer to source pixels, even when a small
/// focused patch is submitted at a much higher resolution.
class InpaintLayout {
  InpaintLayout({
    required int sourceWidth,
    required int sourceHeight,
    int left = 0,
    int top = 0,
    int right = 0,
    int bottom = 0,
    ui.Rect? focus,
  }) : source = ui.Rect.fromLTWH(
         left.toDouble(),
         top.toDouble(),
         sourceWidth.toDouble(),
         sourceHeight.toDouble(),
       ),
       outputWidth = left + sourceWidth + right,
       outputHeight = top + sourceHeight + bottom {
    if (sourceWidth <= 0 ||
        sourceHeight <= 0 ||
        [
          left,
          top,
          right,
          bottom,
        ].any((n) => n < 0 || n > 1024 || n % 64 != 0) ||
        outputWidth > 6144 ||
        outputHeight > 6144) {
      throw const FormatException('Invalid inpainting dimensions');
    }
    crop = focus?.intersect(bounds) ?? bounds;
    if (crop.isEmpty) throw const FormatException('Invalid focus region');
    // Never exceed 3 MP or a 4096 px edge. Upscale small focus regions to
    // roughly 1 MP, preserving aspect as closely as the 64 px grid permits.
    final area = crop.width * crop.height;
    final enlarge = focus != null && area < 0.8 * 1048576;
    final maxScale = math.min(
      math.sqrt(3145728 / area),
      4096 / crop.longestSide,
    );
    final scale = math.min(maxScale, enlarge ? math.sqrt(1048576 / area) : 1.0);
    int fit(double n) => math.max(1, (n * scale / 64).floor()) * 64;
    final upWidth = (crop.width / 64).ceil() * 64;
    final upHeight = (crop.height / 64).ceil() * 64;
    final roundUp = !enlarge && scale == 1 && upWidth * upHeight <= 3145728;
    width = roundUp ? upWidth : fit(crop.width);
    height = roundUp ? upHeight : fit(crop.height);
  }

  final ui.Rect source;
  final int outputWidth;
  final int outputHeight;
  late final ui.Rect crop;
  late final int width;
  late final int height;

  ui.Rect get bounds =>
      ui.Rect.fromLTWH(0, 0, outputWidth.toDouble(), outputHeight.toDouble());

  /// New pixels and a single latent cell of overlap at each new seam.
  ui.Path selection(ui.Path painted) {
    final area = ui.Path()..addPath(painted, source.topLeft);
    if (source.left > 0) {
      area.addRect(ui.Rect.fromLTRB(0, 0, source.left + 8, bounds.bottom));
    }
    if (source.top > 0) {
      area.addRect(ui.Rect.fromLTRB(0, 0, bounds.right, source.top + 8));
    }
    if (source.right < bounds.right) {
      area.addRect(
        ui.Rect.fromLTRB(source.right - 8, 0, bounds.right, bounds.bottom),
      );
    }
    if (source.bottom < bounds.bottom) {
      area.addRect(
        ui.Rect.fromLTRB(0, source.bottom - 8, bounds.right, bounds.bottom),
      );
    }
    return area;
  }
}

/// Immutable snapshot for a single request. The API gets only [image] and
/// [mask]. The larger local original is kept for compositing the result.
class InpaintCanvas {
  const InpaintCanvas({
    required this.image,
    required this.mask,
    required this.width,
    required this.height,
    this._original,
    this._layout,
    this._selection,
  });

  final Uint8List image;
  final Uint8List mask;
  final int width;
  final int height;
  final Uint8List? _original;
  final InpaintLayout? _layout;
  final ui.Path? _selection;

  int get outputWidth => _layout?.outputWidth ?? width;
  int get outputHeight => _layout?.outputHeight ?? height;

  CharacterPrompt remap(CharacterPrompt role) {
    final layout = _layout;
    if (layout == null) return role;
    final src = layout.source;
    final crop = layout.crop;
    return role.copyWith(
      x: ((src.left - crop.left) * 100 + role.x * src.width) / crop.width,
      y: ((src.top - crop.top) * 100 + role.y * src.height) / crop.height,
    );
  }

  /// The generated patch may differ from the input everywhere. Clip locally
  /// so pixels outside the painted cells survive, including their alpha.
  Future<Uint8List> composite(Uint8List generatedPng) async {
    final layout = _layout;
    if (layout == null) return generatedPng;
    final patch = await InpaintCodec.decode(generatedPng);
    try {
      if (patch.width != width || patch.height != height) {
        throw const FormatException('Unexpected inpainting response size');
      }
      final base = await InpaintCodec.decode(_original!);
      try {
        final merged = await InpaintCodec._png(outputWidth, outputHeight, (
          canvas,
        ) {
          canvas.drawImage(base, layout.source.topLeft, ui.Paint());
          canvas.clipPath(_selection!, doAntiAlias: false);
          canvas.drawImageRect(
            patch,
            ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
            layout.crop,
            ui.Paint()
              ..blendMode = ui.BlendMode.src
              ..filterQuality = ui.FilterQuality.high,
          );
        });
        return InpaintCodec._copyText(generatedPng, merged);
      } finally {
        base.dispose();
      }
    } finally {
      patch.dispose();
    }
  }
}

abstract final class InpaintCodec {
  static Future<ui.Image> decode(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > StudioImageCodec.maxBytes) {
      throw const FormatException('Invalid inpainting image');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width > 4096 || descriptor.height > 4096) {
          throw const FormatException('Image exceeds 4096 px');
        }
        final codec = await descriptor.instantiateCodec();
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  static Future<ui.Image> _render(
    int width,
    int height,
    void Function(ui.Canvas) draw,
  ) async {
    final recorder = ui.PictureRecorder();
    draw(ui.Canvas(recorder));
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  static Future<Uint8List> _png(
    int width,
    int height,
    void Function(ui.Canvas) draw,
  ) async {
    final image = await _render(width, height, draw);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const FormatException('Cannot encode PNG');
      return Uint8List.sublistView(data);
    } finally {
      image.dispose();
    }
  }

  /// Merge consecutive selected cells into horizontal runs. The editor uses
  /// one byte per cell and the resampled coverage grid uses four (RGBA).
  static ui.Path cellPath(
    Uint8List bytes,
    int cols,
    int rows, {
    int stride = 1,
  }) {
    final path = ui.Path();
    for (var y = 0; y < rows; y++) {
      final row = y * cols;
      var x = 0;
      while (x < cols) {
        if (bytes[(row + x) * stride] == 0) {
          x++;
          continue;
        }
        final start = x;
        while (x < cols && bytes[(row + x) * stride] > 0) {
          x++;
        }
        path.addRect(
          ui.Rect.fromLTRB(start * 8.0, y * 8.0, x * 8.0, (y + 1) * 8.0),
        );
      }
    }
    return path;
  }

  /// Sample coverage before quantizing so a small selection on a large image
  /// survives downscaling even when it falls between latent cell centers.
  /// The submitted mask is strictly binary, in 8×8 blocks.
  static Future<InpaintCanvas> prepare({
    required Uint8List bytes,
    required InpaintLayout layout,
    required ui.Path painted,
    required bool zh,
  }) async {
    final w = layout.width;
    final h = layout.height;
    final crop = layout.crop;
    final selected = layout.selection(painted);
    final empty = FormatException(
      zh ? '请先涂抹重绘区域或扩展画布。' : 'Paint a mask or expand the canvas first.',
    );
    if (selected.getBounds().isEmpty) throw empty;
    void transform(ui.Canvas canvas, int divisor) {
      canvas.scale(w / divisor / crop.width, h / divisor / crop.height);
      canvas.translate(-crop.left, -crop.top);
    }

    final grid = await _render(w ~/ 8, h ~/ 8, (c) {
      c.drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
      transform(c, 8);
      c.drawPath(selected, ui.Paint()..color = const ui.Color(0xffffffff));
    });
    final Uint8List mask;
    try {
      final data = await grid.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) throw empty;
      final cells = cellPath(
        Uint8List.sublistView(data),
        grid.width,
        grid.height,
        stride: 4,
      );
      if (cells.getBounds().isEmpty) throw empty;
      mask = await _png(w, h, (c) {
        c.drawColor(const ui.Color(0xff000000), ui.BlendMode.src);
        c.drawPath(
          cells,
          ui.Paint()
            ..color = const ui.Color(0xffffffff)
            ..isAntiAlias = false,
        );
      });
    } finally {
      grid.dispose();
    }
    final source = await decode(bytes);
    try {
      final image = await _png(w, h, (c) {
        c.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
        transform(c, 1);
        c.drawImage(
          source,
          layout.source.topLeft,
          ui.Paint()..filterQuality = ui.FilterQuality.high,
        );
      });
      return InpaintCanvas(
        image: image,
        mask: mask,
        width: w,
        height: h,
        original: bytes,
        layout: layout,
        selection: selected,
      );
    } finally {
      source.dispose();
    }
  }

  // Transfer only the service's text metadata, never the old input's chunks.
  // Keep the original PNG chunk bytes and CRC, including compressed iTXt.
  static Uint8List _copyText(Uint8List response, Uint8List merged) {
    final data = ByteData.sublistView(response);
    final out = BytesBuilder(copy: false)
      ..add(Uint8List.sublistView(merged, 0, 33));
    for (var offset = 8; offset + 12 <= response.length;) {
      final length = data.getUint32(offset);
      final end = offset + 12 + length;
      if (end > response.length) break;
      final kind = String.fromCharCodes(response, offset + 4, offset + 8);
      if (kind == 'IEND') break;
      if (const {'tEXt', 'iTXt', 'zTXt'}.contains(kind)) {
        out.add(Uint8List.sublistView(response, offset, end));
      }
      offset = end;
    }
    out.add(Uint8List.sublistView(merged, 33));
    return out.takeBytes();
  }
}
