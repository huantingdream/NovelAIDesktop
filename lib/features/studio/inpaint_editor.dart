import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/desktop_platform.dart';
import '../../core/services/inpaint_codec.dart';
import '../../core/theme/app_theme.dart';

class InpaintEditorController extends ChangeNotifier {
  _InpaintEditorState? _state;
  (int, int)? get requestSize {
    final layout = _state?._layout;
    return layout == null ? null : (layout.width, layout.height);
  }

  bool get hasEdits {
    final state = _state;
    if (state == null) return false;
    return state._undo.isNotEmpty ||
        !state._mask.path.getBounds().isEmpty ||
        state._margins.any((m) => m != 0);
  }

  Future<InpaintCanvas> render() async {
    final state = _state;
    final layout = state?._layout;
    if (state == null || layout == null) {
      throw FormatException(
        state?.widget.zh == false ? 'Wait for the image to load.' : '请等待图片载入。',
      );
    }
    return InpaintCodec.prepare(
      bytes: state.widget.bytes,
      layout: layout,
      painted: state._mask.path,
      zh: state.widget.zh,
    );
  }

  void _changed() {
    if (_state != null) notifyListeners();
  }

  @override
  void dispose() {
    _state = null;
    super.dispose();
  }
}

class InpaintEditor extends StatefulWidget {
  const InpaintEditor({
    super.key,
    required this.bytes,
    required this.zh,
    required this.outpaint,
    required this.controller,
  });

  final Uint8List bytes;
  final bool zh;
  final bool outpaint;
  final InpaintEditorController controller;

  @override
  State<InpaintEditor> createState() => _InpaintEditorState();
}

enum _Tool { brush, erase, rectangle, pan }

// One byte per 8x8 cell keeps undo snapshots small even for large sources.
// The editor and the local composite use the exact same selection path.
class _Mask {
  _Mask(int w, int h) : cols = (w + 7) ~/ 8, rows = (h + 7) ~/ 8 {
    cells = Uint8List(cols * rows);
  }
  final int cols;
  final int rows;
  late Uint8List cells;
  Path? _cached;
  Path get path => _cached ??= InpaintCodec.cellPath(cells, cols, rows);

  void replace(Uint8List next) {
    cells = next;
    _cached = null;
  }

  void draw(Offset a, Offset b, _Tool tool, double diameter) {
    final rect = tool == _Tool.rectangle;
    final radius = rect ? 0.0 : diameter / 2;
    final bounds = Rect.fromPoints(a, b).inflate(radius);
    final left = math.max(0, (bounds.left / 8).floor());
    final right = math.min(cols - 1, (bounds.right / 8).floor());
    final top = math.max(0, (bounds.top / 8).floor());
    final bottom = math.min(rows - 1, (bounds.bottom / 8).floor());
    final d = b - a;
    final len = d.distanceSquared;
    for (var y = top; y <= bottom; y++) {
      for (var x = left; x <= right; x++) {
        if (!rect) {
          final dx = x * 8 + 4 - a.dx;
          final dy = y * 8 + 4 - a.dy;
          final t = len == 0
              ? 0.0
              : ((dx * d.dx + dy * d.dy) / len).clamp(0.0, 1.0);
          final rx = dx - t * d.dx;
          final ry = dy - t * d.dy;
          if (rx * rx + ry * ry > radius * radius) continue;
        }
        cells[y * cols + x] = tool == _Tool.erase ? 0 : 1;
      }
    }
    _cached = null;
  }
}

typedef _Snapshot = ({Uint8List cells, List<int> margins});

class _InpaintEditorState extends State<InpaintEditor> {
  ui.Image? _image;
  late _Mask _mask;
  bool _failed = false;
  _Tool _tool = _Tool.brush;
  double _brush = 64;
  bool _focus = false;
  double _padding = 128;
  int _side = 2;
  // left, top, right, bottom
  List<int> _margins = [0, 0, 0, 0];
  final _undo = <_Snapshot>[];
  final _redo = <_Snapshot>[];
  _Snapshot? _before;
  Offset? _start;
  Offset? _last;
  final ValueNotifier<Offset?> _hover = ValueNotifier(null);
  double _zoom = 1;
  double _startZoom = 1;
  Offset _pan = Offset.zero;
  Offset _panOrigin = Offset.zero;
  Size _viewport = Size.zero;
  bool _moving = false;
  int _loadId = 0;

  String _t(String zh, String en) => widget.zh ? zh : en;

