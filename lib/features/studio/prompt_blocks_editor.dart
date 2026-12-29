import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/action_menu_region.dart';
import '../../shared/widgets/prompt_tag_field.dart';
import '../../shared/widgets/studio_controls.dart';

/// Base Positive Prompt Blocks Editor wired directly to [AppController].
class PromptBlocksEditor extends StatelessWidget {
  const PromptBlocksEditor({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    return PromptBlocksList(
      app: controller,
      blocks: controller.promptBlocks,
      zh: zh,
      emptyHint: MediaQuery.sizeOf(context).width < 920
          ? (zh
                ? '从「词库 · 预设」插入词块，或新建积木块'
                : 'Add a block or insert a snippet from Library')
          : zh
          ? '暂无积木块 — 直接点击或拖入左侧词块，或点右侧新建'
          : 'No blocks yet — click/drag snippets from the left library',
      onAdd: () => controller.addPromptBlock(title: zh ? '新词块' : 'New Block'),
      onUpdate: controller.updatePromptBlock,
      onDelete: controller.removePromptBlock,
      onReorder: controller.reorderPromptBlock,
    );
  }
}

/// Reusable colored, drag-reorderable, weighted & muteable Prompt Blocks list
/// shared by BOTH Base Positive Prompt and every Character Prompt slot.
class PromptBlocksList extends StatefulWidget {
  const PromptBlocksList({
    super.key,
    required this.app,
    required this.blocks,
    required this.zh,
    required this.emptyHint,
    required this.onAdd,
    required this.onUpdate,
    required this.onDelete,
    required this.onReorder,
    this.compact = false,
  });

  final AppController app;
  final List<PromptBlock> blocks;
  final bool zh;
  final String emptyHint;
  final VoidCallback onAdd;
  final void Function(String id, PromptBlock updated) onUpdate;
  final void Function(String id) onDelete;
  final void Function(int oldIndex, int newIndex) onReorder;
  final bool compact;

  @override
  State<PromptBlocksList> createState() => _PromptBlocksListState();
}

class _PromptBlocksListState extends State<PromptBlocksList> {
  final _editorKey = GlobalKey();
  String? _expandedId;
  bool _adding = false;
  bool _cardsMode = false;

  void _stepEditor(int delta) {
    final blocks = widget.blocks;
    if (blocks.length <= 1) return;
    final idx = blocks.indexWhere((b) => b.id == _expandedId);
    if (idx < 0) return;
    final nextIdx = (idx + delta + blocks.length) % blocks.length;
    setState(() => _expandedId = blocks[nextIdx].id);
    _revealEditor();
  }

  @override
  void didUpdateWidget(PromptBlocksList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only the explicit Add button starts editing. Inserting from the
    // library or restoring a draft may append several blocks at once.
    if (_adding && widget.blocks.length > oldWidget.blocks.length) {
      _expandedId = widget.blocks.last.id;
      _revealEditor();
    } else if (!widget.blocks.any((b) => b.id == _expandedId)) {
      _expandedId = null;
    }
    _adding = false;
  }

  void _addBlock() {
    _adding = true;
    widget.onAdd();
  }

  void _toggleEditor(String id) {
    setState(() => _expandedId = _expandedId == id ? null : id);
    if (_expandedId != null) _revealEditor();
  }

