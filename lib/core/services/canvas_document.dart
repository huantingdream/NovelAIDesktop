import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';

import 'inpaint_codec.dart';

enum CanvasTool {
  draw,
  erase,
  fill,
  select,
  lasso,
  picker,
  blur,
  clone,
  transform,
  pan,
}

enum BrushTip { round, soft, square }

/// The same operation is drawn for both the live preview and the committed
/// layer. The canvas already contains the previous pixels of that layer.
typedef LayerOperation = void Function(Canvas canvas, ui.Image? previous);

class CanvasStroke {
  CanvasStroke({
    required this.tool,
    required this.color,
    required this.size,
    this.tip = BrushTip.round,
    this.intensity = 1,
    this.source,
  });
  final CanvasTool tool;
  final Color color;
  final double size;
  final BrushTip tip;
  final double intensity;
  final Offset? source;
  final samples = <(Offset, double)>[];

  void draw(Canvas canvas, ui.Image? image) {
    if (samples.isEmpty) return;
    final stamp = tool == CanvasTool.clone;
    final blur = tool == CanvasTool.blur;
    if ((stamp || blur) && image == null) return;
    final erasing = tool == CanvasTool.erase;
    final square = tip == BrushTip.square;
    final paint = Paint()
      ..color = tool == CanvasTool.draw ? color : Colors.white
      ..strokeCap = square ? StrokeCap.square : StrokeCap.round;
    if (tip == BrushTip.soft) {
      paint.maskFilter = MaskFilter.blur(BlurStyle.normal, size * .18);
    }
    canvas.saveLayer(
      null,
      Paint()
        ..blendMode = erasing ? BlendMode.dstOut : BlendMode.srcOver
        ..color = Colors.white.withValues(alpha: intensity),
    );
    for (var i = 0; i < samples.length; i++) {
      final (at, pressure) = samples[i];
      final radius = size * pressure / 2;
      if (i == 0) {
        if (square) {
          canvas.drawRect(Rect.fromCircle(center: at, radius: radius), paint);
        } else {
          canvas.drawCircle(at, radius, paint);
        }
      } else {
        canvas.drawLine(samples[i - 1].$1, at, paint..strokeWidth = 2 * radius);
      }
    }
    if (image != null && (stamp || blur)) {
      final layerPaint = Paint()..blendMode = BlendMode.srcIn;
      if (blur) {
        final sigma = math.max(1.0, size * .12);
        layerPaint.imageFilter = ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: TileMode.clamp,
        );
      }
      canvas.saveLayer(null, layerPaint);
      canvas.drawImage(
        image,
        stamp ? samples.first.$1 - source! : Offset.zero,
        Paint(),
      );
      canvas.restore();
    }
    canvas.restore();
  }
}

class CanvasLayer {
  const CanvasLayer(
    this.name, {
    this.image,
    this.visible = true,
    this.opacity = 1,
    this.mode = BlendMode.srcOver,
  });
  final String name;
  final ui.Image? image;
  final bool visible;
  final double opacity;
  final BlendMode mode;

  CanvasLayer copyWith({
    String? name,
    ui.Image? image,
    bool clear = false,
    bool? visible,
    double? opacity,
    BlendMode? mode,
  }) => CanvasLayer(
    name ?? this.name,
    image: clear ? null : image ?? this.image,
    visible: visible ?? this.visible,
    opacity: opacity ?? this.opacity,
    mode: mode ?? this.mode,
  );

  void paint(Canvas canvas, Rect bounds, {LayerOperation? operation}) {
    if (!visible || opacity == 0) return;
    final p = Paint()
      ..blendMode = mode
      ..color = Colors.white.withValues(alpha: opacity)
      ..filterQuality = FilterQuality.medium;
    if (operation == null) {
      if (image != null) canvas.drawImage(image!, Offset.zero, p);
    } else {
      canvas.saveLayer(bounds, p);
      if (image != null) {
        canvas.drawImage(
          image!,
          Offset.zero,
          Paint()..filterQuality = FilterQuality.medium,
        );
      }
      operation(canvas, image);
      canvas.restore();
    }
  }
}

