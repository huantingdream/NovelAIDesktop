import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../core/models/generation_models.dart';
import '../../core/theme/app_theme.dart';

/// Interactive proportional 2D stage matching the active canvas aspect ratio.
/// Users can freely drag numbered character tokens anywhere on the stage, with
/// optional 5×5 grid snapping.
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

  @override
  State<CharacterStage2D> createState() => _CharacterStage2DState();
}

class _CharacterStage2DState extends State<CharacterStage2D> {
  bool _snapToGrid = true;
  int? _draggingIndex;

  double _snap(double pct) {
    if (!_snapToGrid) return pct.clamp(5, 95);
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

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final aspect = (widget.canvasWidth / max(1, widget.canvasHeight)).clamp(
      0.55,
      1.85,
    );
    final zh = widget.zh;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              zh
                  ? '2D 角色站位舞台（直接拖动圆点定位）'
                  : '2D Character Stage (drag tokens to position)',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: palette.mutedText,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            InkWell(
              onTap: () => setState(() => _snapToGrid = !_snapToGrid),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: _snapToGrid ? palette.accentSoft : palette.elevatedBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: palette.hairline),
                ),
                child: Text(
                  _snapToGrid
                      ? (zh ? '吸附 5×5 网格：开' : 'Snap 5×5: ON')
                      : (zh ? '自由坐标' : 'Free Coords'),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontSize: 10.5),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 205, maxWidth: 320),
            child: AspectRatio(
              aspectRatio: aspect,
              child: LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth;
                  final h = box.maxHeight;

                  return Opacity(
                    opacity: widget.useCoords ? 1.0 : 0.45,
                    child: Container(
                      decoration: BoxDecoration(
                        color: palette.canvasBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: palette.hairline),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _GridPainter(color: palette.hairline),
                            ),
                          ),
                          for (var i = 0; i < widget.characters.length; i++)
                            _buildToken(i, widget.characters[i], w, h),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToken(int index, CharacterPrompt c, double w, double h) {
    final color = CharacterStage2D
        .tokenColors[index % CharacterStage2D.tokenColors.length];
    final selected = index == widget.selectedIndex;
    final dragging = _draggingIndex == index;
    const tokenSize = 30.0;
    final left = ((c.x / 100.0) * w - tokenSize / 2)
        .clamp(2.0, max(2.0, w - tokenSize - 2))
        .toDouble();
    final top = ((c.y / 100.0) * h - tokenSize / 2)
        .clamp(2.0, max(2.0, h - tokenSize - 2))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: MouseRegion(
        cursor: widget.useCoords
            ? (dragging ? SystemMouseCursors.grabbing : SystemMouseCursors.grab)
            : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: () => widget.onSelect(index),
          onPanStart: widget.useCoords
              ? (_) {
                  widget.onSelect(index);
                  setState(() => _draggingIndex = index);
                }
              : null,
          onPanUpdate: widget.useCoords
              ? (details) {
                  final nx = (c.x + (details.delta.dx / w) * 100).clamp(
                    5.0,
                    95.0,
                  );
                  final ny = (c.y + (details.delta.dy / h) * 100).clamp(
                    5.0,
                    95.0,
                  );
                  widget.onMoveCharacter(index, nx, ny);
                }
              : null,
          onPanEnd: widget.useCoords
              ? (_) {
                  setState(() => _draggingIndex = null);
                  if (_snapToGrid) {
                    widget.onMoveCharacter(index, _snap(c.x), _snap(c.y));
                  }
                }
              : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: tokenSize,
            height: tokenSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.6),
                width: selected || dragging ? 2.5 : 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: dragging ? 0.55 : 0.3),
                  blurRadius: dragging ? 12 : 6,
                ),
              ],
            ),
            child: Text(
              '${index + 1}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter({required this.color});
  final Color color;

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
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) =>
      oldDelegate.color != color;
}