  void _revealEditor() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final editor = _editorKey.currentContext;
      if (editor == null) return;
      Scrollable.ensureVisible(
        editor,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  void _reorder(String from, String to) {
    final oldIndex = widget.blocks.indexWhere((b) => b.id == from);
    final newIndex = widget.blocks.indexWhere((b) => b.id == to);
    if (oldIndex < 0 || newIndex < 0 || oldIndex == newIndex) return;
    widget.onReorder(oldIndex, newIndex);
  }

  void _toggleMute(PromptBlock b) {
    final zh = widget.zh;
    widget.onUpdate(b.id, b.copyWith(muted: !b.muted));
    showStudioFeedback(
      context,
      b.muted
          ? (zh ? '已启用积木块「${b.title}」' : 'Unmuted')
          : (zh ? '已静音积木块「${b.title}」' : 'Muted'),
    );
  }

  Future<void> _copyWeighted(PromptBlock b) async {
    final zh = widget.zh;
    try {
      await Clipboard.setData(
        ClipboardData(text: PromptTools.applyWeight(b.content, b.weight)),
      );
    } on PlatformException {
      if (mounted) {
        showStudioFeedback(
          context,
          zh ? '无法写入剪贴板' : 'Could not copy to clipboard',
        );
      }
      return;
    }
    if (mounted) {
      showStudioFeedback(context, zh ? '已复制积木块「${b.title}」' : 'Copied block');
    }
  }

  Future<void> _showBlockMenu(PromptBlock b, Offset point) async {
    final zh = widget.zh;
    final choice = await showMenu<String>(
      context: context,
      position: actionMenuPosition(context, point),
      items: [
        PopupMenuItem(
          value: 'mute',
          child: Text(b.muted ? (zh ? '启用' : 'Unmute') : (zh ? '静音' : 'Mute')),
        ),
        PopupMenuItem(
          value: 'copy',
          enabled: b.content.trim().isNotEmpty,
          child: Text(zh ? '带权重复制' : 'Copy with weight'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: Text(
            zh ? '删除积木块' : 'Delete block',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
    if (!mounted || choice == null || !widget.blocks.contains(b)) return;
    switch (choice) {
      case 'mute':
        _toggleMute(b);
      case 'copy':
        await _copyWeighted(b);
      case 'delete':
        widget.onDelete(b.id);
    }
  }

  static const List<Color> _accentPalette = [
    Color(0xFF7C8CFF),
    Color(0xFF56C9A8),
    Color(0xFFE9C46A),
    Color(0xFFE77CA8),
    Color(0xFF5BB7F5),
    Color(0xFFB794F4),
  ];

  Color _accent(PromptBlock b) =>
      _accentPalette[b.colorIndex % _accentPalette.length];

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final blocks = widget.blocks;
    final zh = widget.zh;
    final compact = widget.compact;
    final editing = blocks.where((b) => b.id == _expandedId).firstOrNull;
    final editingIdx = editing == null
        ? -1
        : blocks.indexWhere((b) => b.id == editing.id);
    final compiled = PromptTools.compileBlocks(blocks);
    final lint = PromptTools.lintPrompt(compiled);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (blocks.isEmpty)
          Container(
            padding: EdgeInsets.symmetric(
              vertical: compact ? 10 : 14,
              horizontal: compact ? 10 : 14,
            ),
            decoration: BoxDecoration(
              color: palette.inputBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.hairline),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.emptyHint,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _addBlock,
                  icon: const Icon(Icons.add_rounded, size: 13.5),
                  label: Text(zh ? '新建积木块' : 'Add Block'),
                ),
              ],
            ),
          )
        else ...[
          if (_cardsMode)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < blocks.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  _PromptBlockCard(
                    key: ValueKey('card-${blocks[i].id}'),
                    app: widget.app,
                    block: blocks[i],
                    accent: _accent(blocks[i]),
                    zh: zh,
                    compact: compact,
                    onChanged: (updated) =>
                        widget.onUpdate(blocks[i].id, updated),
                    onDelete: () => widget.onDelete(blocks[i].id),
                    onMute: () => _toggleMute(blocks[i]),
                    onCopy: () => _copyWeighted(blocks[i]),
                    onMenu: (point) => _showBlockMenu(blocks[i], point),
                    onCollapse: () => setState(() {
                      _cardsMode = false;
                      _expandedId = null;
                    }),
                  ),
                ],
              ],
            )
          else ...[
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final block in blocks)
                  _BlockChip(
                    key: ValueKey(block.id),
                    owner: this,
                    block: block,
                    accent: _accent(block),
                    expanded: block.id == _expandedId,
                    zh: zh,
                    onTap: () => _toggleEditor(block.id),
                    onMenu: (point) => _showBlockMenu(block, point),
                    onDrop: (id) => _reorder(id, block.id),
                  ),
              ],
            ),
            if (editing != null)
              Padding(
                key: _editorKey,
                padding: const EdgeInsets.only(top: 6),
                child: _PromptBlockCard(
                  key: ValueKey(editing.id),
                  app: widget.app,
                  block: editing,
                  accent: _accent(editing),
                  zh: zh,
                  compact: compact,
                  positionLabel: blocks.length > 1
                      ? '${editingIdx + 1}/${blocks.length}'
                      : null,
                  onPrev: blocks.length > 1 ? () => _stepEditor(-1) : null,
                  onNext: blocks.length > 1 ? () => _stepEditor(1) : null,
                  onChanged: (updated) => widget.onUpdate(editing.id, updated),
                  onDelete: () => widget.onDelete(editing.id),
                  onMute: () => _toggleMute(editing),
                  onCopy: () => _copyWeighted(editing),
                  onMenu: (point) => _showBlockMenu(editing, point),
                  onCollapse: () => _toggleEditor(editing.id),
                ),
              ),
          ],
          const SizedBox(height: 4),
          Wrap(
            spacing: 7,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _addBlock,
                icon: const Icon(Icons.add_rounded, size: 14),
                label: Text(zh ? '添加积木块' : 'Add Block'),
              ),
              TextButton.icon(
                key: const ValueKey('blocks-view-toggle'),
                onPressed: () => setState(() => _cardsMode = !_cardsMode),
                icon: Icon(
                  _cardsMode
                      ? Icons.view_module_outlined
                      : Icons.view_agenda_outlined,
                  size: 14,
                ),
                label: Text(
                  _cardsMode
                      ? (zh ? '收为胶囊' : 'Chips')
                      : (zh ? '展开全部' : 'Cards'),
                ),
              ),
              TextButton.icon(
                onPressed: compiled.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: compiled));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              zh ? '已复制拼接后的纯英文提示词' : 'Copied compiled prompt',
                            ),
                          ),
                        );
                      },
                icon: const Icon(Icons.copy_all_rounded, size: 14),
                label: Text(zh ? '复制' : 'Copy'),
              ),
              Text(
                zh
                    ? '${lint.tags} 词 · 点标题编辑 · 拖手柄排序'
                    : '${lint.tags} tags · Tap a title to edit · Drag grip to reorder',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: palette.mutedText),
              ),
              for (final w in lint.warnings)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    w,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: colorScheme.onErrorContainer),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

