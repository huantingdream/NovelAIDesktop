import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

/// Base Positive Prompt Blocks Editor wired directly to [AppController].
class PromptBlocksEditor extends StatelessWidget {
  const PromptBlocksEditor({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    return PromptBlocksList(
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
class PromptBlocksList extends StatelessWidget {
  const PromptBlocksList({
    super.key,
    required this.blocks,
    required this.zh,
    required this.emptyHint,
    required this.onAdd,
    required this.onUpdate,
    required this.onDelete,
    required this.onReorder,
    this.compact = false,
  });

  final List<PromptBlock> blocks;
  final bool zh;
  final String emptyHint;
  final VoidCallback onAdd;
  final void Function(String id, PromptBlock updated) onUpdate;
  final void Function(String id) onDelete;
  final void Function(int oldIndex, int newIndex) onReorder;
  final bool compact;

  static const List<Color> _accentPalette = [
    Color(0xFF7C8CFF),
    Color(0xFF56C9A8),
    Color(0xFFE9C46A),
    Color(0xFFE77CA8),
    Color(0xFF5BB7F5),
    Color(0xFFB794F4),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final colorScheme = Theme.of(context).colorScheme;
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
                    emptyHint,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: onAdd,
                  icon: const Icon(Icons.add_rounded, size: 13.5),
                  label: Text(zh ? '新建积木块' : 'Add Block'),
                ),
              ],
            ),
          )
        else ...[
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            proxyDecorator: (child, index, animation) {
              return Material(
                color: Colors.transparent,
                elevation: 8,
                borderRadius: BorderRadius.circular(9),
                child: child,
              );
            },
            itemCount: blocks.length,
            onReorderItem: onReorder,
            itemBuilder: (context, i) {
              final block = blocks[i];
              return Padding(
                key: ValueKey(block.id),
                padding: EdgeInsets.only(bottom: compact ? 5 : 6),
                child: _PromptBlockCard(
                  index: i,
                  block: block,
                  accent:
                      _accentPalette[block.colorIndex % _accentPalette.length],
                  zh: zh,
                  compact: compact,
                  onChanged: (updated) => onUpdate(block.id, updated),
                  onDelete: () => onDelete(block.id),
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 7,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add_rounded, size: 14),
                label: Text(zh ? '添加积木块' : 'Add Block'),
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
                    ? '${lint.tags} 词 · 拖手柄排序 · 标题不发给 AI'
                    : '${lint.tags} tags · Drag grip to reorder',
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

class _PromptBlockCard extends StatefulWidget {
  const _PromptBlockCard({
    required this.index,
    required this.block,
    required this.accent,
    required this.zh,
    required this.compact,
    required this.onChanged,
    required this.onDelete,
  });

  final int index;
  final PromptBlock block;
  final Color accent;
  final bool zh;
  final bool compact;
  final ValueChanged<PromptBlock> onChanged;
  final VoidCallback onDelete;

  @override
  State<_PromptBlockCard> createState() => _PromptBlockCardState();
}

class _PromptBlockCardState extends State<_PromptBlockCard> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  bool _manualTitle = false;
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
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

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
                      child: LayoutBuilder(
                        builder: (ctx, headerBox) {
                          final narrowCard = headerBox.maxWidth < 330;
                          final titleField = TextField(
                            controller: _titleCtrl,
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  fontSize: widget.compact ? 11 : 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: widget.accent,
                                ),
                            onChanged: (v) {
                              _manualTitle = true;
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
                                  onPressed: () {
                                    widget.onChanged(
                                      b.copyWith(muted: !b.muted),
                                    );
                                    showStudioFeedback(
                                      context,
                                      b.muted
                                          ? (zh
                                                ? '已启用积木块「${b.title}」'
                                                : 'Unmuted')
                                          : (zh
                                                ? '已静音积木块「${b.title}」'
                                                : 'Muted'),
                                    );
                                  },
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
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(
                                        text: PromptTools.applyWeight(
                                          b.content,
                                          b.weight,
                                        ),
                                      ),
                                    );
                                    showStudioFeedback(
                                      context,
                                      zh
                                          ? '已复制积木块「${b.title}」'
                                          : 'Copied block',
                                    );
                                  },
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
                                  onPressed: () {
                                    widget.onDelete();
                                    showStudioFeedback(
                                      context,
                                      zh
                                          ? '已移除积木块「${b.title}」'
                                          : 'Removed block',
                                    );
                                  },
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                          );

                          if (narrowCard) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    ReorderableDragStartListener(
                                      index: widget.index,
                                      child: Padding(
                                        padding: const EdgeInsets.all(3),
                                        child: Icon(
                                          Icons.drag_indicator_rounded,
                                          size: 14,
                                          color: palette.mutedText,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Expanded(child: titleField),
                                    actionButtons,
                                  ],
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 2),
                                    child: weightStepper,
                                  ),
                                ),
                              ],
                            );
                          }

                          return Row(
                            children: [
                              ReorderableDragStartListener(
                                index: widget.index,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.grab,
                                  child: Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: Icon(
                                      Icons.drag_indicator_rounded,
                                      size: 14,
                                      color: palette.mutedText,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Expanded(child: titleField),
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
                      child: TextField(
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
                        onChanged: (v) {
                          var updated = b.copyWith(content: v);
                          if (b.sourceSnippetId != null && !_manualTitle) {
                            updated = updated.copyWith(
                              title: zh ? '自定义' : 'Custom',
                              clearSource: true,
                            );
                            _titleCtrl.text = updated.title;
                          }
                          widget.onChanged(updated);
                        },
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
