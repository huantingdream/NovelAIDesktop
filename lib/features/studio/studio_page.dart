import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/account_models.dart';
import '../../core/models/generation_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/novelai_api.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/png_metadata.dart';
import '../../shared/widgets/prompt_syntax_bar.dart';
import 'character_prompts_panel.dart';
import 'prompt_blocks_editor.dart';

class StudioPage extends StatefulWidget {
  const StudioPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<StudioPage> createState() => _StudioPageState();
}

class _StudioPageState extends State<StudioPage> {
  late final TextEditingController _rawPromptCtrl;
  late final TextEditingController _negPromptCtrl;
  late final TextEditingController _seedCtrl;
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.config;
    _rawPromptCtrl = TextEditingController(text: cfg.prompt);
    _negPromptCtrl = TextEditingController(text: cfg.negativePrompt);
    _seedCtrl = TextEditingController(text: cfg.seed?.toString() ?? '');
    _widthCtrl = TextEditingController(text: cfg.width.toString());
    _heightCtrl = TextEditingController(text: cfg.height.toString());
    widget.controller.addListener(_syncControllers);
  }

  void _syncControllers() {
    final cfg = widget.controller.config;
    if (_rawPromptCtrl.text != cfg.prompt) _rawPromptCtrl.text = cfg.prompt;
    if (_negPromptCtrl.text != cfg.negativePrompt) {
      _negPromptCtrl.text = cfg.negativePrompt;
    }
    final seedStr = cfg.seed?.toString() ?? '';
    if (_seedCtrl.text != seedStr) _seedCtrl.text = seedStr;
    final wStr = cfg.width.toString();
    if (_widthCtrl.text != wStr) _widthCtrl.text = wStr;
    final hStr = cfg.height.toString();
    if (_heightCtrl.text != hStr) _heightCtrl.text = hStr;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncControllers);
    _rawPromptCtrl.dispose();
    _negPromptCtrl.dispose();
    _seedCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    super.dispose();
  }

  Future<void> _onGenerate() async {
    final zh = widget.controller.strings.zh;
    if (!widget.controller.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh ? '请先在「账号与用量」登录 NovelAI 账号或填写 Persistent Token' : 'Please sign in or set a Persistent API Token in Account first',
          ),
          action: SnackBarAction(
            label: zh ? '前往登录' : 'Sign In',
            onPressed: () =>
                widget.controller.selectDestination(AppDestination.account),
          ),
        ),
      );
      return;
    }
    try {
      final results = await widget.controller.generateImages();
      if (!mounted) return;
      if (results.isNotEmpty) {
        final savedCount = results.where((r) => r.savedPath != null).length;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              zh
                  ? '生图完成：共 ${results.length} 张${savedCount > 0 ? '，已自动保存至本地' : ''}'
                  : 'Generated ${results.length} image(s)${savedCount > 0 ? ' and auto-saved locally' : ''}',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _importFromPng() async {
    final zh = widget.controller.strings.zh;
    const typeGroup = XTypeGroup(label: 'PNG', extensions: ['png']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;
    try {
      final bytes = await File(file.path).readAsBytes();
      final meta = PngMetadataParser.parse(bytes);
      widget.controller.importMetadataToStudio(meta);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '已从 PNG 导入提示词、角色与参数（可点击上方「撤回」还原）'
                : 'Imported prompt, characters, and settings from PNG',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _saveAsPresetDialog() async {
    final zh = widget.controller.strings.zh;
    final nameCtrl = TextEditingController(
      text: widget.controller.activePresetName.isNotEmpty
          ? widget.controller.activePresetName
          : (zh ? '新预设' : 'New Preset'),
    );
    final groupCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '保存当前配置为整套预设' : 'Save Current Studio as Preset'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: zh ? '预设名称' : 'Preset Name',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: groupCtrl,
                decoration: InputDecoration(
                  labelText: zh ? '分组（可选）' : 'Group (optional)',
                  hintText: zh ? '例如：日常 / 赛璐璐 / 角色' : 'e.g. Anime / Portraits',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '保存预设' : 'Save'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      widget.controller.createPresetFromStudio(
        name: nameCtrl.text,
        group: groupCtrl.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '已保存预设（自动拆分画风 / 主体 / 质量词）'
                : 'Preset saved with auto-split prompts',
          ),
        ),
      );
    }
    nameCtrl.dispose();
    groupCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isMac = DesktopPlatform.isMacOS;
    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.enter, meta: isMac, control: !isMac):
            _onGenerate,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 1120;
          final medium = constraints.maxWidth >= 820;

          if (wide) {
            return Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 290,
                    child: SingleChildScrollView(
                      child: _buildParametersColumn(context),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    flex: 5,
                    child: SingleChildScrollView(
                      child: _buildPromptColumn(context),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(flex: 4, child: _buildPreviewColumn(context)),
                ],
              ),
            );
          }

          if (medium) {
            return Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 6,
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          _buildPromptColumn(context),
                          const SizedBox(height: 14),
                          _buildParametersColumn(context),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(flex: 5, child: _buildPreviewColumn(context)),
                ],
              ),
            );
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: 400, child: _buildPreviewColumn(context)),
                const SizedBox(height: 14),
                _buildPromptColumn(context),
                const SizedBox(height: 14),
                _buildParametersColumn(context),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildParametersColumn(BuildContext context) {
    final c = widget.controller;
    final cfg = c.config;
    final zh = c.strings.zh;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, size: 18, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  zh ? '模型与画布参数' : 'Model & Parameters',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<NaiModel>(
              initialValue: cfg.model,
              isExpanded: true,
              decoration: InputDecoration(labelText: zh ? '生图模型' : 'Model'),
              items: NaiModel.values
                  .map(
                    (m) => DropdownMenuItem(
                      value: m,
                      child: Text(m.label, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) c.updateConfig(cfg.copyWith(model: v));
              },
            ),
            const SizedBox(height: 12),
            Text(
              zh ? '快捷分辨率' : 'Resolution Presets',
              style: textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: kResolutionPresets.map((preset) {
                final active =
                    cfg.width == preset.width && cfg.height == preset.height;
                return ChoiceChip(
                  label: Text(
                    '${zh ? preset.labelZh : preset.labelEn} ${preset.width}×${preset.height}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  selected: active,
                  onSelected: (_) => c.updateConfig(
                    cfg.copyWith(width: preset.width, height: preset.height),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _widthCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: zh ? '宽' : 'Width'),
                    onSubmitted: (v) {
                      final n = int.tryParse(v);
                      if (n != null && n >= 64 && n <= 2048) {
                        c.updateConfig(cfg.copyWith(width: (n ~/ 64) * 64));
                      }
                    },
                  ),
                ),
                IconButton(
                  tooltip: zh ? '交换宽高' : 'Swap W/H',
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  onPressed: () => c.updateConfig(
                    cfg.copyWith(width: cfg.height, height: cfg.width),
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _heightCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: zh ? '高' : 'Height'),
                    onSubmitted: (v) {
                      final n = int.tryParse(v);
                      if (n != null && n >= 64 && n <= 2048) {
                        c.updateConfig(cfg.copyWith(height: (n ~/ 64) * 64));
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    zh ? '步数 (Steps)' : 'Steps',
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text('${cfg.steps}', style: textTheme.labelLarge),
              ],
            ),
            Slider(
              value: cfg.steps.toDouble(),
              min: 10,
              max: 50,
              divisions: 40,
              onChanged: (v) => c.updateConfig(cfg.copyWith(steps: v.round())),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    zh ? '提示词引导 (CFG)' : 'Prompt Guidance',
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text(cfg.scale.toStringAsFixed(1), style: textTheme.labelLarge),
              ],
            ),
            Slider(
              value: cfg.scale,
              min: 1.0,
              max: 10.0,
              divisions: 90,
              onChanged: (v) => c.updateConfig(cfg.copyWith(scale: v)),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    zh ? 'CFG 重缩放 (Rescale)' : 'CFG Rescale',
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  cfg.cfgRescale.toStringAsFixed(2),
                  style: textTheme.labelLarge,
                ),
              ],
            ),
            Slider(
              value: cfg.cfgRescale,
              min: 0.0,
              max: 1.0,
              divisions: 20,
              onChanged: (v) => c.updateConfig(cfg.copyWith(cfgRescale: v)),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<NaiSampler>(
              initialValue: cfg.sampler,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: zh ? '采样器 (Sampler)' : 'Sampler',
              ),
              items: NaiSampler.values
                  .map((s) => DropdownMenuItem(value: s, child: Text(s.label)))
                  .toList(),
              onChanged: (v) {
                if (v != null) c.updateConfig(cfg.copyWith(sampler: v));
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<NaiNoiseSchedule>(
              initialValue: cfg.noiseSchedule,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: zh ? '噪声调度 (Schedule)' : 'Noise Schedule',
              ),
              items: NaiNoiseSchedule.values
                  .map((s) => DropdownMenuItem(value: s, child: Text(s.label)))
                  .toList(),
              onChanged: (v) {
                if (v != null) c.updateConfig(cfg.copyWith(noiseSchedule: v));
              },
            ),
            const SizedBox(height: 12),
            Text(zh ? '单批生成张数' : 'Batch Size', style: textTheme.bodySmall),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 1, label: Text('1')),
                ButtonSegment(value: 2, label: Text('2')),
                ButtonSegment(value: 3, label: Text('3')),
                ButtonSegment(value: 4, label: Text('4')),
              ],
              selected: {cfg.nSamples},
              onSelectionChanged: (s) =>
                  c.updateConfig(cfg.copyWith(nSamples: s.first)),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _seedCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: zh ? '随机种子 (留空随机)' : 'Seed (blank = random)',
                    ),
                    onChanged: (v) {
                      final trimmed = v.trim();
                      if (trimmed.isEmpty) {
                        c.updateConfig(cfg.copyWith(clearSeed: true));
                      } else {
                        final parsed = int.tryParse(trimmed);
                        if (parsed != null) {
                          c.updateConfig(cfg.copyWith(seed: parsed));
                        }
                      }
                    },
                  ),
                ),
                IconButton(
                  tooltip: zh ? '清空为随机种子' : 'Randomize seed',
                  onPressed: () =>
                      c.updateConfig(cfg.copyWith(clearSeed: true)),
                  icon: const Icon(Icons.shuffle_rounded, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(zh ? '自动质量标签' : 'Quality Tags'),
              value: cfg.qualityToggle,
              onChanged: (v) => c.updateConfig(cfg.copyWith(qualityToggle: v)),
            ),
            if (cfg.model.isV4Family)
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(zh ? 'Variety+ 多样性增强' : 'Variety+'),
                value: cfg.varietyPlus,
                onChanged: (v) => c.updateConfig(cfg.copyWith(varietyPlus: v)),
              )
            else ...[
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('SMEA'),
                value: cfg.smea,
                onChanged: (v) => c.updateConfig(cfg.copyWith(smea: v)),
              ),
              if (cfg.smea)
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('SMEA DYN'),
                  value: cfg.smeaDyn,
                  onChanged: (v) => c.updateConfig(cfg.copyWith(smeaDyn: v)),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPromptColumn(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.edit_note_rounded,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          zh ? '正向提示词编排' : 'Positive Prompt',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: true,
                          label: Text(zh ? '积木块' : 'Blocks'),
                          icon: const Icon(
                            Icons.view_agenda_outlined,
                            size: 15,
                          ),
                        ),
                        ButtonSegment(
                          value: false,
                          label: Text(zh ? '纯文本' : 'Raw'),
                          icon: const Icon(Icons.notes_rounded, size: 15),
                        ),
                      ],
                      selected: {c.useBlocksMode},
                      onSelectionChanged: (s) => c.setUseBlocksMode(s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.extension_outlined, size: 16),
                      label: Text(zh ? '词块库 / AI 转换' : 'Snippets & AI'),
                      onPressed: () =>
                          c.selectDestination(AppDestination.workshop),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.image_search_outlined, size: 16),
                      label: Text(zh ? '读图导参 (PNG)' : 'Import PNG Meta'),
                      onPressed: _importFromPng,
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.bookmark_add_outlined, size: 16),
                      label: Text(zh ? '存为整套预设' : 'Save Preset'),
                      onPressed: _saveAsPresetDialog,
                    ),
                    if (c.canUndoStudio)
                      ActionChip(
                        avatar: Icon(
                          Icons.undo_rounded,
                          size: 16,
                          color: colorScheme.primary,
                        ),
                        label: Text(
                          zh
                              ? '撤回 (${c.undoLabel ?? '上次修改'})'
                              : 'Undo (${c.undoLabel ?? 'last'})',
                        ),
                        onPressed: c.undoStudioChange,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (c.useBlocksMode)
                  PromptBlocksEditor(controller: c)
                else ...[
                  TextField(
                    controller: _rawPromptCtrl,
                    minLines: 4,
                    maxLines: 9,
                    decoration: InputDecoration(
                      hintText: zh
                          ? '输入英文标签或 V5 自然语言描述...'
                          : 'Enter English tags or natural language prompt...',
                    ),
                    onChanged: (v) => c.updateConfig(
                      c.config.copyWith(prompt: v),
                      syncBlocksFromRaw: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  PromptSyntaxBar(
                    controller: _rawPromptCtrl,
                    zh: zh,
                    onChanged: (v) => c.updateConfig(
                      c.config.copyWith(prompt: v),
                      syncBlocksFromRaw: true,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.block_rounded,
                      size: 18,
                      color: colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      zh ? '负面提示词 (Undesired Content)' : 'Undesired Content',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _negPromptCtrl,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                    hintText: zh
                        ? '排除不想出现的元素，如 lowres, bad anatomy, watermark...'
                        : 'Tags to avoid...',
                  ),
                  onChanged: (v) =>
                      c.updateConfig(c.config.copyWith(negativePrompt: v)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        CharacterPromptsPanel(controller: c),
      ],
    );
  }

  Widget _buildPreviewColumn(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isOpus =
        c.subscription?.tier == SubscriptionTier.opus &&
        (c.subscription?.active ?? false);
    final estCost = NovelAiImageService.estimateAnlasCost(
      c.config,
      isOpus: isOpus,
    );
    final selected = c.selectedResult;
    final mod = DesktopPlatform.primaryModifierLabel;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: c.isGenerating ? null : _onGenerate,
              icon: c.isGenerating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    )
                  : const Icon(Icons.auto_awesome_rounded),
              label: Text(
                c.isGenerating
                    ? (zh ? '正在向 NovelAI 生成中...' : 'Generating...')
                    : (zh
                          ? '立即生图 ($mod+Enter) · ${estCost == 0 ? 'Opus 免费' : '约 $estCost Anlas'}'
                          : 'Generate ($mod+Enter) · ${estCost == 0 ? 'Opus Free' : '~$estCost Anlas'}'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  c.archive.autoSave
                      ? Icons.save_alt_rounded
                      : Icons.save_outlined,
                  size: 14,
                  color: c.archive.autoSave
                      ? colorScheme.tertiary
                      : colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    c.archive.autoSave
                        ? (zh
                              ? '自动存图已开启：${c.archive.dirTemplate}/${c.archive.fileTemplate}.png'
                              : 'Auto-save ON: ${c.archive.dirTemplate}/${c.archive.fileTemplate}.png')
                        : (zh ? '自动本地存图已关闭' : 'Auto-save OFF'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            if (c.generationError != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  c.generationError!,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: selected == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.image_outlined,
                                size: 48,
                                color: colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                zh ? '实时出图预览区' : 'Live Generation Canvas',
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                zh ? '支持滚轮缩放与拖拽检视，生成后自动按规则保存带完整元数据的原图 PNG。' : 'Supports zoom/pan inspection and auto-saves full-metadata PNGs locally.',
                                textAlign: TextAlign.center,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : InteractiveViewer(
                        minScale: 0.5,
                        maxScale: 5.0,
                        child: Center(
                          child: Image.memory(
                            selected.bytes,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
              ),
            ),
            if (selected != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Chip(
                    label: Text(
                      'Seed: ${selected.seed}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  Chip(
                    label: Text(
                      '${selected.width}×${selected.height}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        c.updateConfig(c.config.copyWith(seed: selected.seed)),
                    icon: const Icon(Icons.lock_outline_rounded, size: 15),
                    label: Text(zh ? '锁定种子' : 'Use Seed'),
                  ),
                  if (selected.savedPath != null)
                    TextButton.icon(
                      onPressed: () =>
                          PlatformOpener.revealFile(selected.savedPath!),
                      icon: const Icon(Icons.folder_open_rounded, size: 15),
                      label: Text(zh ? '打开所在位置' : 'Reveal File'),
                    ),
                ],
              ),
            ],
            if (c.sessionResults.length > 1) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 68,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: c.sessionResults.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, idx) {
                    final item = c.sessionResults[idx];
                    final active = idx == c.selectedResultIndex;
                    return InkWell(
                      onTap: () => c.selectSessionResult(idx),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 68,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: active
                                ? colorScheme.primary
                                : colorScheme.outlineVariant,
                            width: active ? 2 : 1,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Image.memory(item.bytes, fit: BoxFit.cover),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
