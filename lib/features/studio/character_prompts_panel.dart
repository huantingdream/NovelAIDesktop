import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/generation_models.dart';
import '../../shared/widgets/position_grid.dart';

class CharacterPromptsPanel extends StatelessWidget {
  const CharacterPromptsPanel({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    final config = controller.config;
    final roles = config.characters;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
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
                    Icon(
                      Icons.groups_outlined,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      zh
                          ? '多角色提示词 (${roles.length}/6)'
                          : 'Character Prompts (${roles.length}/6)',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      zh ? '自定义站位' : 'Coords',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    Switch(
                      value: config.useCoords,
                      onChanged: (v) => controller.updateConfig(
                        config.copyWith(useCoords: v),
                      ),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.tonalIcon(
                      onPressed: roles.length >= 6
                          ? null
                          : controller.addCharacter,
                      icon: const Icon(
                        Icons.person_add_alt_1_rounded,
                        size: 16,
                      ),
                      label: Text(zh ? '添加角色' : 'Add Character'),
                    ),
                  ],
                ),
              ],
            ),
            if (!config.model.isV4Family) ...[
              const SizedBox(height: 6),
              Text(
                zh
                    ? '提示：多角色独立提示词仅在 V4 / V4.5 / V5 模型生效。'
                    : 'Note: Character prompts apply to V4 / V4.5 / V5 models.',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
            if (roles.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  zh ? '未添加独立角色。点击右上角「添加角色」可为每位人物单独编写正/反向词与 5×5 站位坐标。' : 'No character slots yet. Click Add Character to define per-character prompts and 5×5 coordinates.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              )
            else ...[
              const SizedBox(height: 10),
              for (var i = 0; i < roles.length; i++) ...[
                _CharacterSlotCard(
                  key: ValueKey('role-$i-${roles.length}'),
                  index: i,
                  role: roles[i],
                  useCoords: config.useCoords,
                  zh: zh,
                  onChanged: (updated) =>
                      controller.updateCharacter(i, updated),
                  onDelete: () => controller.removeCharacter(i),
                ),
                if (i < roles.length - 1) const SizedBox(height: 10),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _CharacterSlotCard extends StatefulWidget {
  const _CharacterSlotCard({
    super.key,
    required this.index,
    required this.role,
    required this.useCoords,
    required this.zh,
    required this.onChanged,
    required this.onDelete,
  });

  final int index;
  final CharacterPrompt role;
  final bool useCoords;
  final bool zh;
  final ValueChanged<CharacterPrompt> onChanged;
  final VoidCallback onDelete;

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
    final colorScheme = Theme.of(context).colorScheme;
    final zh = widget.zh;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: colorScheme.secondaryContainer,
                child: Text(
                  '${widget.index + 1}',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                widget.role.name.isEmpty
                    ? (zh
                          ? '角色 #${widget.index + 1}'
                          : 'Character #${widget.index + 1}')
                    : widget.role.name,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                tooltip: zh ? '移除角色' : 'Remove character',
                onPressed: widget.onDelete,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    TextField(
                      controller: _posCtrl,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: zh ? '角色正向提示词' : 'Character Prompt',
                        hintText: zh
                            ? '例如: girl, silver hair, red ribbon, smiling...'
                            : 'e.g. girl, silver hair, red ribbon...',
                      ),
                      onChanged: (v) =>
                          widget.onChanged(widget.role.copyWith(prompt: v)),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _negCtrl,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: zh ? '角色专属负面词' : 'Character Negative',
                        hintText: zh ? '可选...' : 'Optional...',
                      ),
                      onChanged: (v) =>
                          widget.onChanged(widget.role.copyWith(negative: v)),
                    ),
                  ],
                ),
              ),
              if (widget.useCoords) ...[
                const SizedBox(width: 12),
                PositionGrid(
                  x: widget.role.x,
                  y: widget.role.y,
                  enabled: widget.useCoords,
                  onChanged: (x, y) =>
                      widget.onChanged(widget.role.copyWith(x: x, y: y)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