// Keep block reordering local to this list. Snippet drops from the library
// continue through to the enclosing prompt dock or character card.
typedef _BlockDrag = ({Object owner, String id});

class _BlockChip extends StatefulWidget {
  const _BlockChip({
    super.key,
    required this.owner,
    required this.block,
    required this.accent,
    required this.expanded,
    required this.zh,
    required this.onTap,
    required this.onMenu,
    required this.onDrop,
  });

  final Object owner;
  final PromptBlock block;
  final Color accent;
  final bool expanded;
  final bool zh;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;
  final ValueChanged<String> onDrop;

  @override
  State<_BlockChip> createState() => _BlockChipState();
}

class _BlockChipState extends State<_BlockChip> {
  EdgeDraggingAutoScroller? _scroller;
  bool _previewScrollable = false;

  void _startDrag() {
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null || scrollable.position.viewportDimension < 40) {
      return;
    }
    _scroller = EdgeDraggingAutoScroller(scrollable, velocityScalar: 12);
  }

  void _stopDrag() {
    _scroller?.stopAutoScroll();
    _scroller = null;
  }

  @override
  void dispose() {
    _stopDrag();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final block = widget.block;
    final zh = widget.zh;
    final expanded = widget.expanded;
    final mobile = DesktopPlatform.isMobile;
    final title = block.title.trim().isEmpty
        ? (zh ? '未命名' : 'Untitled')
        : block.title;
    final hasCustomWeight = (block.weight - 1).abs() > 0.01;
    final titleStyle = theme.textTheme.labelMedium?.copyWith(
      color: block.muted ? palette.mutedText : theme.colorScheme.onSurface,
      decoration: block.muted ? TextDecoration.lineThrough : null,
    );
    final label = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: titleStyle,
    );
    final grip = MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Draggable<_BlockDrag>(
        data: (owner: widget.owner, id: block.id),
        maxSimultaneousDrags: 1,
        onDragStarted: _startDrag,
        onDragUpdate: (details) => _scroller?.startAutoScrollIfNecessary(
          Rect.fromCenter(center: details.globalPosition, width: 2, height: 40),
        ),
        onDragEnd: (_) => _stopDrag(),
        allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: FractionalTranslation(
          translation: const Offset(-0.1, -1.2),
          child: Material(
            color: palette.elevatedBg,
            borderRadius: BorderRadius.circular(6),
            elevation: 6,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 180),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              child: label,
            ),
          ),
        ),
        child: SizedBox(
          width: mobile ? 30 : 22,
          height: mobile ? 36 : 27,
          child: Icon(
            Icons.drag_indicator_rounded,
            size: 16,
            color: block.muted ? palette.mutedText : widget.accent,
          ),
        ),
      ),
    );
    return DragTarget<_BlockDrag>(
      onWillAcceptWithDetails: (details) =>
          identical(details.data.owner, widget.owner) &&
          details.data.id != block.id,
      onAcceptWithDetails: (details) => widget.onDrop(details.data.id),
      builder: (context, candidates, rejected) {
        final hovering = candidates.isNotEmpty;
        final color = hovering ? theme.colorScheme.primary : widget.accent;
        final active = hovering || expanded;
        final radius = BorderRadius.circular(7);
        final chip = Semantics(
          button: true,
          expanded: expanded,
          child: GestureDetector(
            onSecondaryTapUp: (details) =>
                widget.onMenu(details.globalPosition),
            onLongPressStart: (details) =>
                widget.onMenu(details.globalPosition),
            child: Material(
              color: active ? color.withValues(alpha: 0.13) : palette.inputBg,
              shape: RoundedRectangleBorder(
                borderRadius: radius,
                side: BorderSide(
                  color: active ? color : palette.hairline,
                  width: hovering ? 2 : 1,
                ),
              ),
              child: InkWell(
                onTap: widget.onTap,
                borderRadius: radius,
                splashFactory: NoSplash.splashFactory,
                hoverColor: palette.hoverBg,
                highlightColor: palette.accentSoft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    grip,
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: label,
                      ),
                    ),
                    if (block.muted) ...[
                      const SizedBox(width: 4),
                      Icon(
                        Icons.visibility_off_outlined,
                        semanticLabel: zh ? '已静音' : 'Muted',
                        color: palette.mutedText,
                        size: 13,
                      ),
                    ],
                    if (hasCustomWeight) ...[
                      const SizedBox(width: 5),
                      Text(
                        '×${PromptTools.formatWeight(block.weight)}',
                        style: StudioFonts.monoStyle(
                          size: 10.5,
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                    const SizedBox(width: 3),
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 15,
                      color: palette.mutedText,
                    ),
                    const SizedBox(width: 5),
                  ],
                ),
              ),
            ),
          ),
        );
        if (expanded) return chip;
        final content = block.content.trim().isEmpty
            ? (zh ? '暂无提示词' : 'No prompt yet')
            : block.content;
        return RawTooltip(
          // Mouse hover still works in manual mode. Touch long press belongs
          // to the block menu, and a pointer down dismisses the preview.
          triggerMode: TooltipTriggerMode.manual,
          semanticsTooltip: content,
          hoverDelay: const Duration(milliseconds: 250),
          // Pass through to adjacent rows unless the preview needs a wheel.
          ignorePointer: !_previewScrollable,
          positionDelegate: (info) => positionDependentBox(
            size: info.overlaySize,
            childSize: info.tooltipSize,
            target: info.target,
            verticalOffset: info.targetSize.height / 2 + 5,
            preferBelow: false,
          ),
          tooltipBuilder: (context, animation) {
            if (hovering || rejected.isNotEmpty) return const SizedBox.shrink();
            return FadeTransition(
              opacity: animation,
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (event) {
                  final scrollable = event.metrics.maxScrollExtent > 0;
                  if (_previewScrollable != scrollable) {
                    setState(() => _previewScrollable = scrollable);
                  }
                  return false;
                },
                child: _BlockPreview(title: title, content: content),
              ),
            );
          },
          child: chip,
        );
      },
    );
  }
}

