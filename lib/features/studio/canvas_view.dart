part of 'canvas_editor_dialog.dart';

extension _CanvasView on _CanvasEditorState {
  Offset get _center => viewport.center(Offset.zero);
  double get _ratio =>
      math.max(
        .0001,
        math.min(
          (viewport.width - 24) / doc.width,
          (viewport.height - 24) / doc.height,
        ),
      ) *
      zoom;
  Rect get _frame => Rect.fromCenter(
    center: _center + pan,
    width: doc.width * _ratio,
    height: doc.height * _ratio,
  );
  Offset _point(Offset p) => (p - _frame.topLeft) / _ratio;
  void resetView() {
    zoom = 1;
    pan = Offset.zero;
    cursor = null;
  }

  void _view(double next, Offset shift) {
    final dx = (next - 1) * viewport.width / 2;
    final dy = (next - 1) * viewport.height / 2;
    refresh(() {
      zoom = next;
      pan = Offset(shift.dx.clamp(-dx, dx), shift.dy.clamp(-dy, dy));
    });
  }

  void magnify(double factor, [Offset? anchor]) {
    final at = anchor ?? _center;
    final next = (zoom * factor).clamp(1.0, 24.0);
    _view(next, at - _center - (at - _center - pan) * (next / zoom));
  }

  double _pressure(PointerEvent e) =>
      pressure && e.kind == PointerDeviceKind.stylus && e.pressureMax > 0
      ? (e.pressure / e.pressureMax).clamp(.08, 1.0)
      : 1;

  void _down(PointerDownEvent e) {
    if (busy) return;
    focus.requestFocus();
    pointers[e.pointer] = e.localPosition;
    if (pointers.length > 1) {
      if (pointers.length == 2) {
        final pts = pointers.values.toList();
        initialZoom = zoom;
        pinchDistance = math.max(1, (pts[0] - pts[1]).distance);
        origin = (pts[0] + pts[1]) / 2 - _center - pan;
        refresh(() {
          pinch = true;
          start = null;
          stroke = null;
          if (tool == CanvasTool.select || tool == CanvasTool.lasso) {
            selection = null;
          }
        });
      }
      return;
    }
    if (pinch) return;
    message = null;
    final at = _point(e.localPosition);
    last = e.localPosition;
    moving = tool == CanvasTool.pan || (e.buttons & kMiddleMouseButton) != 0;
    if (moving) return;
    if (!doc.bounds.contains(at) && transform == null) return;
    start = at;
    final kb = HardwareKeyboard.instance;
    pickOnce =
        tool == CanvasTool.picker ||
        (DesktopPlatform.isMacOS ? kb.isMetaPressed : kb.isControlPressed);
    if (pickOnce) return;
    if (!doc.active.visible) {
      start = null;
      refresh(() => message = t('先显示当前图层。', 'Show the active layer first.'));
      return;
    }
    if (tool == CanvasTool.clone && (cloneSource == null || kb.isAltPressed)) {
      start = null;
      refresh(() => cloneSource = at);
      return;
    }
    final tx = transform;
    if (tx != null) {
      transformStart = tx.translation;
      initialX = tx.scaleX;
      initialY = tx.scaleY;
      final corner = tx.region.getBounds().bottomRight - tx.center;
      final grip =
          tx.center +
          tx.translation +
          _rotate(Offset(corner.dx * initialX, corner.dy * initialY), tx.angle);
      resizeHandle = (at - grip).distance * _ratio < 16;
      return;
    }
    refresh(() {
      cursor = at;
      if (tool == CanvasTool.select || tool == CanvasTool.lasso) {
        selection = Path()..moveTo(at.dx, at.dy);
      } else if (tool != CanvasTool.fill) {
        stroke = CanvasStroke(
          tool: tool,
          color: color,
          size: diameter,
          tip: tip,
          intensity: intensity,
          source: cloneSource,
        )..samples.add((at, _pressure(e)));
      }
    });
  }

  Offset _rotate(Offset p, double angle) => Offset(
    p.dx * math.cos(angle) - p.dy * math.sin(angle),
    p.dy * math.cos(angle) + p.dx * math.sin(angle),
  );

  void _move(PointerMoveEvent e) {
    if (!pointers.containsKey(e.pointer)) return;
    final pos = e.localPosition;
    pointers[e.pointer] = pos;
    if (pinch) {
      if (pointers.length != 2) return;
      final pts = pointers.values.toList();
      final next = (initialZoom * (pts[0] - pts[1]).distance / pinchDistance)
          .clamp(1.0, 24.0);
      _view(
        next,
        (pts[0] + pts[1]) / 2 - _center - origin * (next / initialZoom),
      );
      return;
    }
    if (moving) {
      _view(zoom, pan + pos - last!);
      last = pos;
      return;
    }
    if (start == null || pickOnce || busy) return;
    final at = _point(pos);
    refresh(() {
      cursor = at;
      final tx = transform;
      if (tx != null) {
        if (!resizeHandle) {
          tx.translation = transformStart + at - start!;
        } else {
          final kb = HardwareKeyboard.instance;
          final shift =
              _rotate(at - start!, -tx.angle) * (kb.isAltPressed ? 2 : 1);
          final b = tx.region.getBounds();
          tx.scaleX = (initialX + shift.dx / b.width).clamp(.05, 5.0);
          tx.scaleY = kb.isShiftPressed
              ? tx.scaleX
              : (initialY + shift.dy / b.height).clamp(.05, 5.0);
          final offset = Offset(
            (tx.scaleX - initialX) * b.width / 2,
            (tx.scaleY - initialY) * b.height / 2,
          );
          tx.translation = kb.isAltPressed
              ? transformStart
              : transformStart + _rotate(offset, tx.angle);
        }
      } else if (tool == CanvasTool.select) {
        selection = Path()
          ..addRect(Rect.fromPoints(start!, at).intersect(doc.bounds));
      } else if (tool == CanvasTool.lasso) {
        selection!.lineTo(
          at.dx.clamp(0, doc.width.toDouble()),
          at.dy.clamp(0, doc.height.toDouble()),
        );
      } else {
        stroke?.samples.add((at, _pressure(e)));
      }
    });
  }

