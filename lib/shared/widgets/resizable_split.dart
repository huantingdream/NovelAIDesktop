import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Draggable hairline vertical divider for smoothly resizing desktop split panes.
class ResizableSplitHandle extends StatefulWidget {
  const ResizableSplitHandle({
    super.key,
    required this.onDragDelta,
    this.onDoubleTap,
  });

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

    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: widget.onDoubleTap,
        onHorizontalDragStart: (_) => setState(() => _dragging = true),
        onHorizontalDragEnd: (_) => setState(() => _dragging = false),
        onHorizontalDragCancel: () => setState(() => _dragging = false),
        onHorizontalDragUpdate: (d) => widget.onDragDelta(d.delta.dx),
        child: SizedBox(
          width: 9,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 130),
              width: active ? 3 : 1,
              height: double.infinity,
              decoration: BoxDecoration(
                color: active
                    ? primary.withValues(alpha: 0.85)
                    : palette.hairline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
