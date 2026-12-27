import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../core/models/generation_models.dart';
import '../../core/theme/app_theme.dart';

/// Interactive proportional 2D stage matching the active canvas aspect ratio.
/// Uses direct pointer/pan capture on the entire stage surface so parent
/// scroll views never steal vertical drags, and tracks dragging smoothly at
/// 60/120fps with click-to-place and optional 5×5 grid snapping.
class CharacterStage2D extends StatefulWidget {
  const CharacterStage2D({
    super.key,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.characters,
    required this.selectedIndex,
    required this.useCoords,
    required this.zh,
    required this.onSelect,
    required this.onMoveCharacter,
  });

  final int canvasWidth;
  final int canvasHeight;
  final List<CharacterPrompt> characters;
  final int selectedIndex;
  final bool useCoords;
  final bool zh;
  final ValueChanged<int> onSelect;
  final void Function(int index, double xPercent, double yPercent)
  onMoveCharacter;

  static const List<Color> tokenColors = [
    Color(0xFF7C8CFF),
    Color(0xFF56C9A8),
    Color(0xFFF0B45A),
    Color(0xFFE972A2),
    Color(0xFF5BB7F5),
    Color(0xFFB58BF7),
  ];

  // Keep the first six positions and fill the remaining cells for V5.
  static const _initialSlots = [
    (x: 30.0, y: 50.0),
    (x: 70.0, y: 50.0),
    (x: 50.0, y: 50.0),
    (x: 30.0, y: 30.0),
    (x: 70.0, y: 30.0),
    (x: 50.0, y: 70.0),
  ];
  static final _slots = [
    ..._initialSlots,
    for (var y = 10.0; y < 100; y += 20)
      for (var x = 10.0; x < 100; x += 20)
        if (!_initialSlots.contains((x: x, y: y))) (x: x, y: y),
  ];

  static ({double x, double y}) defaultPositionFor(
    int index, {
    List<CharacterPrompt> existing = const [],
  }) {
    if (index == 0) return (x: 50.0, y: 50.0);
    final taken = existing.map((role) => (x: role.x, y: role.y)).toSet();
    final preferred = _slots[index];
    if (!taken.contains(preferred)) return preferred;
    // Deleting a slot in the middle can leave its replacement occupied.
    return _slots.firstWhere((slot) => !taken.contains(slot));
  }

  @override
  State<CharacterStage2D> createState() => _CharacterStage2DState();
}

class _CharacterStage2DState extends State<CharacterStage2D> {
  bool _snapToGrid = true;
  int? _draggingIndex;
  Offset? _dragPercent; // Live local (x%, y%) while dragging for 120fps feel

  double _snap(double pct) {
    if (!_snapToGrid) return pct.clamp(5.0, 95.0);
    const centers = [10.0, 30.0, 50.0, 70.0, 90.0];
    var best = 50.0;
    var minDist = 999.0;
    for (final c in centers) {
      final d = (pct - c).abs();
      if (d < minDist) {
        minDist = d;
        best = c;
      }
    }
    return best;
  }

  /// Picks the closest token within hit radius (preferring the selected token
  /// when overlapping), or returns null if clicking empty space.
  int? _hitTestToken(Offset localPos, double w, double h) {
    const hitRadius = 24.0;
    int? bestIdx;
    var bestDist = hitRadius;
    // Check selected token first so overlapping top token is always grabbable.
    final order = <int>[
      if (widget.selectedIndex >= 0 &&
          widget.selectedIndex < widget.characters.length)
        widget.selectedIndex,
      for (var i = widget.characters.length - 1; i >= 0; i--)
        if (i != widget.selectedIndex) i,
    ];
    for (final i in order) {
      final c = widget.characters[i];
      final cx = (c.x / 100.0) * w;
      final cy = (c.y / 100.0) * h;
      final d = (localPos - Offset(cx, cy)).distance;
      if (d <= bestDist) {
        bestDist = d;
        bestIdx = i;
        if (i == widget.selectedIndex && d <= 18.0) break;
      }
    }
    return bestIdx;
  }

  Offset _toPercent(Offset localPos, double w, double h) {
    final x = ((localPos.dx / max(1.0, w)) * 100.0).clamp(5.0, 95.0);
    final y = ((localPos.dy / max(1.0, h)) * 100.0).clamp(5.0, 95.0);
    return Offset(x, y);
  }

  void _handlePanStart(DragStartDetails details, double w, double h) {
    if (!widget.useCoords || widget.characters.isEmpty) return;
    final hit = _hitTestToken(details.localPosition, w, h);
    final target =
        hit ?? widget.selectedIndex.clamp(0, widget.characters.length - 1);
    widget.onSelect(target);
    final pct = hit != null
        ? Offset(widget.characters[target].x, widget.characters[target].y)
        : _toPercent(details.localPosition, w, h);
    setState(() {
      _draggingIndex = target;
      _dragPercent = pct;
    });
  }

  void _handlePanUpdate(DragUpdateDetails details, double w, double h) {
    if (!widget.useCoords || _draggingIndex == null) return;
    final pct = _toPercent(details.localPosition, w, h);
    setState(() => _dragPercent = pct);
  }

  void _handlePanEnd() {
    final idx = _draggingIndex;
    final pct = _dragPercent;
    if (idx == null || pct == null) return;
    final finalX = _snap(pct.dx);
    final finalY = _snap(pct.dy);
    setState(() {
      _draggingIndex = null;
      _dragPercent = null;
    });
    widget.onMoveCharacter(idx, finalX, finalY);
  }

