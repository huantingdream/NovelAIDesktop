import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/character_stage_2d.dart';
import '../../shared/widgets/prompt_syntax_bar.dart';
import '../../shared/widgets/studio_controls.dart';
import 'prompt_blocks_editor.dart';

class CharacterPromptsPanel extends StatefulWidget {
  const CharacterPromptsPanel({super.key, required this.controller});

  final AppController controller;

  @override
  State<CharacterPromptsPanel> createState() => _CharacterPromptsPanelState();
}

class _CharacterPromptsPanelState extends State<CharacterPromptsPanel> {
  int _selectedRoleIndex = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final config = c.config;
    final roles = config.characters;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;

    if (_selectedRoleIndex >= roles.length && roles.isNotEmpty) {
      _selectedRoleIndex = roles.length - 1;
    }

    Widget buildRoleList() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < roles.length; i++) ...[
            _CharacterSlotCard(
              key: ValueKey('role-$i-${roles.length}'),
              controller: c,
              index: i,
              role: roles[i],
              selected: i == _selectedRoleIndex,
              useCoords: config.useCoords,
              zh: zh,
              onSelect: () => setState(() => _selectedRoleIndex = i),
              onChangedRaw: (updated) =>
                  c.updateCharacter(i, updated, syncBlocksFromRaw: true),
              onChangedNegative: (updated) => c.updateCharacter(i, updated),
              onDelete: () => c.removeCharacter(i),
              onDropSnippets: (bundle) {
                final mapped = bundle.items.map((s) {
                  final target =
                      (s.target == SnippetTarget.negative ||
                          s.target == SnippetTarget.characterNegative)
                      ? SnippetTarget.characterNegative
                      : SnippetTarget.character;
                  return s.copyWith(target: target);
                }).toList();
                c.applySnippetsToStudio(
                  items: mapped,
                  replace: false,
                  targetCharacterIndex: i,
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    duration: const Duration(milliseconds: 1600),
                    content: Text(
                      zh
                          ? '已拖入「${bundle.title}」到角色 #${i + 1}'
                          : 'Dropped ${bundle.title} into Character #${i + 1}',
                    ),
                  ),
                );
              },
            ),
            if (i < roles.length - 1) const SizedBox(height: 8),
          ],
        ],
      );
    }

    Widget buildStageBox() {
      return Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: palette.elevatedBg,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: palette.hairline),
        ),
        child: CharacterStage2D(
          canvasWidth: config.width,
          canvasHeight: config.height,
          characters: roles,
          selectedIndex: _selectedRoleIndex,
          useCoords: config.useCoords,
          zh: zh,
          onSelect: (idx) => setState(() => _selectedRoleIndex = idx),
          onMoveCharacter: (idx, x, y) {
            c.updateCharacter(idx, roles[idx].copyWith(x: x, y: y));
          },
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.groups_outlined, size: 15, color: primary),
                const SizedBox(width: 6),
                Text(
                  zh
                      ? '多角色与 2D 站位 (${roles.length}/6)'
                      : 'Characters & 2D Stage (${roles.length}/6)',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                if (!config.model.isV4Family) ...[
                  const SizedBox(width: 8),
                  Text(
                    zh ? '仅 V4/V4.5/V5 生效' : 'V4/V4.5/V5 only',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  zh ? '自定义站位' : 'Coords',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(width: 5),
                StudioSwitch(
                  value: config.useCoords,
                  onChanged: (v) =>
                      c.updateConfig(config.copyWith(useCoords: v)),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: roles.length >= 6 ? null : c.addCharacter,
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 14),
                  label: Text(zh ? '添加角色' : 'Add Role'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (roles.isEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.inputBg,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: palette.hairline),
            ),
            child: Text(
              zh
                  ? '暂无独立角色。直接点击或拖入左侧「人物」词块会自动创建角色积木块，也可点右上角「添加角色」配合 2D 画布自由拖拽站位。'
                  : 'No characters yet. Click/drag character snippets from the left library to create character prompt blocks automatically, or click Add Role.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else if (config.useCoords)
          LayoutBuilder(
            builder: (ctx, box) {
              if (box.maxWidth >= 560) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 218, child: buildStageBox()),
                    const SizedBox(width: 10),
                    Expanded(child: buildRoleList()),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  buildStageBox(),
                  const SizedBox(height: 8),
                  buildRoleList(),
                ],
              );
            },
          )
        else
          buildRoleList(),
      ],
    );
  }
}

class _CharacterSlotCard extends StatefulWidget {
  const _CharacterSlotCard({
    super.key,
    required this.controller,
    required this.index,
    required this.role,
    required this.selected,
    required this.useCoords,
    required this.zh,
    required this.onSelect,
    required this.onChangedRaw,
    required this.onChangedNegative,
    required this.onDelete,
    required this.onDropSnippets,
  });

