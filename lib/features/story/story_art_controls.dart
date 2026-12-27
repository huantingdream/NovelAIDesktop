part of 'story_illustrations.dart';

class _StoryInlineArtState extends State<StoryInlineArt> {
  bool _hover = false;
  bool _touch = false;
  bool _focus = false;
  int? _preview;
  double _originX = 0;
  int _originWidth = 100;

  StoryIllustration get image => widget.position.image;
  int get percent => _preview ?? image.widthPercent;
  bool get _editable =>
      image.id.isNotEmpty &&
      (widget.onEdit != null || widget.onResize != null || _movable);
  bool get _movable =>
      widget.onMove != null &&
      widget.storyId.isNotEmpty &&
      !widget.position.cover &&
      !image.coverOnly;
  bool get _show =>
      _hover ||
      _touch ||
      _focus ||
      _preview != null ||
      DesktopPlatform.isMobile;
  String t(String zh, String en) => widget.zh ? zh : en;

  @override
  void didUpdateWidget(covariant StoryInlineArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storyId != widget.storyId ||
        oldWidget.position.image.id != image.id ||
        oldWidget.position.image.widthPercent != image.widthPercent ||
        oldWidget.position.image.alignment != image.alignment ||
        widget.onResize == null) {
      _preview = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final caption = widget.position.cover
        ? t('封面', 'Cover')
        : image.caption.trim();
    final alignment = switch (image.alignment) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };
    return SelectionContainer.disabled(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Listener(
            onPointerDown: (event) {
              if (!_touch && event.kind != ui.PointerDeviceKind.mouse) {
                setState(() => _touch = true);
              }
            },
            child: Focus(
              canRequestFocus: false,
              onFocusChange: (value) => setState(() => _focus = value),
              child: LayoutBuilder(
                builder: (context, box) {
                  final width = box.maxWidth * percent / 100;
                  // Keep the decode size constant throughout a drag. The image
                  // supplies its own natural height, so portraits aren't cropped.
                  final decode =
                      (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                          .ceil()
                          .clamp(640, 1920);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Align(
                        alignment: alignment,
                        child: SizedBox(
                          width: width,
                          child: Material(
                            color: palette.canvasBg,
                            borderRadius: BorderRadius.circular(10),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: ValueKey(
                                widget.position.cover
                                    ? 'story-cover'
                                    : 'story-inline-${image.id}',
                              ),
                              onTap: widget.onTap,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: math.min(96.0, width * .75),
                                ),
                                child: StoryArtImage(
                                  image: image,
                                  zh: widget.zh,
                                  cacheWidth: decode,
                                  loadCloud: widget.loadCloud,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (caption.isNotEmpty || (_editable && _show))
                        Align(
                          alignment: alignment,
                          child: SizedBox(
                            width: math.min(box.maxWidth, math.max(width, 184)),
                            child: _caption(context, caption, box.maxWidth),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Keep the tools on their own line. Even a 10% picture can be tapped
  // without hitting a control, and ordinary vertical swipes still scroll.
  Widget _caption(BuildContext context, String caption, double extent) {
    final palette = StudioPalette.of(context);
    final buttons =
        (widget.onEdit == null ? 0 : 1) +
        (_movable ? 1 : 0) +
        (widget.onResize == null ? 0 : 1);
    final size = math.min(
      DesktopPlatform.isMobile ? 40.0 : 34.0,
      extent / math.max(1, buttons + 1),
    );
    final active = _editable && _show;
    final left = image.alignment == 'right';
    final resize = active && widget.onResize != null;
    return SizedBox(
      height: _editable ? size : 30,
      child: Row(
        children: [
          if (resize && left) _resize(size, extent),
          if (active && widget.onEdit != null)
            _tool(
              'edit',
              size,
              Icons.tune_rounded,
              t('编辑插图', 'Edit illustration'),
              widget.onEdit!,
            ),
          if (active && _movable) _move(context, size),
          Expanded(
            child: Text(
              _preview != null || active && caption.isEmpty
                  ? '$percent%'
                  : caption,
              maxLines: 1,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: _preview == null
                    ? palette.mutedText
                    : Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
          if (resize && !left) _resize(size, extent),
        ],
      ),
    );
  }

  Widget _tool(
    String role,
    double size,
    IconData icon,
    String label,
    VoidCallback action,
  ) => SizedBox.square(
    dimension: size,
    child: IconButton(
      key: ValueKey('story-art-$role-${image.id}'),
      onPressed: action,
      tooltip: label,
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: 17),
    ),
  );

  Widget _move(BuildContext context, double size) {
    final label = t(
      '拖至正文，或点击移至光标处',
      'Drag to a paragraph or tap to move to the cursor',
    );
    final theme = Theme.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Draggable<StoryArtDrag>(
        dragAnchorStrategy: pointerDragAnchorStrategy,
        maxSimultaneousDrags: 1,
        data: StoryArtDrag(storyId: widget.storyId, illustrationId: image.id),
        feedback: FractionalTranslation(
          translation: const Offset(-.5, -1.3),
          child: Material(
            color: theme.colorScheme.primary,
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.image_outlined,
                    size: 16,
                    color: theme.colorScheme.onPrimary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    t('移动插图', 'Move illustration'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        child: _tool(
          'move',
          size,
          Icons.open_with_rounded,
          label,
          widget.onMove!,
        ),
      ),
    );
  }

  Widget _resize(double size, double extent) {
    final label = t('左右拖动调整宽度', 'Drag horizontally to resize');
    return Tooltip(
      message: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        child: GestureDetector(
          key: ValueKey('story-art-resize-${image.id}'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: (details) {
            _originX = details.globalPosition.dx;
            _originWidth = image.widthPercent;
            setState(() => _preview = _originWidth);
          },
          onHorizontalDragUpdate: (details) {
            if (_preview == null || extent <= 0) return;
            final factor = switch (image.alignment) {
              'right' => -1,
              'left' => 1,
              _ => 2,
            };
            final delta =
                (details.globalPosition.dx - _originX) * factor * 100 / extent;
            final width = (_originWidth + delta).round().clamp(10, 100);
            if (width != _preview) setState(() => _preview = width);
          },
          onHorizontalDragCancel: () => setState(() => _preview = null),
          onHorizontalDragEnd: (_) {
            final value = _preview;
            setState(() => _preview = null);
            if (value != null && value != _originWidth) {
              widget.onResize?.call(value);
            }
          },
          child: SizedBox.square(
            dimension: size,
            child: Icon(
              Icons.width_normal_rounded,
              size: 18,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}
