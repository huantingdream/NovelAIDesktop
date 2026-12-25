import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/prompt_models.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/prompt_tools.dart';

class PresetsTab extends StatefulWidget {
  const PresetsTab({super.key, required this.controller});

  final AppController controller;

  @override
  State<PresetsTab> createState() => _PresetsTabState();
}

class _PresetsTabState extends State<PresetsTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedGroup = '';
  bool _compactList = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _importPngAsPreset() async {
    final zh = widget.controller.strings.zh;
    const typeGroup = XTypeGroup(label: 'PNG', extensions: ['png']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;
    try {
      final bytes = await File(file.path).readAsBytes();
      final meta = PngMetadataParser.parse(bytes);
      final split = PromptTools.splitPromptParts(meta.prompt);
      final name = file.name.replaceAll(
        RegExp(r'\.png$', caseSensitive: false),
        '',
      );
      widget.controller.upsertPreset(
        Preset(
          id: '',
          name: name.isEmpty ? (zh ? 'PNG 导入预设' : 'PNG Preset') : name,
          style: split.style,
          prompt: split.prompt,
          quality: split.quality,
          negative: meta.negative,
          model: meta.modelLabel,
          width: meta.width,
          height: meta.height,
          steps: meta.steps,
          guidance: meta.scale,
          sampler: meta.sampler,
          seed: meta.seed,
          useCoords: meta.useCoords,
          roles: meta.characters,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh ? '已从 PNG 解析并保存为整套预设' : 'Imported PNG metadata as preset',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _editPresetDialog(Preset preset) async {
    final zh = widget.controller.strings.zh;
    final nameCtrl = TextEditingController(text: preset.name);
    final groupCtrl = TextEditingController(text: preset.group ?? '');
    final styleCtrl = TextEditingController(text: preset.style);
    final promptCtrl = TextEditingController(text: preset.prompt);
    final qualityCtrl = TextEditingController(text: preset.quality);
    final negCtrl = TextEditingController(text: preset.negative);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '编辑预设（画风 / 主体 / 质量词）' : 'Edit Preset'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: nameCtrl,
                        decoration: InputDecoration(
                          labelText: zh ? '预设名称' : 'Name',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: groupCtrl,
                        decoration: InputDecoration(
                          labelText: zh ? '分组' : 'Group',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: styleCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(labelText: zh ? '画风词' : 'Style'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: promptCtrl,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: zh ? '主体提示词' : 'Subject',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: qualityCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: zh ? '质量词' : 'Quality',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: negCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: zh ? '负面提示词' : 'Negative',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              final parts = PromptTools.splitPromptParts(
                [
                  styleCtrl.text,
                  promptCtrl.text,
                  qualityCtrl.text,
                ].where((e) => e.trim().isNotEmpty).join(', '),
              );
              styleCtrl.text = parts.style;
              promptCtrl.text = parts.prompt;
              qualityCtrl.text = parts.quality;
            },
            child: Text(zh ? '重新自动拆分' : 'Auto-Split'),
          ),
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

    if (ok == true) {
      widget.controller.upsertPreset(
        preset.copyWith(
          name: nameCtrl.text.trim(),
          group: groupCtrl.text.trim(),
          clearGroup: groupCtrl.text.trim().isEmpty,
          style: styleCtrl.text.trim(),
          prompt: promptCtrl.text.trim(),
          quality: qualityCtrl.text.trim(),
          negative: negCtrl.text.trim(),
        ),
      );
    }

    nameCtrl.dispose();
    groupCtrl.dispose();
    styleCtrl.dispose();
    promptCtrl.dispose();
    qualityCtrl.dispose();
    negCtrl.dispose();
  }

  Future<void> _partialApplyDialog(Preset preset) async {
    final zh = widget.controller.strings.zh;
    var applyPrompt = true;
    var applyNegative = true;
    var applyRoles = preset.roles.isNotEmpty;
    var applyParams = true;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(zh ? '按项应用：${preset.name}' : 'Partial Apply'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CheckboxListTile(
                title: Text(zh ? '正向提示词（画风 / 主体 / 质量词）' : 'Positive Prompt'),
                value: applyPrompt,
                onChanged: (v) => setS(() => applyPrompt = v == true),
              ),
              CheckboxListTile(
                title: Text(zh ? '负面提示词' : 'Negative Prompt'),
                value: applyNegative,
                onChanged: (v) => setS(() => applyNegative = v == true),
              ),
              CheckboxListTile(
                title: Text(zh ? '多角色与站位' : 'Characters & Coords'),
                value: applyRoles,
                onChanged: (v) => setS(() => applyRoles = v == true),
              ),
              CheckboxListTile(
                title: Text(zh ? '模型 / 分辨率 / 步数 / 采样器 / Seed' : 'Parameters'),
                value: applyParams,
                onChanged: (v) => setS(() => applyParams = v == true),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '应用所选项' : 'Apply Selected'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      widget.controller.applyPresetToStudio(
        preset,
        applyPrompt: applyPrompt,
        applyNegative: applyNegative,
        applyRoles: applyRoles,
        applyParams: applyParams,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh ? '已按项应用预设「${preset.name}」' : 'Applied selected fields',
          ),
          action: SnackBarAction(
            label: zh ? '前往工坊' : 'Open Studio',
            onPressed: () =>
                widget.controller.selectDestination(AppDestination.studio),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final colorScheme = Theme.of(context).colorScheme;
    final query = _searchCtrl.text.trim().toLowerCase();

    final groups =
        c.presets
            .map((p) => p.group ?? '')
            .where((g) => g.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    final list =
        c.presets.where((p) {
          if (_selectedGroup.isNotEmpty && (p.group ?? '') != _selectedGroup) {
            return false;
          }
          if (query.isEmpty) return true;
          return p.name.toLowerCase().contains(query) ||
              p.style.toLowerCase().contains(query) ||
              p.prompt.toLowerCase().contains(query) ||
              (p.group?.toLowerCase().contains(query) ?? false);
        }).toList()..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
        });

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 240,
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        hintText: zh ? '搜索预设名称或词条...' : 'Search presets...',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  IconButton(
                    tooltip: _compactList
                        ? (zh ? '卡片视图' : 'Card View')
                        : (zh ? '紧凑列表' : 'Compact List'),
                    onPressed: () =>
                        setState(() => _compactList = !_compactList),
                    icon: Icon(
                      _compactList
                          ? Icons.view_agenda_outlined
                          : Icons.view_headline_rounded,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _importPngAsPreset,
                    icon: const Icon(Icons.image_search_outlined, size: 16),
                    label: Text(zh ? '从 PNG 读图建预设' : 'Import PNG Preset'),
                  ),
                  FilledButton.icon(
                    onPressed: () {
                      final p = c.createPresetFromStudio(
                        name: zh
                            ? '工坊快照 ${c.presets.length + 1}'
                            : 'Studio Snapshot ${c.presets.length + 1}',
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            zh ? '已保存预设「${p.name}」' : 'Saved preset ${p.name}',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                    label: Text(zh ? '从工坊保存预设' : 'Save From Studio'),
                  ),
                ],
              ),
              if (groups.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    ChoiceChip(
                      label: Text(zh ? '全部分组' : 'All Groups'),
                      selected: _selectedGroup.isEmpty,
                      onSelected: (_) => setState(() => _selectedGroup = ''),
                    ),
                    for (final g in groups)
                      ChoiceChip(
                        label: Text(g),
                        selected: _selectedGroup == g,
                        onSelected: (_) => setState(() => _selectedGroup = g),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    zh ? '暂无预设' : 'No presets yet',
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final p = list[idx];
                    return Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  onPressed: () => c.togglePresetPin(p.id),
                                  icon: Icon(
                                    p.pinned
                                        ? Icons.star_rounded
                                        : Icons.star_border_rounded,
                                    color: p.pinned
                                        ? colorScheme.primary
                                        : null,
                                  ),
                                ),
                                Expanded(
                                  child: Wrap(
                                    spacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        p.name,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      if (p.group != null &&
                                          p.group!.isNotEmpty)
                                        Chip(
                                          visualDensity: VisualDensity.compact,
                                          label: Text(
                                            p.group!,
                                            style: const TextStyle(
                                              fontSize: 11,
                                            ),
                                          ),
                                        ),
                                      if (p.width != null && p.height != null)
                                        Text(
                                          '${p.width}×${p.height} · ${p.steps ?? 28}步',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                    ],
                                  ),
                                ),
                                TextButton(
                                  onPressed: () => _partialApplyDialog(p),
                                  child: Text(zh ? '按项应用' : 'Partial'),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  tooltip: zh ? '编辑预设' : 'Edit',
                                  onPressed: () => _editPresetDialog(p),
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  tooltip: zh ? '删除' : 'Delete',
                                  onPressed: () {
                                    final removed = c.deletePreset(p.id);
                                    if (removed != null) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                zh
                                                    ? '已删除预设「${removed.name}」'
                                                    : 'Deleted preset',
                                              ),
                                              action: SnackBarAction(
                                                label: zh ? '撤销' : 'Undo',
                                                onPressed: () =>
                                                    c.restorePreset(removed),
                                              ),
                                            ),
                                          );
                                    }
                                  },
                                  icon: const Icon(Icons.delete_outline),
                                ),
                                const SizedBox(width: 4),
                                FilledButton.tonal(
                                  onPressed: () {
                                    c.applyPresetToStudio(p);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          zh
                                              ? '已应用预设「${p.name}」到创作工坊'
                                              : 'Applied preset ${p.name}',
                                        ),
                                        action: SnackBarAction(
                                          label: zh ? '前往工坊' : 'Open Studio',
                                          onPressed: () => c.selectDestination(
                                            AppDestination.studio,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                  child: Text(zh ? '应用' : 'Apply'),
                                ),
                              ],
                            ),
                            if (!_compactList) ...[
                              const SizedBox(height: 6),
                              if (p.style.isNotEmpty)
                                Text(
                                  '${zh ? '画风' : 'Style'}: ${p.style}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              if (p.prompt.isNotEmpty)
                                Text(
                                  '${zh ? '主体' : 'Subject'}: ${p.prompt}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              if (p.quality.isNotEmpty)
                                Text(
                                  '${zh ? '质量' : 'Quality'}: ${p.quality}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: colorScheme.tertiary),
                                ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