class CanvasTransform {
  CanvasTransform(this.region);
  final Path region;
  late final center = region.getBounds().center;
  Offset translation = Offset.zero;
  double scaleX = 1, scaleY = 1, angle = 0;
  bool get changed =>
      translation != Offset.zero || scaleX != 1 || scaleY != 1 || angle != 0;

  void apply(Canvas canvas) {
    canvas.translate(center.dx + translation.dx, center.dy + translation.dy);
    canvas.rotate(angle);
    canvas.scale(scaleX, scaleY);
    canvas.translate(-center.dx, -center.dy);
  }

  void draw(Canvas canvas, ui.Image? image) {
    if (image == null || !changed) return;
    canvas.drawPath(region, Paint()..blendMode = BlendMode.clear);
    canvas.save();
    apply(canvas);
    canvas.clipPath(region);
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }
}

typedef _Frame = ({int width, int height, List<CanvasLayer> layers, int index});

/// History shares unchanged bitmaps, including duplicate layers. Images are
/// released as soon as no retained frame refers to them.
class CanvasDocument {
  CanvasDocument._(this._frame);
  _Frame _frame;
  final _past = <_Frame>[];
  final _future = <_Frame>[];
  static const _budget = 160 * 1024 * 1024;
  int get width => _frame.width;
  int get height => _frame.height;
  List<CanvasLayer> get layers => _frame.layers;
  int get index => _frame.index;
  CanvasLayer get active => layers[index];
  Rect get bounds => Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;
  bool get canAdd => canFit(width, height, layers.length + 1);
  bool _disposed = false;

  static bool canFit(int width, int height, int count) =>
      width > 0 &&
      height > 0 &&
      width <= 4096 &&
      height <= 4096 &&
      count <= 24 &&
      width * height * count * 4 <= _budget;

  static Future<CanvasDocument> open({
    required int width,
    required int height,
    required String name,
    Uint8List? bytes,
  }) async {
    if (bytes == null && !canFit(width, height, 1)) {
      throw const FormatException();
    }
    final image = bytes == null
        ? await _raster(
            width,
            height,
            (c) => c.drawColor(Colors.white, BlendMode.src),
          )
        : await InpaintCodec.decode(bytes);
    return CanvasDocument._((
      width: image.width,
      height: image.height,
      layers: [CanvasLayer(name, image: image)],
      index: 0,
    ));
  }

  static Future<ui.Image> _raster(
    int width,
    int height,
    void Function(Canvas) draw,
  ) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    draw(canvas);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  Set<ui.Image> get _images => {
    for (final frame in [_frame, ..._past, ..._future])
      for (final layer in frame.layers)
        if (layer.image != null) layer.image!,
  };

  void _push(List<CanvasLayer> next, int selected, {int? w, int? h}) {
    final before = _images;
    if (_disposed) {
      for (final layer in next) {
        if (layer.image != null && !before.contains(layer.image)) {
          layer.image!.dispose();
        }
      }
      return;
    }
    _past.add(_frame);
    _future.clear();
    _frame = (
      width: w ?? width,
      height: h ?? height,
      layers: List.unmodifiable(next),
      index: selected,
    );
    while (_past.length > 1 &&
        (_past.length > 30 ||
            _images.fold<int>(0, (n, img) => n + img.width * img.height * 4) >
                _budget)) {
      _past.removeAt(0);
    }
    for (final image in before.difference(_images)) {
      image.dispose();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final image in _images) {
      image.dispose();
    }
  }

  void undo() {
    if (!canUndo) return;
    _future.add(_frame);
    _frame = _past.removeLast();
  }

  void redo() {
    if (!canRedo) return;
    _past.add(_frame);
    _frame = _future.removeLast();
  }

