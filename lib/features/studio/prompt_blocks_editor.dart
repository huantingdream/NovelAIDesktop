import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/prompt_models.dart';
import '../../core/services/prompt_tools.dart';

class PromptBlocksEditor extends StatelessWidget {
  const PromptBlocksEditor({super.key, required this.controller});

  final AppController controller;

  static const List<Color> _accentPalette = [
    Color(0xFF7B88FF),
    Color(0xFF56C9A8),
    Color(0xFFE9C46A),
    Color(0xFFE77CA8),
    Color(0xFF63B3ED),
    Color(0xFFB794F4),
  ];

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    final blocks = controller.promptBlocks;
    final colorScheme = Theme.of(context).colorScheme;
    final compiled = PromptTools.compileBlocks(blocks);
    final lint = PromptTools.lintPrompt(compiled);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (blocks.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                Text(
                  zh ? '暂无提示词积木块' : 'No prompt blocks yet',
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => controller.addPromptBlock(
                    title: zh ? '新词块' : 'New Block',
                  ),
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(zh ? '添加第一个词块' : 'Add First Block'),
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < blocks.length; i++) ...[
            _PromptBlockCard(
              key: ValueKey(blocks[i].id),
              block: blocks[i],
              accent:
                  _accentPalette[blocks[i].colorIndex % _accentPalette.length],
              index: i,
              total: blocks.length,
              zh: zh,
              onChanged: (updated) =>
                  controller.updatePromptBlock(blocks[i].id, updated),
              onDelete: () => controller.removePromptBlock(blocks[i].id),
              onMoveUp: i > 0
                  ? () => controller.reorderPromptBlock(i, i - 1)
                  : null,
              onMoveDown: i < blocks.length - 1
                  ? () => controller.reorderPromptBlock(i, i + 1)
                  : null,
            ),
            const SizedBox(height: 8),
          ],
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () => controller.addPromptBlock(
                title: zh ? '自定义块' : 'Custom Block',
              ),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(zh ? '添加块' : 'Add Block'),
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
              icon: const Icon(Icons.copy_all_rounded, size: 16),
              label: Text(zh ? '复制全部' : 'Copy All'),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                zh
                    ? '总计 ${lint.tags} 词 · 标题仅本地显示，不发送给 AI'
                    : '${lint.tags} tags · Titles stay local only',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ),
            for (final w in lint.warnings)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(6),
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
    );
  }
}

class _PromptBlockCard extends StatefulWidget {
  const _PromptBlockCard({
    super.key,
    required this.block,
    required this.accent,
    required this.index,
    required this.total,
    required this.zh,
    required this.onChanged,
    required this.onDelete,
    this.onMoveUp,
    this.onMoveDown,
  });

  final PromptBlock block;
  final Color accent;
  final int index;
  final int total;
  final bool zh;
  final ValueChanged<PromptBlock> onChanged;
  final VoidCallback onDelete;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  State<_PromptBlockCard> createState() => _PromptBlockCardState();
}

class _PromptBlockCardState extends State<_PromptBlockCard> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  bool _manualTitle = false;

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
    final colorScheme = Theme.of(context).colorScheme;
    final zh = widget.zh;

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 140),
      opacity: b.muted ? 0.52 : 1.0,
      child: Container(
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: b.muted
                ? colorScheme.outlineVariant
                : widget.accent.withValues(alpha: 0.65),
            width: 1.25,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: widget.accent.withValues(alpha: 0.12),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(11),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: widget.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _titleCtrl,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                      style: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                      onChanged: (v) {
                        _manualTitle = true;
                        widget.onChanged(b.copyWith(title: v));
                      },
                    ),
                  ),
                  // Weight stepper pill
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: () => widget.onChanged(
                            b.copyWith(
                              weight: PromptTools.clampWeight(b.weight - 0.1),
                            ),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 3),
                            child: Icon(Icons.remove, size: 13),
                          ),
                        ),
                        Text(
                          '×${PromptTools.formatWeight(b.weight)}',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                fontWeight: (b.weight - 1.0).abs() > 0.01
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: (b.weight - 1.0).abs() > 0.01
                                    ? colorScheme.primary
                                    : colorScheme.onSurfaceVariant,
                              ),
                        ),
                        InkWell(
                          onTap: () => widget.onChanged(
                            b.copyWith(
                              weight: PromptTools.clampWeight(b.weight + 0.1),
                            ),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 3),
                            child: Icon(Icons.add, size: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    tooltip: b.muted
                        ? (zh ? '启用此块' : 'Unmute block')
                        : (zh ? '临时静音（不发送）' : 'Mute block'),
                    onPressed: () =>
                        widget.onChanged(b.copyWith(muted: !b.muted)),
                    icon: Icon(
                      b.muted
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                  if (widget.onMoveUp != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 16,
                      tooltip: zh ? '上移' : 'Move up',
                      onPressed: widget.onMoveUp,
                      icon: const Icon(Icons.arrow_upward_rounded),
                    ),
                  if (widget.onMoveDown != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 16,
                      tooltip: zh ? '下移' : 'Move down',
                      onPressed: widget.onMoveDown,
                      icon: const Icon(Icons.arrow_downward_rounded),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    tooltip: zh ? '复制内容' : 'Copy',
                    onPressed: () {
                      Clipboard.setData(
                        ClipboardData(
                          text: PromptTools.applyWeight(b.content, b.weight),
                        ),
                      );
                    },
                    icon: const Icon(Icons.content_copy_rounded),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    tooltip: zh ? '删除块' : 'Delete',
                    onPressed: widget.onDelete,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: TextField(
                controller: _contentCtrl,
                minLines: 1,
                maxLines: 5,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  hintText: zh
                      ? '输入英文标签或自然语言提示词...'
                      : 'Enter English tags or prompt description...',
                ),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(height: 1.45),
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
    );
  }
}