  InpaintLayout? get _layout {
    final image = _image;
    if (image == null) return null;
    final box = _mask.path.getBounds();
    return InpaintLayout(
      sourceWidth: image.width,
      sourceHeight: image.height,
      left: _margins[0],
      top: _margins[1],
      right: _margins[2],
      bottom: _margins[3],
      focus: _focus && !box.isEmpty ? box.inflate(_padding) : null,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
    _load();
  }

  @override
  void didUpdateWidget(InpaintEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller._state = null;
      widget.controller._state = this;
    }
    if (widget.bytes != oldWidget.bytes ||
        widget.outpaint != oldWidget.outpaint) {
      _load();
    }
  }

  @override
  void dispose() {
    if (widget.controller._state == this) widget.controller._state = null;
    _hover.dispose();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final ticket = ++_loadId;
    _image?.dispose();
    _image = null;
    _failed = false;
    _focus = false;
    _undo.clear();
    _redo.clear();
    _before = null;
    _start = null;
    _margins = [0, 0, widget.outpaint ? 128 : 0, 0];
    _resetView();
    final ui.Image next;
    try {
      next = await InpaintCodec.decode(widget.bytes);
    } catch (_) {
      if (mounted && ticket == _loadId) setState(() => _failed = true);
      return;
    }
    if (!mounted || ticket != _loadId) {
      next.dispose();
      return;
    }
    setState(() {
      _image = next;
      _mask = _Mask(next.width, next.height);
      _brush = ((math.min(next.width, next.height) / 80).round() * 8.0).clamp(
        16,
        96,
      );
    });
    widget.controller._changed();
  }

  _Snapshot _snapshot() =>
      (cells: Uint8List.fromList(_mask.cells), margins: List.of(_margins));
  void _restore(_Snapshot saved) {
    _mask.replace(saved.cells);
    _margins = saved.margins;
  }

  void _commit() {
    final saved = _before;
    _before = null;
    if (saved == null) return;
    setState(() {
      _undo.add(saved);
      if (_undo.length > 40) _undo.removeAt(0);
      _redo.clear();
    });
    widget.controller._changed();
  }

  void _history(bool redo) {
    setState(() {
      (redo ? _undo : _redo).add(_snapshot());
      _restore((redo ? _redo : _undo).removeLast());
    });
    widget.controller._changed();
  }

  void _clear() {
    if (_mask.path.getBounds().isEmpty && _margins.every((v) => v == 0)) return;
    _before = _snapshot();
    _mask.replace(Uint8List(_mask.cells.length));
    _margins = [0, 0, 0, 0];
    _commit();
  }

