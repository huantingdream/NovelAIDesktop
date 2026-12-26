import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/desktop_platform.dart';

class GallerySweepTile extends StatelessWidget {
  const GallerySweepTile({super.key, required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) => MetaData(
    metaData: _TileId(id),
    behavior: HitTestBehavior.opaque,
    child: RepaintBoundary(child: child),
  );
}

class _TileId {
  const _TileId(this.value);
  final String value;
}

/// A stroke paints every thumbnail it crosses with the first one's new state.
/// Hit-testing the actual grid also handles date headers and variable columns.
class GallerySweep extends StatefulWidget {
  const GallerySweep({
    super.key,
    required this.controller,
    required this.enabled,
    required this.selected,
    required this.onChange,
    required this.child,
  });

  final ScrollController controller;
  final bool enabled;
  final Set<String> selected;
  final void Function(Set<String> ids, bool select) onChange;
  final Widget child;

  @override
  State<GallerySweep> createState() => _GallerySweepState();
}

class _GallerySweepState extends State<GallerySweep> {
  final _visited = <String>{};
  Offset? _previous;
  bool _select = true;
  Timer? _autoScroll;
  double _step = 0;

  String? _tileAt(RenderBox box, Offset local) {
    if (!box.size.contains(local)) return null;
    final result = BoxHitTestResult();
    box.hitTest(result, position: local);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is _TileId) {
        return (target.metaData as _TileId).value;
      }
    }
    return null;
  }

  void _start(Offset local) {
    _stop();
    if (!widget.enabled) return;
    final first = _tileAt(context.findRenderObject()! as RenderBox, local);
    if (first == null) return;
    _select = !widget.selected.contains(first);
    _visited.add(first);
    _previous = local;
    widget.onChange({first}, _select);
  }

  void _move(Offset local) {
    final from = _previous;
    if (from == null || !widget.enabled) return;
    final box = context.findRenderObject()! as RenderBox;
    // A fast pointer may jump over several tiles between two events.
    final delta = local - from;
    final count = (delta.distance / 10).ceil().clamp(1, 1024);
    final hits = <String>{};
    for (var i = 1; i <= count; i++) {
      final id = _tileAt(box, from + delta * (i / count));
      if (id != null && _visited.add(id)) hits.add(id);
    }
    _previous = local;
    if (hits.isNotEmpty) widget.onChange(hits, _select);
    final h = box.size.height;
    _step = local.dy < 28
        ? -12
        : local.dy > h - 28
        ? 12
        : 0;
    if (_step == 0 || local.dx < 0 || local.dx >= box.size.width) {
      _stopScrolling();
    } else {
      _autoScroll ??= Timer.periodic(const Duration(milliseconds: 24), _scroll);
    }
  }

  void _scroll(Timer timer) {
    final controller = widget.controller;
    if (!widget.enabled || controller.positions.length != 1) {
      return _stopScrolling();
    }
    final pos = controller.position;
    final next = (pos.pixels + _step).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if (next == pos.pixels) return _stopScrolling();
    controller.jumpTo(next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final point = _previous;
      if (!mounted || point == null || !timer.isActive) return;
      final box = context.findRenderObject()! as RenderBox;
      if (!box.hasSize || box.size.height < 1) return _stopScrolling();
      _move(Offset(point.dx, point.dy.clamp(0, box.size.height - 1)));
    });
  }

  void _stopScrolling() {
    _autoScroll?.cancel();
    _autoScroll = null;
  }

  void _stop() {
    _stopScrolling();
    _previous = null;
    _visited.clear();
  }

  @override
  void didUpdateWidget(GallerySweep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || oldWidget.controller != widget.controller) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final touch = widget.enabled && DesktopPlatform.isMobile;
    final desktop = widget.enabled && !touch;
    return Listener(
      onPointerCancel: (_) => _stop(),
      child: GestureDetector(
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: desktop ? (d) => _start(d.localPosition) : null,
        onPanUpdate: desktop ? (d) => _move(d.localPosition) : null,
        onPanEnd: desktop ? (_) => _stop() : null,
        onPanCancel: desktop ? _stop : null,
        // Preserve vertical scrolling on mobile. A horizontal stroke or
        // long-press can start selection, then continue in any direction.
        onHorizontalDragStart: touch ? (d) => _start(d.localPosition) : null,
        onHorizontalDragUpdate: touch ? (d) => _move(d.localPosition) : null,
        onHorizontalDragEnd: touch ? (_) => _stop() : null,
        onHorizontalDragCancel: touch ? _stop : null,
        onLongPressStart: touch ? (d) => _start(d.localPosition) : null,
        onLongPressMoveUpdate: touch ? (d) => _move(d.localPosition) : null,
        onLongPressEnd: touch ? (_) => _stop() : null,
        child: widget.child,
      ),
    );
  }
}
