import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Draggable hairline divider supporting both vertical (column resize) and
/// horizontal (row resize) desktop split panes.
class ResizableSplitHandle extends StatefulWidget {
  const ResizableSplitHandle({
    super.key,
    required this.onDragDelta,
    this.axis = Axis.vertical,
    this.onDoubleTap,
  });

  /// `Axis.vertical` draws a vertical bar (drag horizontally to resize columns).
  /// `Axis.horizontal` draws a horizontal bar (drag vertically to resize rows).
  final Axis axis;
  final ValueChanged<double> onDragDelta;
  final VoidCallback? onDoubleTap;

  @override
  State<ResizableSplitHandle> createState() => _ResizableSplitHandleState();
}

class _ResizableSplitHandleState extends State<ResizableSplitHandle> {
  bool _hovered = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final active = _hovered || _dragging;
    final isVerticalBar = widget.axis == Axis.vertical;

    return MouseRegion(
      cursor: isVerticalBar
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: widget.onDoubleTap,
        onHorizontalDragStart: isVerticalBar
            ? (_) => setState(() => _dragging = true)
            : null,
        onHorizontalDragEnd: isVerticalBar
            ? (_) => setState(() => _dragging = false)
            : null,
        onHorizontalDragCancel: isVerticalBar
            ? () => setState(() => _dragging = false)
            : null,
        onHorizontalDragUpdate: isVerticalBar
            ? (d) => widget.onDragDelta(d.delta.dx)
            : null,
        onVerticalDragStart: !isVerticalBar
            ? (_) => setState(() => _dragging = true)
            : null,
        onVerticalDragEnd: !isVerticalBar
            ? (_) => setState(() => _dragging = false)
            : null,
        onVerticalDragCancel: !isVerticalBar
            ? () => setState(() => _dragging = false)
            : null,
        onVerticalDragUpdate: !isVerticalBar
            ? (d) => widget.onDragDelta(d.delta.dy)
            : null,
        child: SizedBox(
          width: isVerticalBar ? 7 : double.infinity,
          height: isVerticalBar ? double.infinity : 7,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: isVerticalBar ? (active ? 2.5 : 1) : double.infinity,
              height: isVerticalBar ? double.infinity : (active ? 2.5 : 1),
              color: active
                  ? primary.withValues(alpha: 0.85)
                  : palette.hairline,
            ),
          ),
        ),
      ),
    );
  }
}