  void select(int i) =>
      _frame = (width: width, height: height, layers: layers, index: i);
  void update(CanvasLayer layer) =>
      _push(List.of(layers)..[index] = layer, index);
  void add(String name, {bool duplicate = false}) {
    if (!canAdd) return;
    final next = duplicate ? active.copyWith(name: name) : CanvasLayer(name);
    _push(List.of(layers)..insert(index + 1, next), index + 1);
  }

  Future<void> importLayer(Uint8List bytes, String name) async {
    if (!canAdd) return;
    final source = await InpaintCodec.decode(bytes);
    try {
      final target = applyBoxFit(
        BoxFit.contain,
        Size(source.width.toDouble(), source.height.toDouble()),
        bounds.size,
      );
      final image = await _raster(width, height, (c) {
        c.drawImageRect(
          source,
          Offset.zero & target.source,
          Alignment.center.inscribe(target.destination, bounds),
          Paint()..filterQuality = FilterQuality.high,
        );
      });
      _push(
        List.of(layers)..insert(index + 1, CanvasLayer(name, image: image)),
        index + 1,
      );
    } finally {
      source.dispose();
    }
  }

  void delete() {
    if (layers.length == 1) return;
    _push(List.of(layers)..removeAt(index), math.max(0, index - 1));
  }

  void reorder(int delta) {
    final target = index + delta;
    if (target < 0 || target >= layers.length) return;
    _push(
      List.of(layers)
        ..removeAt(index)
        ..insert(target, active),
      target,
    );
  }

  Future<void> mergeDown() async {
    if (index == 0 || !active.visible || !layers[index - 1].visible) return;
    final image = await _raster(width, height, (canvas) {
      layers[index - 1].paint(canvas, bounds);
      active.paint(canvas, bounds);
    });
    _push(
      List.of(layers)
        ..removeAt(index)
        ..[index - 1] = CanvasLayer(layers[index - 1].name, image: image),
      index - 1,
    );
  }

  void paint(Canvas canvas, {LayerOperation? preview, double? opacity}) {
    canvas.save();
    canvas.clipRect(bounds);
    for (final (i, layer) in layers.indexed) {
      final visible = i == index && opacity != null
          ? layer.copyWith(opacity: opacity)
          : layer;
      visible.paint(canvas, bounds, operation: i == index ? preview : null);
    }
    canvas.restore();
  }

  Future<void> commit(LayerOperation operation, {Path? clip}) async {
    if (!active.visible) return;
    final next = await _raster(width, height, (canvas) {
      if (active.image != null) {
        canvas.drawImage(active.image!, Offset.zero, Paint());
      }
      if (clip != null) canvas.clipPath(clip);
      operation(canvas, active.image);
    });
    update(active.copyWith(image: next));
  }

  Future<void> resize(int w, int h, Offset shift) async {
    if (!canFit(w, h, layers.length)) throw const FormatException();
    final next = <CanvasLayer>[];
    try {
      for (final layer in layers) {
        if (layer.image == null) {
          next.add(layer);
          continue;
        }
        final image = await _raster(
          w,
          h,
          (canvas) => canvas.drawImage(layer.image!, shift, Paint()),
        );
        next.add(layer.copyWith(image: image));
      }
    } catch (_) {
      for (final layer in next) {
        layer.image?.dispose();
      }
      rethrow;
    }
    _push(next, index, w: w, h: h);
  }

  Future<Color> pick(Offset at) async {
    final image = await _raster(1, 1, (canvas) {
      canvas.translate(-at.dx.floorToDouble(), -at.dy.floorToDouble());
      paint(canvas);
    });
    try {
      final bytes = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      final rgba = bytes!.getUint32(0);
      return Color(((rgba & 255) << 24) | (rgba >> 8));
    } finally {
      image.dispose();
    }
  }

