import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/action_menu_region.dart';
import '../../shared/widgets/character_stage_2d.dart';
import '../../shared/widgets/prompt_syntax_bar.dart';
import '../../shared/widgets/prompt_tag_field.dart';
import '../../shared/widgets/studio_controls.dart';
import 'prompt_blocks_editor.dart';

class CharacterPromptsPanel extends StatefulWidget {
  const CharacterPromptsPanel({super.key, required this.controller});

  final AppController controller;

  @override
  State<CharacterPromptsPanel> createState() => _CharacterPromptsPanelState();
}

class _CharacterPromptsPanelState extends State<CharacterPromptsPanel> {
  Future<void> _removeRole(int index, CharacterPrompt role, bool zh) async {
    final c = widget.controller;
    final name = role.name.isEmpty ? '#${index + 1}' : role.name;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(zh ? '移除角色「$name」？' : 'Remove character “$name”?'),
        content: Text(
          zh
              ? '此角色的提示词和积木块也会移除。'
              : 'This will also remove the character’s prompts and blocks.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '移除角色' : 'Remove'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        !identical(widget.controller, c) ||
        !identical(c.config.characters.elementAtOrNull(index), role)) {
      return;
    }
    final active = c.activeCharacterIndex;
    c.removeCharacter(index);
    if (active > index) c.selectActiveCharacter(active - 1);
    showStudioFeedback(context, zh ? '已移除角色 $name' : 'Removed $name');
  }

