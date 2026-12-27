part of 'story_markdown_view.dart';

typedef _DropSite = ({int offset, double y});

class StoryMarkdownViewState extends State<StoryMarkdownView> {
  // Caret changes in Split mode need neither a fresh parse nor a layout of
  // every paragraph in a manuscript. Track only the ListView's mounted rows.
  late List<StoryMdBlock> _blocks = _parse();
  final _rows = <_ReaderAnchorState>{};
  final _indicator = ValueNotifier<_DropSite?>(null);
  EdgeDraggingAutoScroller? _scroller;
  Offset? _lastPointer;

  List<StoryMdBlock> _parse() => parseStoryMarkdownBlocks(
    widget.content,
    illustrations: widget.illustrations,
  );

  @override
  void didUpdateWidget(covariant StoryMarkdownView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content ||
        !listEquals(oldWidget.illustrations, widget.illustrations)) {
      _blocks = _parse();
    }
    if (oldWidget.storyId != widget.storyId || widget.isStreaming) {
      showExternalDrop(null);
    }
  }

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    _indicator.dispose();
    super.dispose();
  }

  /// Returns a UTF-16 index in the currently visible source. It is relative to
  /// the chapter in chapter mode and to the manuscript in full-book mode.
  int? offsetForGlobalPoint(Offset global) => _locate(global)?.offset;

  _DropSite? _locate(Offset global) {
    if (!mounted) return null;
    final root = context.findRenderObject();
    if (root is! RenderBox || !root.hasSize || !root.attached) return null;
    final local = root.globalToLocal(global);
    if (!(Offset.zero & root.size).contains(local)) return null;
    double top = root.size.height;
    double bottom = 0;
    final length = widget.content.length;
    for (final row in _rows) {
      final box = row.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final y = box.localToGlobal(Offset.zero, ancestor: root).dy;
      final last = y + box.size.height;
      if (y < top) top = y;
      if (last > bottom) bottom = last;
      if (local.dy < y || local.dy >= last) continue;
      final block = row.widget.block;
      final before = local.dy < y + box.size.height / 2;
      return (
        offset: (before ? block.sourceStart : block.sourceEnd).clamp(0, length),
        y: before ? y : last,
      );
    }
    if (local.dy < top && bottom > 0) return (offset: 0, y: top);
    return (offset: length, y: bottom > 0 ? bottom : root.size.height / 2);
  }

  /// Native file drops and Flutter illustration drags share a single line.
  /// Clear it on leaving, cancellation and after accepting the drop.
  void showExternalDrop(Offset? global) {
    if (!mounted) return;
    final site = global == null ? null : _locate(global);
    _lastPointer = site == null ? null : global;
    _indicator.value = site;
    if (site == null || global == null || _rows.isEmpty) {
      _scroller?.stopAutoScroll();
      _scroller = null;
      return;
    }
    final scroll = Scrollable.maybeOf(_rows.first.context);
    if (scroll == null || scroll.position.viewportDimension < 48) return;
    if (_scroller?.scrollable != scroll) {
      _scroller?.stopAutoScroll();
      _scroller = EdgeDraggingAutoScroller(
        scroll,
        velocityScalar: 16,
        onScrollViewScrolled: () {
          final point = _lastPointer;
          if (mounted && point != null) _indicator.value = _locate(point);
        },
      );
    }
    _scroller!.startAutoScrollIfNecessary(
      Rect.fromCenter(center: global, width: 2, height: 48),
    );
  }

  bool _accepts(StoryArtDrag data) =>
      !widget.isStreaming &&
      widget.onDropIllustration != null &&
      data.storyId == widget.storyId &&
      data.illustrationId.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final content = widget._build(context, _blocks, this);
    final color = Theme.of(context).colorScheme.primary;
    return DragTarget<StoryArtDrag>(
      onWillAcceptWithDetails: (details) {
        if (!_accepts(details.data)) return false;
        showExternalDrop(details.offset);
        return true;
      },
      onMove: (details) {
        if (_accepts(details.data)) showExternalDrop(details.offset);
      },
      onLeave: (_) => showExternalDrop(null),
      onAcceptWithDetails: (details) {
        final offset = offsetForGlobalPoint(details.offset);
        showExternalDrop(null);
        if (offset != null && _accepts(details.data)) {
          widget.onDropIllustration!(details.data.illustrationId, offset);
        }
      },
      builder: (_, _, _) => Stack(
        fit: StackFit.passthrough,
        children: [
          content,
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder<_DropSite?>(
                valueListenable: _indicator,
                builder: (context, site, _) {
                  if (site == null) return const SizedBox.shrink();
                  return LayoutBuilder(
                    builder: (ctx, box) {
                      final y = box.maxHeight < 12
                          ? 0.0
                          : (site.y - 5).clamp(0.0, box.maxHeight - 10);
                      return Stack(
                        children: [
                          Positioned(
                            key: const ValueKey('story-drop-line'),
                            left: 18,
                            right: 18,
                            top: y,
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 780,
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.circle, size: 10, color: color),
                                    Expanded(
                                      child: Container(
                                        height: 2.5,
                                        color: color,
                                      ),
                                    ),
                                    Icon(Icons.circle, size: 10, color: color),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReaderAnchor extends StatefulWidget {
  const _ReaderAnchor({
    required this.owner,
    required this.block,
    required this.child,
  });
  final StoryMarkdownViewState owner;
  final StoryMdBlock block;
  final Widget child;

  @override
  State<_ReaderAnchor> createState() => _ReaderAnchorState();
}

class _ReaderAnchorState extends State<_ReaderAnchor> {
  @override
  void initState() {
    super.initState();
    widget.owner._rows.add(this);
  }

  @override
  void dispose() {
    widget.owner._rows.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