  final AppController controller;
  final int index;
  final CharacterPrompt role;
  final bool selected;
  final bool useCoords;
  final bool zh;
  final VoidCallback onSelect;
  final ValueChanged<CharacterPrompt> onChangedRaw;
  final ValueChanged<CharacterPrompt> onChangedNegative;
  final VoidCallback onDelete;
  final ValueChanged<DraggedSnippetBundle> onDropSnippets;

  @override
  State<_CharacterSlotCard> createState() => _CharacterSlotCardState();
}

class _CharacterSlotCardState extends State<_CharacterSlotCard> {
  late final TextEditingController _posCtrl;
  late final TextEditingController _negCtrl;

  @override
  void initState() {
    super.initState();
    _posCtrl = TextEditingController(text: widget.role.prompt);
    _negCtrl = TextEditingController(text: widget.role.negative);
  }

  @override
  void didUpdateWidget(covariant _CharacterSlotCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_posCtrl.text != widget.role.prompt) {
      _posCtrl.text = widget.role.prompt;
    }
    if (_negCtrl.text != widget.role.negative) {
      _negCtrl.text = widget.role.negative;
    }
  }

  @override
  void dispose() {
    _posCtrl.dispose();
    _negCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final palette = StudioPalette.of(context);
    final zh = widget.zh;
    final accent = CharacterStage2D
        .tokenColors[widget.index % CharacterStage2D.tokenColors.length];
    final roleBlocks = c.characterPromptBlocks(widget.index);

    return DragTarget<DraggedSnippetBundle>(
      onAcceptWithDetails: (d) => widget.onDropSnippets(d.data),
      builder: (context, candidateData, rejectedData) {
        final hoveringDrop = candidateData.isNotEmpty;

        return GestureDetector(
          onTap: widget.onSelect,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
            decoration: BoxDecoration(
              color: hoveringDrop ? palette.accentSoft : palette.elevatedBg,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: hoveringDrop
                    ? accent
                    : (widget.selected
                          ? accent.withValues(alpha: 0.7)
                          : palette.hairline),
                width: hoveringDrop ? 1.6 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${widget.index + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      widget.role.name.isEmpty
                          ? (zh
                                ? '角色 #${widget.index + 1}'
                                : 'Character #${widget.index + 1}')
                          : widget.role.name,
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (widget.useCoords) ...[
                      const SizedBox(width: 7),
                      Text(
                        '(${widget.role.x.round()}%, ${widget.role.y.round()}%)',
                        style: StudioFonts.monoStyle(
                          size: 10.5,
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                    if (hoveringDrop) ...[
                      const SizedBox(width: 7),
                      Text(
                        zh ? '松手放入此角色' : 'Drop into role',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const Spacer(),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 15,
                      tooltip: zh ? '移除角色' : 'Remove',
                      onPressed: widget.onDelete,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                if (c.useBlocksMode)
                  PromptBlocksList(
                    blocks: roleBlocks,
                    zh: zh,
                    compact: true,
                    emptyHint: zh ? '暂无角色积木块 — 点左侧「人物」词块或拖入此卡片' : 'No character blocks yet — click/drag character snippets here',
                    onAdd: () => c.addCharacterPromptBlock(
                      widget.index,
                      title: zh ? '角色词块' : 'Role Block',
                    ),
                    onUpdate: (id, updated) =>
                        c.updateCharacterPromptBlock(widget.index, id, updated),
                    onDelete: (id) =>
                        c.removeCharacterPromptBlock(widget.index, id),
                    onReorder: (oldIdx, newIdx) =>
                        c.reorderCharacterPromptBlock(
                          widget.index,
                          oldIdx,
                          newIdx,
                        ),
                  )
                else ...[
                  TextField(
                    controller: _posCtrl,
                    minLines: 2,
                    maxLines: 4,
                    style: StudioFonts.monoStyle(
                      size: 11.5,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    decoration: InputDecoration(
                      labelText: zh ? '角色正向提示词' : 'Character Prompt',
                      hintText: zh
                          ? '外貌、服装与动作，或从左侧拖入词块...'
                          : 'Appearance, outfit, pose, or drop snippet here...',
                    ),
                    onChanged: (v) =>
                        widget.onChangedRaw(widget.role.copyWith(prompt: v)),
                  ),
                  const SizedBox(height: 6),
                  PromptSyntaxBar(
                    controller: _posCtrl,
                    zh: zh,
                    onChanged: (v) =>
                        widget.onChangedRaw(widget.role.copyWith(prompt: v)),
                  ),
                ],
                const SizedBox(height: 7),
                TextField(
                  controller: _negCtrl,
                  minLines: 1,
                  maxLines: 2,
                  style: StudioFonts.monoStyle(
                    size: 11.5,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    labelText: zh ? '角色专属负面词（可选）' : 'Character Negative',
                  ),
                  onChanged: (v) => widget.onChangedNegative(
                    widget.role.copyWith(negative: v),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
