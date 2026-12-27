part of 'story_book_panel.dart';

typedef _BookDrag = ({String storyId, String id, bool volume});

class _DropRow extends StatefulWidget {
  const _DropRow({
    super.key,
    required this.handle,
    required this.group,
    required this.enabled,
    required this.onDrop,
    required this.child,
  });

  final _BookDrag handle;
  final String group;
  final bool enabled;
  final void Function(_BookDrag drag, bool after) onDrop;
  final Widget child;

  @override
  State<_DropRow> createState() => _DropRowState();
}

class _DropRowState extends State<_DropRow> {
  bool _after = false;

  bool _inLowerHalf(Offset point) {
    final box = context.findRenderObject()! as RenderBox;
    return box.globalToLocal(point).dy >= box.size.height / 2;
  }

  @override
  Widget build(BuildContext context) => DragTarget<_BookDrag>(
    onWillAcceptWithDetails: (details) {
      final item = details.data;
      if (!widget.enabled ||
          item.storyId != widget.handle.storyId ||
          item == widget.handle) {
        return false;
      }
      if (item.volume && (!widget.handle.volume || widget.group.isEmpty)) {
        return false;
      }
      _after = _inLowerHalf(details.offset);
      return true;
    },
    onMove: (details) {
      final after = _inLowerHalf(details.offset);
      if (_after != after) setState(() => _after = after);
    },
    onAcceptWithDetails: (details) =>
        widget.onDrop(details.data, _inLowerHalf(details.offset)),
    builder: (context, candidates, _) {
      final into =
          widget.handle.volume && candidates.firstOrNull?.volume == false;
      final side = BorderSide(
        color: Theme.of(context).colorScheme.primary,
        width: 2,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: into ? BorderRadius.circular(9) : null,
            border: candidates.isEmpty
                ? null
                : into
                ? Border.fromBorderSide(side)
                : _after
                ? Border(bottom: side)
                : Border(top: side),
          ),
          child: widget.child,
        ),
      );
    },
  );
}