class _BlockPreview extends StatelessWidget {
  const _BlockPreview({required this.title, required this.content});

  final String title;
  final String content;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: (size.width - 20).clamp(0.0, 420.0),
        maxHeight: (size.height * 0.4).clamp(0.0, 300.0),
      ),
      child: Material(
        color: palette.elevatedBg,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: palette.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: palette.mutedText,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                content,
                style: StudioFonts.monoStyle(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PromptBlockCard extends StatefulWidget {
  const _PromptBlockCard({
    required this.app,
    super.key,
    required this.block,
    required this.accent,
    required this.zh,
    required this.compact,
    this.positionLabel,
    this.onPrev,
    this.onNext,
    required this.onChanged,
    required this.onDelete,
    required this.onMute,
    required this.onCopy,
    required this.onMenu,
    required this.onCollapse,
  });

  final AppController app;
  final PromptBlock block;
  final Color accent;
  final bool zh;
  final bool compact;
  final String? positionLabel;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  final ValueChanged<PromptBlock> onChanged;
  final VoidCallback onDelete;
  final VoidCallback onMute;
  final VoidCallback onCopy;
  final ValueChanged<Offset> onMenu;
  final VoidCallback onCollapse;

  @override
  State<_PromptBlockCard> createState() => _PromptBlockCardState();
}

class _PromptBlockCardState extends State<_PromptBlockCard> {
  final _titleFocus = FocusNode();
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.block.title);
    _contentCtrl = TextEditingController(text: widget.block.content);
  }

  @override
  void didUpdateWidget(covariant _PromptBlockCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.title != widget.block.title &&
        _titleCtrl.text != widget.block.title) {
      _titleCtrl.text = widget.block.title;
    }
    if (oldWidget.block.content != widget.block.content &&
        _contentCtrl.text != widget.block.content) {
      _contentCtrl.text = widget.block.content;
    }
  }

  @override
  void dispose() {
    _titleFocus.dispose();
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  Widget _menuSurface(HitTestBehavior behavior) => GestureDetector(
    behavior: behavior,
    onSecondaryTapUp: (details) => widget.onMenu(details.globalPosition),
    onLongPressStart: (details) => widget.onMenu(details.globalPosition),
  );

  // The surface sits behind the controls so it only handles empty toolbar
  // space. The collapse and weight buttons keep their own gestures.
  Widget _blockToolbar({required LayoutWidgetBuilder builder}) => Stack(
    fit: StackFit.passthrough,
    children: [
      Positioned.fill(child: _menuSurface(HitTestBehavior.opaque)),
      LayoutBuilder(builder: builder),
    ],
  );

  // Primary taps still reach the text field at their original coordinates.
  // Once focused, all gestures belong to the native text editing menu.
  Widget _editableTitle(Widget field) => Stack(
    fit: StackFit.passthrough,
    children: [
      field,
      Positioned.fill(
        child: ListenableBuilder(
          listenable: _titleFocus,
          builder: (_, _) => _titleFocus.hasFocus
              ? const SizedBox.shrink()
              : _menuSurface(HitTestBehavior.translucent),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final b = widget.block;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final zh = widget.zh;
    final hasCustomWeight = (b.weight - 1.0).abs() > 0.01;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Opacity(
        opacity: b.muted ? 0.48 : 1.0,
        child: Container(
          decoration: BoxDecoration(
            color: widget.compact ? palette.inputBg : palette.elevatedBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _hovered
                  ? widget.accent.withValues(alpha: 0.55)
                  : palette.hairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                child: Container(
                  width: 3,
                  color: b.muted ? palette.hairline : widget.accent,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        5,
                        widget.compact ? 3 : 4,
                        5,
                        1,
                      ),
                      child: _blockToolbar(
                        builder: (ctx, headerBox) {
                          final narrowCard = headerBox.maxWidth < 330;
                          final titleField = TextField(
                            focusNode: _titleFocus,
                            controller: _titleCtrl,
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: DesktopPlatform.isMobile
                                  ? const EdgeInsets.symmetric(vertical: 14)
                                  : EdgeInsets.zero,
                            ),
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  fontSize: widget.compact ? 11 : 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: widget.accent,
                                ),
                            onChanged: (v) {
                              widget.onChanged(b.copyWith(title: v));
                            },
                          );

                          final weightStepper = Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: hasCustomWeight
                                  ? palette.accentSoft
                                  : palette.panelBg,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: palette.hairline),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
                                  message: zh
                                      ? '降低权重 (-0.1)'
                                      : 'Decrease (-0.1)',
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => widget.onChanged(
                                        b.copyWith(
                                          weight: PromptTools.clampWeight(
                                            b.weight - 0.1,
                                          ),
                                        ),
                                      ),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 2,
                                        ),
                                        child: Icon(Icons.remove, size: 12),
                                      ),
                                    ),
                                  ),
                                ),
                                Tooltip(
                                  message: zh
                                      ? '点击重置权重为 1.0'
                                      : 'Click to reset weight to 1.0',
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: hasCustomWeight
                                          ? () => widget.onChanged(
                                              b.copyWith(weight: 1.0),
                                            )
                                          : null,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 3,
                                          vertical: 1,
                                        ),
                                        child: Text(
                                          '×${PromptTools.formatWeight(b.weight)}',
                                          style: StudioFonts.monoStyle(
                                            size: 10.5,
                                            weight: hasCustomWeight
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: hasCustomWeight
                                                ? primary
                                                : palette.mutedText,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Tooltip(
                                  message: zh
                                      ? '提高权重 (+0.1)'
                                      : 'Increase (+0.1)',
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => widget.onChanged(
                                        b.copyWith(
                                          weight: PromptTools.clampWeight(
                                            b.weight + 0.1,
                                          ),
                                        ),
                                      ),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 2,
                                        ),
                                        child: Icon(Icons.add, size: 12),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );

                          final actionButtons = Opacity(
                            opacity:
                                _hovered ||
                                    b.muted ||
                                    DesktopPlatform.isMobile ||
                                    MediaQuery.sizeOf(context).width < 920
                                ? 1.0
                                : 0.55,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  iconSize: 15,
                                  tooltip: b.muted
                                      ? (zh ? '启用' : 'Unmute')
                                      : (zh ? '静音' : 'Mute'),
                                  onPressed: widget.onMute,
                                  icon: Icon(
                                    b.muted
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  iconSize: 14,
                                  tooltip: zh ? '复制' : 'Copy',
                                  onPressed: widget.onCopy,
                                  icon: const Icon(Icons.content_copy_rounded),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  iconSize: 15,
                                  tooltip: zh ? '删除' : 'Delete',
                                  onPressed: widget.onDelete,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                          );

                          final stepper =
                              (widget.onPrev != null &&
                                  widget.onNext != null &&
                                  widget.positionLabel != null)
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 22,
                                        minHeight: 24,
                                      ),
                                      iconSize: 15,
                                      tooltip: zh ? '上一个积木块' : 'Previous block',
                                      onPressed: widget.onPrev,
                                      icon: const Icon(
                                        Icons.chevron_left_rounded,
                                      ),
                                    ),
                                    Text(
                                      widget.positionLabel!,
                                      style: StudioFonts.monoStyle(
                                        size: 10,
                                        color: palette.mutedText,
                                      ),
                                    ),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 22,
                                        minHeight: 24,
                                      ),
                                      iconSize: 15,
                                      tooltip: zh ? '下一个积木块' : 'Next block',
                                      onPressed: widget.onNext,
                                      icon: const Icon(
                                        Icons.chevron_right_rounded,
                                      ),
                                    ),
                                  ],
                                )
                              : null;

                          final collapse = IconButton(
                            tooltip: zh ? '收起编辑器' : 'Collapse editor',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            iconSize: 17,
                            onPressed: widget.onCollapse,
                            icon: const Icon(Icons.expand_less_rounded),
                          );
                          if (narrowCard) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    collapse,
                                    const SizedBox(width: 2),
                                    Expanded(child: _editableTitle(titleField)),
                                    actionButtons,
                                  ],
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: Row(
                                    children: [
                                      ?stepper,
                                      const Spacer(),
                                      weightStepper,
                                    ],
                                  ),
                                ),
                              ],
                            );
                          }

                          return Row(
                            children: [
                              collapse,
                              const SizedBox(width: 2),
                              Expanded(child: _editableTitle(titleField)),
                              if (stepper != null) ...[
                                stepper,
                                const SizedBox(width: 4),
                              ],
                              weightStepper,
                              const SizedBox(width: 3),
                              actionButtons,
                            ],
                          );
                        },
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        9,
                        1,
                        9,
                        widget.compact ? 5.5 : 7,
                      ),
                      child: PromptTagField(
                        app: widget.app,
                        controller: _contentCtrl,
                        minLines: 1,
                        maxLines: widget.compact ? 3 : 4,
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                          hintText: zh
                              ? '输入英文标签或自然语言描述...'
                              : 'Enter English tags or prompt...',
                        ),
                        style: StudioFonts.monoStyle(
                          size: widget.compact ? 11.5 : 12,
                          color: Theme.of(context).colorScheme.onSurface,
                          height: 1.42,
                        ),
                        // A local edit keeps its title. Linked character blocks
                        // still move together when switching characters.
                        onChanged: (v) => widget.onChanged(
                          b.copyWith(
                            content: v,
                            clearSource: b.characterMasterId == null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