  bool get _isEditingText =>
      FocusManager.instance.primaryFocus?.context?.widget is EditableText;

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final mod = DesktopPlatform.isMacOS
        ? HardwareKeyboard.instance.isMetaPressed
        : HardwareKeyboard.instance.isControlPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (mod && key == LogicalKeyboardKey.keyZ) {
      if (shift) {
        if (_redo.isNotEmpty) _history(true);
      } else {
        if (_undo.isNotEmpty) _history(false);
      }
      return KeyEventResult.handled;
    }
    if (!DesktopPlatform.isMacOS && mod && key == LogicalKeyboardKey.keyY) {
      if (_redo.isNotEmpty) _history(true);
      return KeyEventResult.handled;
    }
    if (_isEditingText || mod) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.bracketLeft) {
      setState(() => _brush = (_brush - 8).clamp(8, 256));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketRight) {
      setState(() => _brush = (_brush + 8).clamp(8, 256));
      return KeyEventResult.handled;
    }
    final nextTool = switch (key) {
      LogicalKeyboardKey.keyB => _Tool.brush,
      LogicalKeyboardKey.keyE => _Tool.erase,
      LogicalKeyboardKey.keyR => _Tool.rectangle,
      LogicalKeyboardKey.keyH => _Tool.pan,
      _ => null,
    };
    if (nextTool != null && (!widget.outpaint || nextTool != _Tool.rectangle)) {
      setState(() => _tool = nextTool);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _resetView() {
    _zoom = 1;
    _pan = Offset.zero;
    _hover.value = null;
  }

  Offset get _centre => _viewport.center(Offset.zero);
  Rect _frame(InpaintLayout layout) {
    if (_viewport.width <= 12 || _viewport.height <= 12) return Rect.zero;
    final scale = math.max(
      0.0001,
      math.min(
        (_viewport.width - 12) / layout.outputWidth,
        (_viewport.height - 12) / layout.outputHeight,
      ),
    );
    return Rect.fromCenter(
      center: _centre + _pan,
      width: layout.outputWidth * scale * _zoom,
      height: layout.outputHeight * scale * _zoom,
    );
  }

  void _setView(double zoom, Offset pan) {
    final dx = _viewport.width * (zoom - 1) / 2;
    final dy = _viewport.height * (zoom - 1) / 2;
    setState(() {
      _zoom = zoom;
      _pan = Offset(pan.dx.clamp(-dx, dx), pan.dy.clamp(-dy, dy));
    });
  }

  void _magnify(double factor, Offset pivot) {
    final zoom = (_zoom * factor).clamp(1.0, 20.0);
    _setView(
      zoom,
      pivot - _centre - ((pivot - _centre - _pan) * (zoom / _zoom)),
    );
  }

  Offset _point(Offset pos) {
    final layout = _layout!;
    final frame = _frame(layout);
    if (frame.isEmpty || frame.width <= 0) return Offset.zero;
    return (pos - frame.topLeft) * (layout.outputWidth / frame.width) -
        layout.source.topLeft;
  }

  void _begin(Offset pos, int count) {
    _moving = _tool == _Tool.pan || count > 1;
    _panOrigin = pos - _centre - _pan;
    _startZoom = _zoom;
    if (_moving) return;
    final point = _point(pos);
    final src = _layout!.source;
    if (!(Offset.zero & src.size).contains(point)) return;
    _before = _snapshot();
    _start = _last = point;
    setState(() => _mask.draw(point, point, _tool, _brush));
  }

  void _update(ScaleUpdateDetails details) {
    final pos = details.localFocalPoint;
    if (details.pointerCount > 1 && !_moving) {
      if (_before != null) _restore(_before!);
      _start = null;
      _before = null;
      _begin(pos, 2);
    }
    if (_moving) {
      final zoom = (_startZoom * details.scale).clamp(1.0, 20.0);
      _setView(zoom, pos - _centre - _panOrigin * (zoom / _startZoom));
      return;
    }
    if (_start == null) return;
    final point = _point(pos);
    setState(() {
      if (_tool == _Tool.rectangle) {
        _mask.replace(Uint8List.fromList(_before!.cells));
      }
      _mask.draw(
        _tool == _Tool.rectangle ? _start! : _last!,
        point,
        _tool,
        _brush,
      );
      _last = point;
      _hover.value = pos;
    });
  }

  void _end() {
    _start = null;
    _moving = false;
    _commit();
  }

  Widget _canvas(InpaintLayout layout) => LayoutBuilder(
    builder: (context, box) {
      _viewport = box.biggest;
      final frame = _frame(layout);
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: MouseRegion(
          cursor: _tool == _Tool.pan
              ? SystemMouseCursors.grab
              : SystemMouseCursors.precise,
          onHover: (e) => _hover.value = e.localPosition,
          onExit: (_) => _hover.value = null,
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver.register(event, (
                  _,
                ) {
                  _magnify(
                    math.exp(-event.scrollDelta.dy / 300),
                    event.localPosition,
                  );
                });
              }
            },
            child: GestureDetector(
              key: const ValueKey('inpaint-canvas'),
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onTapUp: (event) {
                _begin(event.localPosition, 1);
                _end();
              },
              onScaleStart: (d) => _begin(d.localFocalPoint, d.pointerCount),
              onScaleUpdate: _update,
              onScaleEnd: (_) => _end(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _Preview(
                        source: _image!,
                        layout: layout,
                        frame: frame,
                        selection: layout.selection(_mask.path),
                        focus: _focus,
                        backdrop:
                            Theme.of(context)
                                .extension<StudioPalette>()
                                ?.canvasBg ??
                            const Color(0xff14151b),
                        isDark: Theme.of(context).brightness == Brightness.dark,
                      ),
                      size: box.biggest,
                    ),
                  ),
                  if (_tool == _Tool.brush || _tool == _Tool.erase)
                    IgnorePointer(
                      child: ValueListenableBuilder<Offset?>(
                        valueListenable: _hover,
                        builder: (_, cursor, _) => CustomPaint(
                          painter: _CursorPainter(
                            cursor: cursor,
                            frame: frame,
                            radius: frame.isEmpty
                                ? 0
                                : _brush * frame.width / layout.outputWidth / 2,
                          ),
                          size: box.biggest,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _button(
    IconData icon,
    String hint,
    VoidCallback? press, {
    bool selected = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 36,
      child: IconButton(
        tooltip: hint,
        onPressed: press,
        style: IconButton.styleFrom(
          backgroundColor: selected
              ? colors.primary.withValues(alpha: .16)
              : colors.primary.withValues(alpha: 0),
          foregroundColor: selected ? colors.primary : colors.onSurfaceVariant,
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
        icon: Icon(icon, size: 18),
      ),
    );
  }

  Widget _tools() {
    Widget tool(_Tool mode, IconData icon, String hint) => _button(
      icon,
      hint,
      () => setState(() => _tool = mode),
      selected: _tool == mode,
    );
    return Row(
      children: [
        tool(_Tool.brush, Icons.brush_outlined, _t('画笔', 'Brush')),
        tool(_Tool.erase, Icons.auto_fix_normal_outlined, _t('擦除', 'Erase')),
        tool(_Tool.rectangle, Icons.crop_free, _t('矩形选区', 'Rectangle')),
        tool(_Tool.pan, Icons.pan_tool_outlined, _t('平移', 'Pan')),
        if (!widget.outpaint)
          _button(
            Icons.center_focus_strong,
            _t('聚焦重绘', 'Focused inpainting'),
            () {
              setState(() => _focus = !_focus);
              widget.controller._changed();
            },
            selected: _focus,
          ),
        const Spacer(),
        Container(
          width: 1,
          height: 18,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          color:
              Theme.of(context).extension<StudioPalette>()?.hairline ??
              Theme.of(context).colorScheme.outlineVariant,
        ),
        _button(
          Icons.undo_rounded,
          _t('撤销', 'Undo'),
          _undo.isEmpty ? null : () => _history(false),
        ),
        _button(
          Icons.redo_rounded,
          _t('重做', 'Redo'),
          _redo.isEmpty ? null : () => _history(true),
        ),
        _button(
          Icons.delete_sweep_outlined,
          _t('清空选区', 'Clear mask'),
          (_mask.path.getBounds().isEmpty && _margins.every((v) => v == 0))
              ? null
              : _clear,
        ),
      ],
    );
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    double step,
    ValueChanged<double> change, {
    bool history = false,
  }) {
    return SizedBox(
      height: 32,
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Expanded(
            child: Slider(
              min: min,
              max: max,
              value: value,
              divisions: ((max - min) / step).round(),
              onChangeStart: history ? (_) => _before = _snapshot() : null,
              onChanged: change,
              onChangeEnd: history ? (_) => _commit() : null,
            ),
          ),
          Text('${value.round()} px', style: StudioFonts.monoStyle(size: 11)),
        ],
      ),
    );
  }

  Widget _expansion() {
    final names = [
      _t('左', 'Left'),
      _t('上', 'Top'),
      _t('右', 'Right'),
      _t('下', 'Bottom'),
    ];
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            for (var i = 0; i < 4; i++)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i < 3 ? 6 : 0),
                  child: OutlinedButton(
                    key: ValueKey('expand-$i'),
                    onPressed: () => setState(() => _side = i),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: _side == i
                          ? colors.primary
                          : colors.onSurfaceVariant,
                      backgroundColor: _side == i
                          ? colors.primary.withValues(alpha: .14)
                          : (Theme.of(context)
                                    .extension<StudioPalette>()
                                    ?.inputBg ??
                                colors.surfaceContainerLow),
                      side: BorderSide(
                        color: _side == i
                            ? colors.primary
                            : (Theme.of(context)
                                      .extension<StudioPalette>()
                                      ?.hairline ??
                                  colors.outlineVariant),
                      ),
                    ),
                    child: FittedBox(
                      child: Text(
                        '${names[i]} +${_margins[i]}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        _slider(_t('扩展', 'Expand'), _margins[_side].toDouble(), 0, 1024, 64, (
          v,
        ) {
          setState(() => _margins[_side] = v.round());
          widget.controller._changed();
        }, history: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = _layout;
    if (layout == null) {
      return Center(
        child: _failed
            ? Text(
                _t(
                  '无法载入图片，请使用边长不超过 4096 像素的图片。',
                  'Choose an image up to 4096 pixels per side.',
                ),
              )
            : const CircularProgressIndicator(),
      );
    }
    final empty =
        _mask.path.getBounds().isEmpty && _margins.every((v) => v == 0);
    final status = empty
        ? _t('涂抹或框选要重绘的区域', 'Paint or draw a rectangle')
        : '${layout.outputWidth} × ${layout.outputHeight}';
    return Focus(
      onKeyEvent: _handleKeyEvent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 36,
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  // Keep the divider and its margins inside the scroll extent.
                  width: math.max(
                    (widget.outpaint ? 7 : 8) * 36.0 + 13,
                    box.maxWidth,
                  ),
                  child: _tools(),
                ),
              ),
            ),
          ),
          _slider(
            _t('笔刷', 'Brush'),
            _brush,
            16,
            320,
            8,
            (v) => setState(() => _brush = v),
          ),
          if (widget.outpaint) _expansion(),
          if (_focus)
            _slider(_t('聚焦 · 上下文', 'Focus padding'), _padding, 64, 512, 32, (
              v,
            ) {
              setState(() => _padding = v);
              widget.controller._changed();
            }),
          Expanded(child: _canvas(layout)),
          Row(
            children: [
              Expanded(
                child: Text(
                  status,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ),
              _button(
                Icons.remove,
                _t('缩小', 'Zoom out'),
                _zoom <= 1 ? null : () => _magnify(.8, _centre),
              ),
              Tooltip(
                message: _t('重置视图', 'Reset view'),
                child: TextButton(
                  onPressed: () => setState(_resetView),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(50, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    '${(_zoom * 100).round()}%',
                    style: StudioFonts.monoStyle(size: 11),
                  ),
                ),
              ),
              _button(
                Icons.add,
                _t('放大', 'Zoom in'),
                _zoom >= 20 ? null : () => _magnify(1.25, _centre),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CursorPainter extends CustomPainter {
  const _CursorPainter({
    required this.cursor,
    required this.frame,
    required this.radius,
  });

  final Offset? cursor;
  final Rect frame;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final point = cursor;
    if (point == null || !frame.contains(point)) return;
    final paint = Paint()..style = PaintingStyle.stroke;
    canvas.drawCircle(
      point,
      radius,
      paint
        ..color = const Color(0x88000000)
        ..strokeWidth = 3,
    );
    canvas.drawCircle(
      point,
      radius,
      paint
        ..color = const Color(0xffffffff)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_CursorPainter oldDelegate) =>
      oldDelegate.cursor != cursor ||
      oldDelegate.frame != frame ||
      oldDelegate.radius != radius;
}

class _Preview extends CustomPainter {
  const _Preview({
    required this.source,
    required this.layout,
    required this.frame,
    required this.selection,
    required this.focus,
    required this.backdrop,
    required this.isDark,
  });
  final ui.Image source;
  final InpaintLayout layout;
  final Rect frame;
  final Path selection;
  final bool focus;
  final Color backdrop;
  final bool isDark;

  static int _cachedW = 0;
  static int _cachedH = 0;
  static Path? _cachedChecker;

  static Path _checkerPath(Size size) {
    final w = size.width.ceil();
    final h = size.height.ceil();
    if (_cachedChecker != null && _cachedW == w && _cachedH == h) {
      return _cachedChecker!;
    }
    final path = Path();
    for (var y = 0.0; y < h; y += 10) {
      for (var x = y % 20; x < w; x += 20) {
        path.addRect(Rect.fromLTWH(x, y, 10, 10));
      }
    }
    _cachedW = w;
    _cachedH = h;
    _cachedChecker = path;
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    final paint = Paint()..color = backdrop;
    canvas.drawRect(area, paint);
    if (frame.isEmpty) return;
    canvas.save();
    canvas.clipRect(frame);
    paint.color = isDark ? const Color(0xff232634) : const Color(0xffd2d6e0);
    canvas.drawPath(_checkerPath(size), paint);
    final scale = frame.width / layout.outputWidth;
    canvas.translate(frame.left, frame.top);
    canvas.scale(scale);
    canvas.drawImage(
      source,
      layout.source.topLeft,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.drawPath(selection, paint..color = const Color(0x804c9fff));
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1 / scale
      ..color = const Color(0x99ffffff);
    canvas.drawRect(layout.source, paint);
    if (focus && !selection.getBounds().isEmpty) {
      canvas.drawRect(
        layout.crop,
        paint
          ..color = const Color(0xffffdd86)
          ..strokeWidth = 2 / scale,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Preview oldDelegate) =>
      oldDelegate.source != source ||
      oldDelegate.layout != layout ||
      oldDelegate.frame != frame ||
      oldDelegate.selection != selection ||
      oldDelegate.focus != focus ||
      oldDelegate.backdrop != backdrop ||
      oldDelegate.isDark != isDark;
}