  void _handleTapDown(TapDownDetails details, double w, double h) {
    if (!widget.useCoords || widget.characters.isEmpty) return;
    final hit = _hitTestToken(details.localPosition, w, h);
    if (hit != null) {
      widget.onSelect(hit);
      return;
    }
    // Clicking empty grid space places the active character right there!
    final target = widget.selectedIndex.clamp(0, widget.characters.length - 1);
    final pct = _toPercent(details.localPosition, w, h);
    widget.onMoveCharacter(target, _snap(pct.dx), _snap(pct.dy));
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final aspect = (widget.canvasWidth / max(1, widget.canvasHeight)).clamp(
      0.55,
      1.85,
    );
    final zh = widget.zh;
    final activeIdx = widget.characters.isEmpty
        ? 0
        : widget.selectedIndex.clamp(0, widget.characters.length - 1);
    final displayX = _draggingIndex != null && _dragPercent != null
        ? _dragPercent!.dx
        : (widget.characters.isNotEmpty ? widget.characters[activeIdx].x : 50);
    final displayY = _draggingIndex != null && _dragPercent != null
        ? _dragPercent!.dy
        : (widget.characters.isNotEmpty ? widget.characters[activeIdx].y : 50);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              zh ? '2D 站位舞台' : '2D Stage',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: palette.mutedText,
                fontWeight: FontWeight.w700,
              ),
            ),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => setState(() => _snapToGrid = !_snapToGrid),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: _snapToGrid
                        ? palette.accentSoft
                        : palette.elevatedBg,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Text(
                    _snapToGrid
                        ? (zh ? '5×5 吸附' : 'Snap 5×5')
                        : (zh ? '自由坐标' : 'Free'),
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(fontSize: 10),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 205, maxWidth: 320),
            child: AspectRatio(
              aspectRatio: aspect,
              child: LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth;
                  final h = box.maxHeight;

                  // Draw selected/dragging token LAST so it always renders on top.
                  final renderOrder = <int>[
                    for (var i = 0; i < widget.characters.length; i++)
                      if (i != (_draggingIndex ?? widget.selectedIndex)) i,
                    if (widget.characters.isNotEmpty)
                      (_draggingIndex ?? widget.selectedIndex).clamp(
                        0,
                        widget.characters.length - 1,
                      ),
                  ];

                  return Opacity(
                    opacity: widget.useCoords ? 1.0 : 0.45,
                    child: MouseRegion(
                      cursor: widget.useCoords
                          ? (_draggingIndex != null
                                ? SystemMouseCursors.grabbing
                                : SystemMouseCursors.click)
                          : SystemMouseCursors.basic,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        // Claiming Pan directly on the stage container wins the
                        // gesture arena against any outer SingleChildScrollView!
                        onTapDown: (d) => _handleTapDown(d, w, h),
                        onPanStart: (d) => _handlePanStart(d, w, h),
                        onPanUpdate: (d) => _handlePanUpdate(d, w, h),
                        onPanEnd: (_) => _handlePanEnd(),
                        onPanCancel: _handlePanEnd,
                        child: Container(
                          decoration: BoxDecoration(
                            color: palette.canvasBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _draggingIndex != null
                                  ? Theme.of(context).colorScheme.primary
                                  : palette.hairline,
                              width: _draggingIndex != null ? 1.4 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: _GridPainter(
                                    color: palette.hairline,
                                    showSnapDots: _snapToGrid,
                                  ),
                                ),
                              ),
                              for (final i in renderOrder)
                                _buildToken(i, widget.characters[i], w, h),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          widget.characters.isEmpty
              ? (zh ? '添加角色后可拖动或点击定位' : 'Add roles to position')
              : (zh
                    ? '拖动圆点或直接点格子定位 · #${activeIdx + 1} (${displayX.round()}%, ${displayY.round()}%)'
                    : 'Drag token or click grid · #${activeIdx + 1} (${displayX.round()}%, ${displayY.round()}%)'),
          textAlign: TextAlign.center,
          style: StudioFonts.monoStyle(size: 10, color: palette.mutedText),
        ),
      ],
    );
  }

  Widget _buildToken(int index, CharacterPrompt c, double w, double h) {
    final color = CharacterStage2D
        .tokenColors[index % CharacterStage2D.tokenColors.length];
    final selected = index == widget.selectedIndex;
    final dragging = _draggingIndex == index;
    const tokenSize = 32.0;

    final rawX = dragging && _dragPercent != null ? _dragPercent!.dx : c.x;
    final rawY = dragging && _dragPercent != null ? _dragPercent!.dy : c.y;
    final left = ((rawX / 100.0) * w - tokenSize / 2)
        .clamp(2.0, max(2.0, w - tokenSize - 2))
        .toDouble();
    final top = ((rawY / 100.0) * h - tokenSize / 2)
        .clamp(2.0, max(2.0, h - tokenSize - 2))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        child: Container(
          width: tokenSize,
          height: tokenSize,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected || dragging
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.6),
              width: selected || dragging ? 2.5 : 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: dragging ? 0.65 : 0.3),
                blurRadius: dragging ? 14 : 6,
              ),
            ],
          ),
          child: Text(
            '${index + 1}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter({required this.color, required this.showSnapDots});
  final Color color;
  final bool showSnapDots;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.65)
      ..strokeWidth = 0.8;
    for (var i = 1; i < 5; i++) {
      final dx = size.width * i / 5;
      final dy = size.height * i / 5;
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), paint);
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), paint);
    }
    if (showSnapDots) {
      final dotPaint = Paint()..color = color.withValues(alpha: 0.45);
      for (var gx = 0; gx < 5; gx++) {
        for (var gy = 0; gy < 5; gy++) {
          final cx = size.width * (gx + 0.5) / 5;
          final cy = size.height * (gy + 0.5) / 5;
          canvas.drawCircle(Offset(cx, cy), 1.6, dotPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.showSnapDots != showSnapDots;
}
