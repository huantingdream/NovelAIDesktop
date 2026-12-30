import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Interactive Before/After split slider for comparing two generated images.
class SplitImageCompare extends StatefulWidget {
  const SplitImageCompare({
    super.key,
    required this.leftBytes,
    required this.rightBytes,
    required this.leftLabel,
    required this.rightLabel,
    this.onImageMenu,
  });

  final Uint8List leftBytes;
  final Uint8List rightBytes;
  final String leftLabel;
  final String rightLabel;
  final void Function(bool left, Offset position)? onImageMenu;

  @override
  State<SplitImageCompare> createState() => _SplitImageCompareState();
}

class _SplitImageCompareState extends State<SplitImageCompare> {
  double _split = 0.5;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final dividerX = w * _split;

        return MouseRegion(
          cursor: SystemMouseCursors.resizeColumn,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapUp: widget.onImageMenu == null
                ? null
                : (d) => widget.onImageMenu!(
                    d.localPosition.dx < dividerX,
                    d.globalPosition,
                  ),
            onLongPressStart: widget.onImageMenu == null
                ? null
                : (d) => widget.onImageMenu!(
                    d.localPosition.dx < dividerX,
                    d.globalPosition,
                  ),
            onHorizontalDragUpdate: (d) {
              setState(() {
                _split = ((dividerX + d.delta.dx) / w).clamp(0.05, 0.95);
              });
            },
            onTapUp: (d) {
              setState(() {
                _split = (d.localPosition.dx / w).clamp(0.05, 0.95);
              });
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(
                  widget.rightBytes,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                ),
                ClipRect(
                  clipper: _LeftClipper(_split),
                  child: Image.memory(
                    widget.leftBytes,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                  ),
                ),
                Positioned(
                  left: dividerX - 1,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 2,
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
                Positioned(
                  left: dividerX - 14,
                  top: constraints.maxHeight / 2 - 14,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: const Icon(
                      Icons.compare_arrows_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
                Positioned(left: 10, top: 10, child: _Badge(widget.leftLabel)),
                Positioned(
                  right: 10,
                  top: 10,
                  child: _Badge(widget.rightLabel),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LeftClipper extends CustomClipper<Rect> {
  const _LeftClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(covariant _LeftClipper oldClipper) =>
      oldClipper.fraction != fraction;
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    );
  }
}