  Future<void> _renameRole(int index, CharacterPrompt role, bool zh) async {
    final controller = widget.controller;
    final ctrl = TextEditingController(text: role.name);
    final ok = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          zh ? '重命名角色 #${index + 1}' : 'Rename Character #${index + 1}',
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            labelText: zh ? '角色备注名（仅本地显示，方便区分）' : 'Display name (local only)',
            hintText: zh ? '例如：银发少女 / 骑士' : 'e.g. Silver-haired girl',
          ),
          onSubmitted: (_) => Navigator.pop(ctx, true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '保存' : 'Save'),
          ),
        ],
      ),
    );
    if (ok == true &&
        identical(controller.config.characters.elementAtOrNull(index), role)) {
      final clean = ctrl.text.trim();
      controller.updateCharacter(
        index,
        role.copyWith(name: clean.isEmpty ? '角色 #${index + 1}' : clean),
      );
    }
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final config = c.config;
    final roles = config.characters;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final selectedRoleIndex = c.activeCharacterIndex;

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
              selected: i == selectedRoleIndex,
              useCoords: config.useCoords,
              zh: zh,
              onSelect: () => c.selectActiveCharacter(i),
              onRename: () => _renameRole(i, roles[i], zh),
              onChangedRaw: (updated) =>
                  c.updateCharacter(i, updated, syncBlocksFromRaw: true),
              onChangedNegative: (updated) => c.updateCharacter(i, updated),
              onDelete: () => _removeRole(i, roles[i], zh),
              onDropSnippets: (bundle) {
                final mapped = bundle.items.map((s) {
                  final target =
                      (s.target == SnippetTarget.negative ||
                          s.target == SnippetTarget.characterNegative)
                      ? SnippetTarget.characterNegative
                      : SnippetTarget.character;
                  return s.copyWith(target: target);
                }).toList();
                final resolved = c.applySnippetsToStudio(
                  items: mapped,
                  replace: false,
                  targetCharacterIndex: i,
                  onRejected: (reason) => showStudioFeedback(context, reason),
                );
                if (resolved < 0) return;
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
          selectedIndex: selectedRoleIndex,
          useCoords: config.useCoords,
          zh: zh,
          onSelect: c.selectActiveCharacter,
          onMoveCharacter: (idx, x, y) {
            c.selectActiveCharacter(idx);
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
                      ? '多角色与 2D 站位 (${roles.length}/${config.model.maxCharacters})'
                      : 'Characters & 2D Stage (${roles.length}/${config.model.maxCharacters})',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => c.updateConfig(
                      config.copyWith(useCoords: !config.useCoords),
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: config.useCoords
                            ? palette.accentSoft
                            : palette.inputBg,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: config.useCoords ? primary : palette.hairline,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.open_with_rounded,
                            size: 13,
                            color: config.useCoords
                                ? primary
                                : palette.mutedText,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            config.useCoords
                                ? (zh ? '2D 站位：已开启' : '2D Coords: ON')
                                : (zh ? '开启 2D 站位拖拽' : 'Enable 2D Coords'),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: config.useCoords
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: config.useCoords
                                  ? primary
                                  : palette.mutedText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: roles.length >= config.model.maxCharacters
                      ? null
                      : () {
                          c.addCharacter();
                          showStudioFeedback(
                            context,
                            zh
                                ? '已添加角色 #${c.config.characters.length}'
                                : 'Added Role #${c.config.characters.length}',
                          );
                        },
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 14),
                  label: Text(zh ? '添加角色' : 'Add Role'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (!config.model.isV4Family ||
            roles.length > config.model.maxCharacters)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              c.characterLimitNotice,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (config.isV5Medium)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              c.mediumNegativeNotice,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (roles.isEmpty && config.model.isV4Family)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.inputBg,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: palette.hairline),
            ),
            child: Text(
              (DesktopPlatform.isMobile ||
                      MediaQuery.sizeOf(context).width < 760)
                  ? (zh
                        ? '暂无独立角色。切换到「词库 · 预设」轻点「人物」词块会自动创建角色积木块，也可点上方「添加角色」并开启 2D 站位触控定位。'
                        : 'No characters yet. Tap character snippets in Library to create roles automatically, or tap Add Role above.')
                  : (zh
                        ? '暂无独立角色。直接点击或拖入左侧「人物」词块会自动创建角色积木块，也可点右上角「添加角色」配合 2D 画布自由拖拽站位。'
                        : 'No characters yet. Click/drag character snippets from the left library to create character prompt blocks automatically, or click Add Role.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else if (roles.isNotEmpty && config.useCoords)
          LayoutBuilder(
            builder: (ctx, box) {
              if (box.maxWidth >= 560) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 242, child: buildStageBox()),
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
    required this.onRename,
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
  final VoidCallback onRename;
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

  Future<void> _showRoleMenu(Offset point) async {
    final original = widget;
    final zh = original.zh;
    final choice = await showMenu<String>(
      context: context,
      position: actionMenuPosition(context, point),
      items: [
        PopupMenuItem(
          value: 'target',
          enabled: !original.selected,
          child: Text(zh ? '设为写入目标' : 'Set Target'),
        ),
        PopupMenuItem(
          value: 'rename',
          child: Text(zh ? '重命名角色' : 'Rename role'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'remove',
          child: Text(
            zh ? '移除角色' : 'Remove character',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
    // Slots have no persistent ID. If the list changed, a numeric index can
    // now refer to a completely different character.
    if (!mounted ||
        choice == null ||
        !identical(original.controller, widget.controller) ||
        !identical(
          original.controller.config.characters.elementAtOrNull(original.index),
          original.role,
        )) {
      return;
    }
    switch (choice) {
      case 'target':
        original.onSelect();
      case 'rename':
        original.onRename();
      case 'remove':
        original.onDelete();
    }
  }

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
              color: hoveringDrop
                  ? palette.accentSoft
                  : (widget.selected
                        ? accent.withValues(alpha: 0.08)
                        : palette.elevatedBg),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: hoveringDrop || widget.selected
                    ? accent
                    : palette.hairline,
                width: hoveringDrop || widget.selected ? 1.8 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (ctx, headerBox) {
                    final targetBadge = hoveringDrop
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              zh ? '松手放入此角色' : 'Drop here',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          )
                        : widget.selected
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: accent.withValues(alpha: 0.55),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 11,
                                  color: accent,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  zh ? '当前写入目标' : 'Active Target',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: accent,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: widget.onSelect,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.inputBg,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: palette.hairline),
                                ),
                                child: Text(
                                  zh ? '设为写入目标' : 'Set Target',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: palette.mutedText,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          );

                    final coordsText = widget.useCoords
                        ? Text(
                            '(${widget.role.x.round()}%, ${widget.role.y.round()}%)',
                            style: StudioFonts.monoStyle(
                              size: 10.5,
                              color: palette.mutedText,
                            ),
                          )
                        : null;

                    final isNarrowHeader = headerBox.maxWidth < 400;
                    final title = GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onSecondaryTapUp: (details) =>
                          _showRoleMenu(details.globalPosition),
                      onLongPressStart: (details) =>
                          _showRoleMenu(details.globalPosition),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: DesktopPlatform.isMobile ? 44 : 24,
                        ),
                        child: Align(
                          widthFactor: 1,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            widget.role.name.isEmpty
                                ? (zh
                                      ? '角色 #${widget.index + 1}'
                                      : 'Character #${widget.index + 1}')
                                : widget.role.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    );
                    if (isNarrowHeader) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: accent,
                                  shape: BoxShape.circle,
                                ),
                                child: Text(
                                  '${widget.index + 1}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 7),
                              Expanded(child: title),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 13,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 26,
                                  minHeight: 26,
                                ),
                                tooltip: zh ? '重命名角色' : 'Rename role',
                                onPressed: widget.onRename,
                                icon: Icon(
                                  Icons.edit_outlined,
                                  color: palette.mutedText,
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 15,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                tooltip: zh ? '移除角色' : 'Remove',
                                onPressed: widget.onDelete,
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [targetBadge, ?coordsText],
                          ),
                        ],
                      );
                    }

                    return Row(
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${widget.index + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(child: title),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 13,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          constraints: const BoxConstraints(
                            minWidth: 22,
                            minHeight: 22,
                          ),
                          tooltip: zh ? '重命名角色' : 'Rename role',
                          onPressed: widget.onRename,
                          icon: Icon(
                            Icons.edit_outlined,
                            color: palette.mutedText,
                          ),
                        ),
                        if (coordsText != null) ...[
                          const SizedBox(width: 4),
                          coordsText,
                        ],
                        const SizedBox(width: 6),
                        targetBadge,
                        const Spacer(),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 15,
                          tooltip: zh ? '移除角色' : 'Remove',
                          onPressed: widget.onDelete,
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 7),
                if (c.useBlocksMode)
                  PromptBlocksList(
                    app: c,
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
                  PromptTagField(
                    app: c,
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
                PromptTagField(
                  app: c,
                  controller: _negCtrl,
                  enabled: !c.config.isV5Medium,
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
