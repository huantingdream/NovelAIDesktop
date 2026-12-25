import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/account_models.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/novelai_api.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/png_metadata.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/prompt_syntax_bar.dart';
import '../../shared/widgets/resizable_split.dart';
import '../../shared/widgets/split_image_compare.dart';
import 'character_prompts_panel.dart';
import 'prompt_blocks_editor.dart';
import 'studio_snippets_drawer.dart';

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

  // Fluid desktop layout states
  double _paramsWidth = 268;
  double _canvasWidth = 410;
  bool _showParamsPane = true;
  bool _showSnippetsDrawer = false;
  bool _compareMode = false;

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
            zh
                ? '请先在「账号与用量」登录 NovelAI 或填写 Persistent Token'
                : 'Please sign in or configure your Persistent API Token first',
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
                  : 'Generated ${results.length} image(s)${savedCount > 0 ? ' (auto-saved)' : ''}',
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
                ? '已导入「${file.name}」参数（可点上方「撤回」还原）'
                : 'Imported metadata from ${file.name}',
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
    final palette = StudioPalette.of(context);

    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.enter, meta: isMac, control: !isMac):
            _onGenerate,
        SingleActivator(
          LogicalKeyboardKey.keyK,
          meta: isMac,
          control: !isMac,
        ): () =>
            setState(() => _showSnippetsDrawer = !_showSnippetsDrawer),
      },
      child: Column(
        children: [
          _buildStudioSubToolbar(context),
          Container(height: 1, color: palette.hairline),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final totalW = constraints.maxWidth;
                final isDesktopWide = totalW >= 960;

                if (!isDesktopWide) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: 390, child: _buildCanvasPane(context)),
                        const SizedBox(height: 14),
                        _buildPromptPane(context),
                        const SizedBox(height: 14),
                        _buildParamsPane(context),
                      ],
                    ),
                  );
                }

                final clampedParams = _paramsWidth.clamp(225.0, 360.0);
                final maxCanvas =
                    (totalW -
                            (_showParamsPane ? clampedParams : 0) -
                            (_showSnippetsDrawer ? 236 : 0) -
                            340)
                        .clamp(300.0, 680.0);
                final clampedCanvas = _canvasWidth.clamp(300.0, maxCanvas);

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_showParamsPane) ...[
                      SizedBox(
                        width: clampedParams,
                        child: Material(
                          color: palette.panelBg,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(14),
                            child: _buildParamsPane(context),
                          ),
                        ),
                      ),
                      ResizableSplitHandle(
                        onDragDelta: (dx) {
                          setState(() {
                            _paramsWidth = (_paramsWidth + dx).clamp(
                              225.0,
                              360.0,
                            );
                          });
                        },
                        onDoubleTap: () => setState(() => _paramsWidth = 268),
                      ),
                    ],
                    if (_showSnippetsDrawer) ...[
                      SizedBox(
                        width: 236,
                        child: StudioSnippetsDrawer(
                          controller: widget.controller,
                          onQuickInsert: (items) {
                            widget.controller.applySnippetsToStudio(
                              items: items,
                              replace: false,
                            );
                          },
                          onClose: () =>
                              setState(() => _showSnippetsDrawer = false),
                        ),
                      ),
                      Container(width: 1, color: palette.hairline),
                    ],
                    Expanded(
                      child: Material(
                        color: palette.panelBg,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: _buildPromptPane(context),
                        ),
                      ),
                    ),
                    ResizableSplitHandle(
                      onDragDelta: (dx) {
                        setState(() {
                          _canvasWidth = (_canvasWidth - dx).clamp(
                            300.0,
                            maxCanvas,
                          );
                        });
                      },
                      onDoubleTap: () => setState(() => _canvasWidth = 410),
                    ),
                    SizedBox(
                      width: clampedCanvas,
                      child: _buildCanvasPane(context),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStudioSubToolbar(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final mod = DesktopPlatform.primaryModifierLabel;

    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: palette.panelBg,
      child: Row(
        children: [
          _ToolTogglePill(
            icon: Icons.tune_rounded,
            label: zh ? '参数栏' : 'Params',
            active: _showParamsPane,
            onTap: () => setState(() => _showParamsPane = !_showParamsPane),
          ),
          const SizedBox(width: 6),
          _ToolTogglePill(
            icon: Icons.drag_indicator_rounded,
            label: zh ? '词块抽屉 ($mod+K)' : 'Snippets ($mod+K)',
            active: _showSnippetsDrawer,
            onTap: () =>
                setState(() => _showSnippetsDrawer = !_showSnippetsDrawer),
          ),
          const SizedBox(width: 10),
          Container(width: 1, height: 18, color: palette.hairline),
          const SizedBox(width: 10),
          // Blocks vs Raw pill toggle
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: palette.inputBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.hairline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _MiniSegItem(
                  label: zh ? '积木块' : 'Blocks',
                  selected: c.useBlocksMode,
                  onTap: () => c.setUseBlocksMode(true),
                ),
                _MiniSegItem(
                  label: zh ? '纯文本' : 'Raw',
                  selected: !c.useBlocksMode,
                  onTap: () => c.setUseBlocksMode(false),
                ),
              ],
            ),
          ),
          const Spacer(),
          if (c.canUndoStudio) ...[
            TextButton.icon(
              onPressed: c.undoStudioChange,
              icon: Icon(Icons.undo_rounded, size: 15, color: primary),
              label: Text(
                zh ? '撤回' : 'Undo',
                style: TextStyle(color: primary, fontSize: 12),
              ),
            ),
            const SizedBox(width: 4),
          ],
          TextButton.icon(
            onPressed: _importFromPng,
            icon: const Icon(Icons.image_search_outlined, size: 15),
            label: Text(
              zh ? '读图导参' : 'Import PNG',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 4),
          TextButton.icon(
            onPressed: _saveAsPresetDialog,
            icon: const Icon(Icons.bookmark_add_outlined, size: 15),
            label: Text(
              zh ? '存为预设' : 'Save Preset',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParamsPane(BuildContext context) {
    final c = widget.controller;
    final cfg = c.config;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          zh ? '模型与画布参数' : 'MODEL & PARAMETERS',
          style: textTheme.labelSmall?.copyWith(
            color: palette.mutedText,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 10),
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
          zh ? '快捷比例' : 'Aspect Presets',
          style: textTheme.labelSmall?.copyWith(color: palette.mutedText),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: kResolutionPresets.map((preset) {
            final active =
                cfg.width == preset.width && cfg.height == preset.height;
            return ChoiceChip(
              visualDensity: VisualDensity.compact,
              label: Text(
                '${zh ? preset.labelZh : preset.labelEn} ${preset.width}×${preset.height}',
                style: const TextStyle(fontSize: 10.5),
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
                decoration: InputDecoration(labelText: zh ? '宽' : 'W'),
                onSubmitted: (v) {
                  final n = int.tryParse(v);
                  if (n != null && n >= 64 && n <= 2048) {
                    c.updateConfig(cfg.copyWith(width: (n ~/ 64) * 64));
                  }
                },
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: zh ? '交换宽高' : 'Swap',
              icon: const Icon(Icons.swap_horiz_rounded, size: 17),
              onPressed: () => c.updateConfig(
                cfg.copyWith(width: cfg.height, height: cfg.width),
              ),
            ),
            Expanded(
              child: TextField(
                controller: _heightCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: zh ? '高' : 'H'),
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
        const SizedBox(height: 14),
        _ParamSlider(
          label: zh ? '步数 (Steps)' : 'Steps',
          valueText: '${cfg.steps}',
          value: cfg.steps.toDouble(),
          min: 10,
          max: 50,
          divisions: 40,
          onChanged: (v) => c.updateConfig(cfg.copyWith(steps: v.round())),
        ),
        _ParamSlider(
          label: zh ? '引导系数 (CFG)' : 'Prompt Guidance',
          valueText: cfg.scale.toStringAsFixed(1),
          value: cfg.scale,
          min: 1.0,
          max: 10.0,
          divisions: 90,
          onChanged: (v) => c.updateConfig(cfg.copyWith(scale: v)),
        ),
        _ParamSlider(
          label: zh ? 'CFG 重缩放' : 'CFG Rescale',
          valueText: cfg.cfgRescale.toStringAsFixed(2),
          value: cfg.cfgRescale,
          min: 0.0,
          max: 1.0,
          divisions: 20,
          onChanged: (v) => c.updateConfig(cfg.copyWith(cfgRescale: v)),
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<NaiSampler>(
          initialValue: cfg.sampler,
          isExpanded: true,
          decoration: InputDecoration(labelText: zh ? '采样器' : 'Sampler'),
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
            labelText: zh ? '噪声调度' : 'Noise Schedule',
          ),
          items: NaiNoiseSchedule.values
              .map((s) => DropdownMenuItem(value: s, child: Text(s.label)))
              .toList(),
          onChanged: (v) {
            if (v != null) c.updateConfig(cfg.copyWith(noiseSchedule: v));
          },
        ),
        const SizedBox(height: 12),
        Text(
          zh ? '单批张数' : 'Batch Size',
          style: textTheme.labelSmall?.copyWith(color: palette.mutedText),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final n in const [1, 2, 3, 4])
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: n < 4 ? 5 : 0),
                  child: GestureDetector(
                    onTap: () => c.updateConfig(cfg.copyWith(nSamples: n)),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: cfg.nSamples == n
                            ? palette.accentSoft
                            : palette.inputBg,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: cfg.nSamples == n
                              ? Theme.of(context).colorScheme.primary
                              : palette.hairline,
                        ),
                      ),
                      child: Text(
                        '$n',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: cfg.nSamples == n
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _seedCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: zh ? '种子 (空=随机)' : 'Seed (blank=random)',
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
              visualDensity: VisualDensity.compact,
              tooltip: zh ? '随机种子' : 'Randomize',
              onPressed: () => c.updateConfig(cfg.copyWith(clearSeed: true)),
              icon: const Icon(Icons.shuffle_rounded, size: 17),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            zh ? '自动质量标签' : 'Quality Tags',
            style: const TextStyle(fontSize: 12.5),
          ),
          value: cfg.qualityToggle,
          onChanged: (v) => c.updateConfig(cfg.copyWith(qualityToggle: v)),
        ),
        if (cfg.model.isV4Family)
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              zh ? 'Variety+ 多样性' : 'Variety+',
              style: const TextStyle(fontSize: 12.5),
            ),
            value: cfg.varietyPlus,
            onChanged: (v) => c.updateConfig(cfg.copyWith(varietyPlus: v)),
          )
        else ...[
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('SMEA', style: TextStyle(fontSize: 12.5)),
            value: cfg.smea,
            onChanged: (v) => c.updateConfig(cfg.copyWith(smea: v)),
          ),
          if (cfg.smea)
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('SMEA DYN', style: TextStyle(fontSize: 12.5)),
              value: cfg.smeaDyn,
              onChanged: (v) => c.updateConfig(cfg.copyWith(smeaDyn: v)),
            ),
        ],
      ],
    );
  }

  Widget _buildPromptPane(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Positive Prompt DropTarget
        DragTarget<DraggedSnippetBundle>(
          onAcceptWithDetails: (d) {
            final forcedPos = d.data.items
                .map((s) => s.copyWith(target: SnippetTarget.positive))
                .toList();
            c.applySnippetsToStudio(items: forcedPos, replace: false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  zh
                      ? '已拖入「${d.data.title}」到正向提示词'
                      : 'Dropped ${d.data.title} into Positive Prompt',
                ),
              ),
            );
          },
          builder: (ctx, candidates, _) {
            final hovering = candidates.isNotEmpty;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: EdgeInsets.all(hovering ? 10 : 0),
              decoration: BoxDecoration(
                color: hovering ? palette.accentSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                border: hovering
                    ? Border.all(color: primary, width: 1.5)
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        zh ? '正向提示词编排' : 'POSITIVE PROMPT',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.mutedText,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                      ),
                      if (hovering) ...[
                        const SizedBox(width: 8),
                        Text(
                          zh ? '松手追加到正向区' : 'Release to append',
                          style: TextStyle(
                            fontSize: 11,
                            color: primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (c.useBlocksMode)
                    PromptBlocksEditor(controller: c)
                  else ...[
                    TextField(
                      controller: _rawPromptCtrl,
                      minLines: 4,
                      maxLines: 9,
                      decoration: InputDecoration(
                        hintText: zh ? '输入英文标签或 V5 自然语言描述，或直接拖入词块...' : 'Enter English tags or natural language prompt...',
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
            );
          },
        ),
        const SizedBox(height: 18),
        Container(height: 1, color: palette.hairline),
        const SizedBox(height: 14),
        // Negative Prompt DropTarget
        DragTarget<DraggedSnippetBundle>(
          onAcceptWithDetails: (d) {
            final forcedNeg = d.data.items
                .map((s) => s.copyWith(target: SnippetTarget.negative))
                .toList();
            c.applySnippetsToStudio(items: forcedNeg, replace: false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  zh
                      ? '已拖入「${d.data.title}」到负面提示词'
                      : 'Dropped ${d.data.title} into Negative Prompt',
                ),
              ),
            );
          },
          builder: (ctx, candidates, _) {
            final hovering = candidates.isNotEmpty;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: EdgeInsets.all(hovering ? 10 : 0),
              decoration: BoxDecoration(
                color: hovering
                    ? Theme.of(context).colorScheme.errorContainer
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: hovering
                    ? Border.all(
                        color: Theme.of(context).colorScheme.error,
                        width: 1.5,
                      )
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    zh ? '负面提示词 (UNDESIRED CONTENT)' : 'UNDESIRED CONTENT',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.mutedText,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _negPromptCtrl,
                    minLines: 2,
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: zh
                          ? '排除不想出现的元素，或从词块抽屉拖入负面词...'
                          : 'Tags to avoid...',
                    ),
                    onChanged: (v) =>
                        c.updateConfig(c.config.copyWith(negativePrompt: v)),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 18),
        Container(height: 1, color: palette.hairline),
        const SizedBox(height: 14),
        CharacterPromptsPanel(controller: c),
      ],
    );
  }

  Widget _buildCanvasPane(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final isOpus =
        c.subscription?.tier == SubscriptionTier.opus &&
        (c.subscription?.active ?? false);
    final estCost = NovelAiImageService.estimateAnlasCost(
      c.config,
      isOpus: isOpus,
    );
    final selected = c.selectedResult;
    final mod = DesktopPlatform.primaryModifierLabel;
    final canCompare = c.sessionResults.length >= 2;
    final compareIndex = c.selectedResultIndex == 0 ? 1 : 0;

    return Container(
      color: palette.canvasBg,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Generate CTA button
          FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
            ),
            onPressed: c.isGenerating ? null : _onGenerate,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (c.isGenerating)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  const Icon(Icons.auto_awesome_rounded, size: 17),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    c.isGenerating
                        ? (zh ? '正在生成...' : 'Generating...')
                        : (zh
                              ? '立即生图 ($mod+Enter) · ${estCost == 0 ? 'Opus 免费' : '~$estCost Anlas'}'
                              : 'Generate ($mod+Enter) · ${estCost == 0 ? 'Opus Free' : '~$estCost Anlas'}'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                c.archive.autoSave
                    ? Icons.check_circle_outline_rounded
                    : Icons.pause_circle_outline_rounded,
                size: 13,
                color: c.archive.autoSave ? primary : palette.mutedText,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  c.archive.autoSave
                      ? (zh
                            ? '自动存图：${c.archive.dirTemplate}/${c.archive.fileTemplate}.png'
                            : 'Auto-save: ${c.archive.dirTemplate}/${c.archive.fileTemplate}.png')
                      : (zh ? '自动存图已关闭' : 'Auto-save OFF'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: palette.mutedText, fontSize: 11),
                ),
              ),
              if (canCompare)
                _ToolTogglePill(
                  icon: Icons.compare_rounded,
                  label: zh ? '双图对比' : 'Compare',
                  active: _compareMode,
                  onTap: () => setState(() => _compareMode = !_compareMode),
                ),
            ],
          ),
          if (c.generationError != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                c.generationError!,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          // Architectural dot-grid preview stage
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: palette.canvasBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: palette.hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: _DotGridPainter(color: palette.dotColor),
                  ),
                  if (selected == null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(
                                color: palette.elevatedBg,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: palette.hairline),
                              ),
                              child: Icon(
                                Icons.auto_awesome_outlined,
                                size: 26,
                                color: primary,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              zh ? '创作画布就绪' : 'Studio Canvas Ready',
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              zh
                                  ? '拖入任意 NovelAI 原图 PNG 可一键解析参数\n拖动中间分割线可自由调整各栏宽度'
                                  : 'Drop any NovelAI PNG anywhere to import metadata\nDrag panel dividers to resize freely',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: palette.mutedText,
                                    height: 1.5,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (_compareMode && canCompare)
                    SplitImageCompare(
                      leftBytes: selected.bytes,
                      rightBytes: c.sessionResults[compareIndex].bytes,
                      leftLabel: 'Seed ${selected.seed}',
                      rightLabel: 'Seed ${c.sessionResults[compareIndex].seed}',
                    )
                  else
                    InteractiveViewer(
                      minScale: 0.5,
                      maxScale: 5.0,
                      child: Center(
                        child: Image.memory(
                          selected.bytes,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (selected != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    'Seed ${selected.seed}',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    '${selected.width}×${selected.height}',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                TextButton.icon(
                  onPressed: () =>
                      c.updateConfig(c.config.copyWith(seed: selected.seed)),
                  icon: const Icon(Icons.lock_outline_rounded, size: 14),
                  label: Text(
                    zh ? '锁定种子' : 'Lock Seed',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                if (selected.savedPath != null)
                  TextButton.icon(
                    onPressed: () =>
                        PlatformOpener.revealFile(selected.savedPath!),
                    icon: const Icon(Icons.folder_open_rounded, size: 14),
                    label: Text(
                      zh ? '定位文件' : 'Reveal',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
            ),
          ],
          if (c.sessionResults.length > 1) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 62,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: c.sessionResults.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, idx) {
                  final item = c.sessionResults[idx];
                  final active = idx == c.selectedResultIndex;
                  return InkWell(
                    onTap: () => c.selectSessionResult(idx),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 62,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: active ? primary : palette.hairline,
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
    );
  }
}

class _ParamSlider extends StatelessWidget {
  const _ParamSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: palette.mutedText),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              valueText,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _ToolTogglePill extends StatelessWidget {
  const _ToolTogglePill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: active ? palette.accentSoft : palette.inputBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? primary.withValues(alpha: 0.6) : palette.hairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? primary : palette.mutedText),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? primary : palette.mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniSegItem extends StatelessWidget {
  const _MiniSegItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? palette.elevatedBg : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? primary : palette.mutedText,
          ),
        ),
      ),
    );
  }
}

class _DotGridPainter extends CustomPainter {
  const _DotGridPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const step = 22.0;
    for (var x = step; x < size.width; x += step) {
      for (var y = step; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 1.0, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGridPainter oldDelegate) =>
      oldDelegate.color != color;
}
