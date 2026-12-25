import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/character_stage_2d.dart';
import '../../shared/widgets/studio_controls.dart';
import 'studio_snippets_drawer.dart';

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
                Icon(Icons.groups_outlined, size: 17, color: primary),
                const SizedBox(width: 7),
                Text(
                  zh
                      ? '多角色与 2D 站位 (${roles.length}/6)'
                      : 'Characters & 2D Stage (${roles.length}/6)',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  zh ? '自定义站位' : 'Coords',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: palette.mutedText),
                ),
                StudioSwitch(
                  value: config.useCoords,
                  onChanged: (v) =>
                      c.updateConfig(config.copyWith(useCoords: v)),
                ),
                const SizedBox(width: 4),
                OutlinedButton.icon(
                  onPressed: roles.length >= 6 ? null : c.addCharacter,
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 15),
                  label: Text(zh ? '添加角色' : 'Add Role'),
                ),
              ],
            ),
          ],
        ),
        if (!config.model.isV4Family) ...[
          const SizedBox(height: 6),
          Text(
            zh
                ? '提示：多角色提示词仅在 V4 / V4.5 / V5 模型生效。'
                : 'Note: Character prompts apply to V4 / V4.5 / V5 models.',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: palette.mutedText),
          ),
        ],
        const SizedBox(height: 10),
        if (roles.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.inputBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.hairline),
            ),
            child: Text(
              zh
                  ? '暂无独立角色。点击右上角「添加角色」后，可在 2D 比例画布上直接拖动各角色站位，也支持把词块直接拖到指定角色框内。'
                  : 'No characters yet. Add characters to drag them on a live 2D stage or drop snippets straight into each role.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: palette.mutedText),
            ),
          )
        else ...[
          if (config.useCoords) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.elevatedBg,
                borderRadius: BorderRadius.circular(10),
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
            ),
            const SizedBox(height: 10),
          ],
          for (var i = 0; i < roles.length; i++) ...[
            _CharacterSlotCard(
              key: ValueKey('role-$i-${roles.length}'),
              index: i,
              role: roles[i],
              selected: i == _selectedRoleIndex,
              useCoords: config.useCoords,
              zh: zh,
              onSelect: () => setState(() => _selectedRoleIndex = i),
              onChanged: (updated) => c.updateCharacter(i, updated),
              onDelete: () => c.removeCharacter(i),
              onDropSnippets: (bundle) {
                // Force dropped snippets into this exact character slot!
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
      ],
    );
  }
}

class _CharacterSlotCard extends StatefulWidget {
  const _CharacterSlotCard({
    super.key,
    required this.index,
    required this.role,
    required this.selected,
    required this.useCoords,
    required this.zh,
    required this.onSelect,
    required this.onChanged,
    required this.onDelete,
    required this.onDropSnippets,
  });

  final int index;
  final CharacterPrompt role;
  final bool selected;
  final bool useCoords;
  final bool zh;
  final VoidCallback onSelect;
  final ValueChanged<CharacterPrompt> onChanged;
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
    final palette = StudioPalette.of(context);
    final zh = widget.zh;
    final accent = CharacterStage2D
        .tokenColors[widget.index % CharacterStage2D.tokenColors.length];

    return DragTarget<DraggedSnippetBundle>(
      onAcceptWithDetails: (d) => widget.onDropSnippets(d.data),
      builder: (context, candidateData, rejectedData) {
        final hoveringDrop = candidateData.isNotEmpty;

        return GestureDetector(
          onTap: widget.onSelect,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: hoveringDrop ? palette.accentSoft : palette.elevatedBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: hoveringDrop
                    ? accent
                    : (widget.selected
                          ? accent.withValues(alpha: 0.7)
                          : palette.hairline),
                width: hoveringDrop ? 1.8 : 1,
              ),
            ),
            child: Column(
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
                    const SizedBox(width: 8),
                    Text(
                      widget.role.name.isEmpty
                          ? (zh
                                ? '角色 #${widget.index + 1}'
                                : 'Character #${widget.index + 1}')
                          : widget.role.name,
                      style: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (widget.useCoords) ...[
                      const SizedBox(width: 8),
                      Text(
                        '(${widget.role.x.round()}%, ${widget.role.y.round()}%)',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: palette.mutedText),
                      ),
                    ],
                    if (hoveringDrop) ...[
                      const SizedBox(width: 8),
                      Text(
                        zh ? '松手放入此角色' : 'Drop into role',
                        style: TextStyle(
                          fontSize: 11,
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const Spacer(),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 16,
                      tooltip: zh ? '移除角色' : 'Remove',
                      onPressed: widget.onDelete,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _posCtrl,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: zh ? '角色正向提示词' : 'Character Prompt',
                    hintText: zh
                        ? '输入角色外貌、服装与动作，或直接拖入词块...'
                        : 'Appearance, outfit, pose, or drop snippet here...',
                  ),
                  onChanged: (v) =>
                      widget.onChanged(widget.role.copyWith(prompt: v)),
                ),
                const SizedBox(height: 7),
                TextField(
                  controller: _negCtrl,
                  minLines: 1,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: zh ? '角色专属负面词（可选）' : 'Character Negative',
                  ),
                  onChanged: (v) =>
                      widget.onChanged(widget.role.copyWith(negative: v)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