  Future<Uint8List> png() async {
    final image = await _raster(width, height, paint);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw const FormatException();
      return Uint8List.sublistView(bytes);
    } finally {
      image.dispose();
    }
  }

  Future<void> editPixels({
    Offset? fill,
    Color? color,
    int tolerance = 0,
    Path? selection,
    double hue = 0,
    double saturation = 1,
    double brightness = 1,
  }) async {
    if (!active.visible || (fill != null && !bounds.contains(fill))) return;
    final data = await active.image?.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    Uint8List? mask;
    if (selection != null) {
      final image = await _raster(
        width,
        height,
        (canvas) => canvas.drawPath(selection, Paint()..isAntiAlias = false),
      );
      try {
        mask = Uint8List.sublistView((await image.toByteData())!);
      } finally {
        image.dispose();
      }
    }
    final rgba = await compute(_edit, (
      input: data == null
          ? Uint8List(width * height * 4)
          : Uint8List.sublistView(data),
      mask: mask,
      width: width,
      start: fill == null ? null : fill.dy.floor() * width + fill.dx.floor(),
      argb: color?.toARGB32() ?? 0,
      tolerance: tolerance,
      hue: hue,
      saturation: saturation,
      brightness: brightness,
    ));
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    final desc = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      final codec = await desc.instantiateCodec();
      try {
        update(active.copyWith(image: (await codec.getNextFrame()).image));
      } finally {
        codec.dispose();
      }
    } finally {
      desc.dispose();
      buffer.dispose();
    }
  }
}

typedef _PixelEdit = ({
  Uint8List input,
  Uint8List? mask,
  int width,
  int? start,
  int argb,
  int tolerance,
  double hue,
  double saturation,
  double brightness,
});

// Run flood fill and HSV conversion away from pointer and animation handling.
Uint8List _edit(_PixelEdit op) {
  final bytes = op.input;
  final length = bytes.length ~/ 4;
  final start = op.start;
  if (start != null) {
    final target = [for (var i = 0; i < 4; i++) bytes[start * 4 + i]];
    final queue = Uint32List(length);
    final visited = Uint8List(length);
    var head = 0, tail = 0;
    void visit(int pos) {
      if (visited[pos] != 0) return;
      visited[pos] = 1;
      final i = pos * 4;
      if (op.mask?[i + 3] == 0) return;
      for (var j = 0; j < 4; j++) {
        if ((bytes[i + j] - target[j]).abs() > op.tolerance) return;
      }
      bytes[i] = op.argb >> 16;
      bytes[i + 1] = op.argb >> 8;
      bytes[i + 2] = op.argb;
      bytes[i + 3] = op.argb >> 24;
      queue[tail++] = pos;
    }

    visit(start);
    while (head < tail) {
      final pos = queue[head++];
      if (pos % op.width != 0) visit(pos - 1);
      if ((pos + 1) % op.width != 0) visit(pos + 1);
      if (pos >= op.width) visit(pos - op.width);
      if (pos + op.width < length) visit(pos + op.width);
    }
  }
  // The raw ImageDescriptor expects premultiplied RGBA.
  for (var i = 0; i < bytes.length; i += 4) {
    final alpha = bytes[i + 3];
    if (alpha == 0) continue;
    if (start == null && op.mask?[i + 3] != 0) {
      final hsv = HSVColor.fromColor(
        Color.fromARGB(alpha, bytes[i], bytes[i + 1], bytes[i + 2]),
      );
      final color = hsv
          .withHue((hsv.hue + op.hue) % 360)
          .withSaturation((hsv.saturation * op.saturation).clamp(0.0, 1.0))
          .withValue((hsv.value * op.brightness).clamp(0.0, 1.0))
          .toColor()
          .toARGB32();
      bytes[i] = color >> 16;
      bytes[i + 1] = color >> 8;
      bytes[i + 2] = color;
    }
    if (alpha != 255) {
      for (var n = i; n < i + 3; n++) {
        bytes[n] = (bytes[n] * alpha + 127) ~/ 255;
      }
    }
  }
  return bytes;
}