  void _up(PointerEvent e) {
    if (pointers.remove(e.pointer) == null) return;
    if (pointers.isNotEmpty) return;
    final active = start;
    start = null;
    final drawn = stroke;
    stroke = null;
    cursor = null;
    if (pinch || moving || active == null || e is PointerCancelEvent) {
      moving = pinch = false;
      refresh();
      return;
    }
    if (pickOnce) {
      run(() async {
        final sample = await doc.pick(active);
        color = sample.withValues(alpha: 1);
        if (tool == CanvasTool.picker) tool = CanvasTool.draw;
      });
    } else if (drawn != null) {
      run(() => doc.commit(drawn.draw, clip: selection));
    } else if (tool == CanvasTool.fill) {
      run(
        () => doc.editPixels(
          fill: active,
          color: color,
          tolerance: tolerance.round(),
          selection: selection,
        ),
      );
    } else if (tool == CanvasTool.select || tool == CanvasTool.lasso) {
      selection?.close();
      if (selection?.getBounds().isEmpty != false) selection = null;
      refresh();
    } else {
      refresh();
    }
  }

  Widget paper() => LayoutBuilder(
    builder: (context, box) {
      viewport = box.biggest;
      final live = stroke;
      final clip = selection;
      LayerOperation? overlay = transform?.draw;
      if (live != null) {
        overlay = (canvas, image) {
          if (clip != null) canvas.clipPath(clip);
          live.draw(canvas, image);
        };
      }
      return ClipRect(
        child: MouseRegion(
          cursor: tool == CanvasTool.pan
              ? SystemMouseCursors.grab
              : SystemMouseCursors.precise,
          onHover: (e) => refresh(() => cursor = _point(e.localPosition)),
          onExit: (_) => refresh(() => cursor = null),
          child: Listener(
            key: const ValueKey('canvas-paper'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _up,
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver.register(e, (_) {
                  if (mounted && pointers.isEmpty) {
                    magnify(math.exp(-e.scrollDelta.dy / 300), e.localPosition);
                  }
                });
              }
            },
            child: CustomPaint(
              size: box.biggest,
              painter: _Paper(
                doc: doc,
                frame: _frame,
                preview: overlay,
                selection: selection,
                transform: transform,
                source: tool == CanvasTool.clone ? cloneSource : null,
                hover:
                    const [
                      CanvasTool.draw,
                      CanvasTool.erase,
                      CanvasTool.clone,
                      CanvasTool.blur,
                    ].contains(tool)
                    ? cursor
                    : null,
                diameter: diameter,
                opacity: layerOpacity,
                backdrop: StudioPalette.of(context).canvasBg,
                isDark: Theme.of(context).brightness == Brightness.dark,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _Paper extends CustomPainter {
  const _Paper({
    required this.doc,
    required this.frame,
    required this.preview,
    required this.selection,
    required this.transform,
    required this.source,
    required this.hover,
    required this.diameter,
    required this.opacity,
    required this.backdrop,
    required this.isDark,
  });
  final CanvasDocument doc;
  final Rect frame;
  final LayerOperation? preview;
  final Path? selection;
  final CanvasTransform? transform;
  final Offset? source, hover;
  final double diameter;
  final double? opacity;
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
    final view = Offset.zero & size;
    final p = Paint()..color = backdrop;
    canvas.drawRect(view, p);
    canvas.save();
    canvas.clipRect(frame);
    canvas.drawRect(
      view,
      p..color = isDark ? const Color(0xff2c3040) : const Color(0xffe6e8ee),
    );
    p.color = isDark ? const Color(0xff232634) : const Color(0xffd2d6e0);
    canvas.drawPath(_checkerPath(size), p);
    canvas.restore();
    final ratio = frame.width / doc.width;
    canvas.save();
    canvas.translate(frame.left, frame.top);
    canvas.scale(ratio);
    canvas.saveLayer(doc.bounds, Paint());
    doc.paint(canvas, preview: preview, opacity: opacity);
    canvas.restore();
    final area = transform?.region ?? selection;
    if (area != null) {
      canvas.save();
      transform?.apply(canvas);
      p.style = PaintingStyle.stroke;
      canvas.drawPath(
        area,
        p
          ..color = Colors.black
          ..strokeWidth = 3 / ratio,
      );
      canvas.drawPath(
        area,
        p
          ..color = const Color(0xff6ce2ff)
          ..strokeWidth = 1.5 / ratio,
      );
      if (transform != null) {
        canvas.drawCircle(
          area.getBounds().bottomRight,
          7 / ratio,
          p..style = PaintingStyle.fill,
        );
      }
      canvas.restore();
    }
    p.style = PaintingStyle.stroke;
    if (source != null) {
      canvas.drawCircle(
        source!,
        8 / ratio,
        p
          ..color = const Color(0xffff6644)
          ..strokeWidth = 2 / ratio,
      );
    }
    if (hover != null) {
      canvas.drawCircle(
        hover!,
        diameter / 2,
        p
          ..color = const Color(0x99111111)
          ..strokeWidth = 2 / ratio,
      );
      canvas.drawCircle(
        hover!,
        diameter / 2,
        p
          ..color = Colors.white
          ..strokeWidth = 1 / ratio,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Paper oldDelegate) => true;
}
