import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/prompt_models.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/theme/app_theme.dart';

class PromptBlocksEditor extends StatelessWidget {
  const PromptBlocksEditor({super.key, required this.controller});

  final AppController controller;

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
    final zh = controller.strings.zh;
    final blocks = controller.promptBlocks;
    final palette = StudioPalette.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final compiled = PromptTools.compileBlocks(blocks);
    final lint = PromptTools.lintPrompt(compiled);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (blocks.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
            decoration: BoxDecoration(
              color: palette.inputBg,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: palette.hairline),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    zh ? '暂无积木块 — 直接点击或拖入左侧词块，或点右侧新建' : 'No blocks yet — click/drag snippets from the left library',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () => controller.addPromptBlock(
                    title: zh ? '新词块' : 'New Block',
                  ),
                  icon: const Icon(Icons.add_rounded, size: 14),
                  label: Text(zh ? '新建积木块' : 'Add Block'),
                ),
              ],
            ),
          )
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            proxyDecorator: (child, index, animation) {
              return Material(
                color: Colors.transparent,
                elevation: 8,
                borderRadius: BorderRadius.circular(10),
                child: child,
              );
            },
            itemCount: blocks.length,
            onReorderItem: controller.reorderPromptBlock,
            itemBuilder: (context, i) {
              final block = blocks[i];
              return Padding(
                key: ValueKey(block.id),
                padding: const EdgeInsets.only(bottom: 7),
                child: _PromptBlockCard(
                  index: i,
                  block: block,
                  accent:
                      _accentPalette[block.colorIndex % _accentPalette.length],
                  zh: zh,
                  onChanged: (updated) =>
                      controller.updatePromptBlock(block.id, updated),
                  onDelete: () => controller.removePromptBlock(block.id),
                ),
              );
            },
          ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () => controller.addPromptBlock(
                title: zh ? '自定义块' : 'Custom Block',
              ),
              icon: const Icon(Icons.add_rounded, size: 15),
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
              icon: const Icon(Icons.copy_all_rounded, size: 15),
              label: Text(zh ? '复制全部' : 'Copy All'),
            ),
            Text(
              zh
                  ? '${lint.tags} 词 · 拖左侧手柄排序 · 标题不发给 AI'
                  : '${lint.tags} tags · Drag grip to reorder',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: palette.mutedText),
            ),
            for (final w in lint.warnings)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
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
    required this.index,
    required this.block,
    required this.accent,
    required this.zh,
    required this.onChanged,
    required this.onDelete,
  });

  final int index;
  final PromptBlock block;
  final Color accent;
  final bool zh;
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
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 140),
        opacity: b.muted ? 0.48 : 1.0,
        child: Container(
          decoration: BoxDecoration(
            color: palette.elevatedBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered
                  ? widget.accent.withValues(alpha: 0.55)
                  : palette.hairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Subtle vertical color indicator bar
                Container(
                  width: 3,
                  color: b.muted ? palette.hairline : widget.accent,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 5, 6, 2),
                        child: Row(
                          children: [
                            ReorderableDragStartListener(
                              index: widget.index,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.grab,
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.drag_indicator_rounded,
                                    size: 15,
                                    color: palette.mutedText,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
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
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: widget.accent,
                                    ),
                                onChanged: (v) {
                                  _manualTitle = true;
                                  widget.onChanged(b.copyWith(title: v));
                                },
                              ),
                            ),
                            // Compact weight stepper
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: hasCustomWeight
                                    ? palette.accentSoft
                                    : palette.inputBg,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: palette.hairline),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  InkWell(
                                    onTap: () => widget.onChanged(
                                      b.copyWith(
                                        weight: PromptTools.clampWeight(
                                          b.weight - 0.1,
                                        ),
                                      ),
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 2,
                                      ),
                                      child: Icon(Icons.remove, size: 12),
                                    ),
                                  ),
                                  Text(
                                    '×${PromptTools.formatWeight(b.weight)}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: hasCustomWeight
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: hasCustomWeight
                                          ? primary
                                          : palette.mutedText,
                                    ),
                                  ),
                                  InkWell(
                                    onTap: () => widget.onChanged(
                                      b.copyWith(
                                        weight: PromptTools.clampWeight(
                                          b.weight + 0.1,
                                        ),
                                      ),
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 2,
                                      ),
                                      child: Icon(Icons.add, size: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            AnimatedOpacity(
                              duration: const Duration(milliseconds: 120),
                              opacity: _hovered || b.muted ? 1.0 : 0.45,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 15,
                                    tooltip: b.muted
                                        ? (zh ? '启用' : 'Unmute')
                                        : (zh ? '静音' : 'Mute'),
                                    onPressed: () => widget.onChanged(
                                      b.copyWith(muted: !b.muted),
                                    ),
                                    icon: Icon(
                                      b.muted
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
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
                                    },
                                    icon: const Icon(
                                      Icons.content_copy_rounded,
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 15,
                                    tooltip: zh ? '删除' : 'Delete',
                                    onPressed: widget.onDelete,
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 1, 10, 7),
                        child: TextField(
                          controller: _contentCtrl,
                          minLines: 1,
                          maxLines: 4,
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
                            size: 12,
                            color: Theme.of(context).colorScheme.onSurface,
                            height: 1.45,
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
      ),
    );
  }
}
