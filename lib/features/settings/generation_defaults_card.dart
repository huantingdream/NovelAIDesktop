import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/generation_defaults.dart';
import '../../core/models/generation_models.dart';
import '../../shared/widgets/responsive_pair.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/studio_controls.dart';

class GenerationDefaultsCard extends StatelessWidget {
  const GenerationDefaultsCard({super.key, required this.controller});

  final AppController controller;

  bool get _zh => controller.strings.zh;

  Widget _pair(Widget first, Widget second) => ResponsivePair(
    first: first,
    second: second,
    minRowWidth: 500,
    secondFlex: 1,
    spacing: 14,
  );

  Widget _choice<T extends Object>(
    String label,
    T selected,
    Map<T, String> choices,
    ValueChanged<T> onSelected,
  ) => DropdownButtonFormField<T>(
    key: ValueKey((label, selected)),
    initialValue: selected,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final entry in choices.entries)
        DropdownMenuItem(
          value: entry.key,
          child: Text(
            entry.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (value) {
      if (value != null) onSelected(value);
    },
  );

  Future<void> _editSize(BuildContext context, GenerationConfig cfg) async {
    final zh = _zh;
    var width = cfg.width;
    var height = cfg.height;
    final size = await showDialog<(int, int)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final valid = GenerationDefaults.isValidSize(width, height);
          Widget dimension(
            String label,
            int value,
            ValueChanged<int> change,
          ) => Expanded(
            child: TextFormField(
              initialValue: '$value',
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: label, suffixText: 'px'),
              onChanged: (raw) {
                final n = raw.length <= 4 ? int.tryParse(raw, radix: 10) : null;
                update(() => change(n ?? 0));
              },
            ),
          );
          return AlertDialog(
            title: Text(zh ? '自定义启动尺寸' : 'Custom startup size'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 10,
                  children: [
                    dimension(zh ? '宽' : 'Width', width, (v) => width = v),
                    dimension(zh ? '高' : 'Height', height, (v) => height = v),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  zh ? '宽高应为 64 的倍数，范围为 64 至 2048，总像素不超过 3,145,728。' : 'Use multiples of 64 from 64 to 2048 px, up to 3,145,728 pixels in total.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: valid ? null : Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ),
            scrollable: true,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                onPressed: valid
                    ? () => Navigator.pop(context, (width, height))
                    : null,
                child: Text(zh ? '保存' : 'Save'),
              ),
            ],
          );
        },
      ),
    );
    if (size == null || !context.mounted) return;
    controller.setGenerationDefaults(
      controller.generationDefaults.config.copyWith(
        width: size.$1,
        height: size.$2,
      ),
    );
  }

  Widget _size(BuildContext context, GenerationConfig cfg) {
    final size = (cfg.width, cfg.height);
    final labels = {
      for (final preset in kResolutionPresets)
        (
          preset.width,
          preset.height,
        ): '${preset.width} × ${preset.height} · ${_zh ? preset.labelZh : preset.labelEn}',
    };
    labels[size] ??= '${cfg.width} × ${cfg.height} · ${_zh ? '自定义' : 'Custom'}';
    return Row(
      children: [
        Expanded(
          child: _choice(
            _zh ? '默认尺寸与版型' : 'Default size and orientation',
            size,
            labels,
            (v) => controller.setGenerationDefaults(
              cfg.copyWith(width: v.$1, height: v.$2),
            ),
          ),
        ),
        IconButton(
          tooltip: _zh ? '交换宽高' : 'Swap width and height',
          onPressed: cfg.width == cfg.height
              ? null
              : () => controller.setGenerationDefaults(
                  cfg.copyWith(width: cfg.height, height: cfg.width),
                ),
          icon: const Icon(Icons.swap_horiz_rounded, size: 18),
        ),
        IconButton(
          tooltip: _zh ? '自定义启动尺寸' : 'Custom startup size',
          onPressed: () => _editSize(context, cfg),
          icon: const Icon(Icons.edit_outlined, size: 17),
        ),
      ],
    );
  }

  Widget _advanced(BuildContext context, GenerationConfig cfg) {
    final zh = _zh;
    final save = controller.setGenerationDefaults;
    final guidance = StudioParamSlider(
      label: zh ? '引导系数 (CFG)' : 'Prompt guidance',
      valueText: cfg.scale.toStringAsFixed(1),
      value: cfg.scale,
      min: 1,
      max: 10,
      divisions: 90,
      onChanged: (v) => save(cfg.copyWith(scale: v), debounce: true),
    );
    final schedule = _choice(
      zh ? '噪声调度' : 'Noise schedule',
      cfg.noiseSchedule,
      {for (final n in NaiNoiseSchedule.values) n: n.label},
      (v) => save(cfg.copyWith(noiseSchedule: v)),
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(top: 6, bottom: 10),
      title: Text(
        zh ? '更多生成参数' : 'More generation settings',
        style: Theme.of(context).textTheme.labelLarge,
      ),
      children: [
        Column(
          spacing: 12,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cfg.isV5Medium) ...[
              Text(
                zh ? 'Medium 固定为 14 步和 Euler Ancestral，暂停负面预设与 CFG 重缩放。' : 'Medium uses 14 steps and Euler Ancestral. UC presets and CFG rescale are paused.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              _pair(guidance, schedule),
            ] else ...[
              _pair(
                StudioParamSlider(
                  label: zh ? '步数' : 'Steps',
                  valueText: '${cfg.steps}',
                  value: cfg.steps.toDouble(),
                  min: 10,
                  max: 50,
                  divisions: 40,
                  onChanged: (v) =>
                      save(cfg.copyWith(steps: v.round()), debounce: true),
                ),
                guidance,
              ),
              _pair(
                _choice(zh ? '采样器' : 'Sampler', cfg.sampler, {
                  for (final s in NaiSampler.values) s: s.label,
                }, (v) => save(cfg.copyWith(sampler: v))),
                schedule,
              ),
              _pair(
                StudioParamSlider(
                  label: zh ? 'CFG 重缩放' : 'CFG rescale',
                  valueText: cfg.cfgRescale.toStringAsFixed(2),
                  value: cfg.cfgRescale,
                  min: 0,
                  max: 1,
                  divisions: 20,
                  onChanged: (v) =>
                      save(cfg.copyWith(cfgRescale: v), debounce: true),
                ),
                _choice(
                  zh ? '负面预设' : 'Undesired content preset',
                  cfg.effectiveUcPreset,
                  {
                    0: zh ? '重度' : 'Heavy',
                    1: zh ? '轻度' : 'Light',
                    2: zh ? '人物' : 'Human',
                    if (cfg.model.isV5) 4: zh ? '兽人' : 'Furry',
                    3: zh ? '关闭' : 'None',
                  },
                  (v) => save(cfg.copyWith(ucPreset: v)),
                ),
              ),
            ],
            _pair(
              StudioSwitchRow(
                label: zh ? '追加官方质量词' : 'Add quality tags',
                value: cfg.qualityToggle,
                onChanged: (v) => save(cfg.copyWith(qualityToggle: v)),
              ),
              cfg.model.isV4Family
                  ? StudioSwitchRow(
                      label: 'Variety+',
                      value: cfg.varietyPlus,
                      onChanged: (v) => save(cfg.copyWith(varietyPlus: v)),
                    )
                  : StudioSwitchRow(
                      label: 'SMEA',
                      value: cfg.smea,
                      onChanged: (v) => save(
                        cfg.copyWith(smea: v, smeaDyn: v && cfg.smeaDyn),
                      ),
                    ),
            ),
            if (!cfg.model.isV4Family && cfg.smea)
              StudioSwitchRow(
                label: 'SMEA DYN',
                value: cfg.smeaDyn,
                onChanged: (v) => save(cfg.copyWith(smeaDyn: v)),
              ),
            if (cfg.model.isV5) ...[
              if (cfg.qualityToggle)
                _choice(zh ? '质量词预设' : 'Quality preset', cfg.v5Quality, {
                  V5Quality.standard: zh ? '标准' : 'Standard',
                  V5Quality.light: zh ? '轻量' : 'Light',
                }, (v) => save(cfg.copyWith(v5Quality: v))),
              StudioSwitchRow(
                label: zh ? '透明背景' : 'Transparent background',
                value: cfg.transparentBackground,
                onChanged: (v) => save(cfg.copyWith(transparentBackground: v)),
              ),
            ],
            if (cfg.nSamples > 1)
              _choice(zh ? '批量生成方式' : 'Batch mode', cfg.batchMode, {
                BatchGenerationMode.clientFreeFirst: zh
                    ? '优先免费队列'
                    : 'Prefer free queue',
                BatchGenerationMode.native: zh ? '原生批量' : 'Native batch',
              }, (v) => save(cfg.copyWith(batchMode: v))),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final zh = _zh;
    final cfg = controller.generationDefaults.config;
    final samples = _choice(
      zh ? '每次生成张数' : 'Images per request',
      cfg.nSamples,
      {for (int i = 1; i <= 4; i++) i: '$i'},
      (v) => controller.setGenerationDefaults(cfg.copyWith(nSamples: v)),
    );
    return SectionCard(
      title: zh ? '生图启动默认项' : 'Image generation defaults',
      subtitle: zh ? '更改会自动保存，下次启动生效。默认项不保存提示词、角色、种子或图片。' : 'Changes are saved for the next launch. Defaults exclude prompts, characters, seeds and images.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _pair(
            _choice(zh ? '默认模型' : 'Default model', cfg.model, {
              for (final m in NaiModel.values) m: m.shortLabel,
            }, (v) => controller.setGenerationDefaults(cfg.copyWith(model: v))),
            _size(context, cfg),
          ),
          const SizedBox(height: 14),
          if (cfg.model == NaiModel.v5Full)
            _pair(
              _choice(
                zh ? 'V5 Full 推理强度' : 'V5 Full effort',
                cfg.v5Effort,
                {V5Effort.high: 'High', V5Effort.medium: 'Medium'},
                (v) =>
                    controller.setGenerationDefaults(cfg.copyWith(v5Effort: v)),
              ),
              samples,
            )
          else
            samples,
          if (!cfg.isSingleImageOpusStandardEligible || cfg.nSamples > 1)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                zh ? '当前参数可能会消耗 Anlas，请在生成前核对费用。' : 'These settings may cost Anlas. Check the estimate before generating.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          _advanced(context, cfg),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () {
                  final draft = controller.config;
                  if (!GenerationDefaults.isValidSize(
                    draft.width,
                    draft.height,
                  )) {
                    showStudioFeedback(
                      context,
                      zh ? '当前尺寸超出支持范围，请先调整创作页的宽高。' : 'Adjust the unsupported image size in Studio first.',
                    );
                    return;
                  }
                  controller.setGenerationDefaults(draft);
                  showStudioFeedback(
                    context,
                    zh
                        ? '已将当前创作参数设为启动默认项'
                        : 'Studio settings saved as defaults',
                  );
                },
                child: Text(zh ? '使用当前创作参数' : 'Use Studio settings'),
              ),
              FilledButton(
                onPressed: () {
                  controller.applyGenerationDefaults();
                  final applied = controller.config;
                  showStudioFeedback(
                    context,
                    zh ? '已应用到当前创作' : 'Applied defaults to Studio',
                    actionLabel: zh ? '撤销' : 'Undo',
                    onAction: () {
                      if (identical(applied, controller.config)) {
                        controller.undoStudioChange();
                      }
                    },
                  );
                },
                child: Text(zh ? '应用到当前创作' : 'Apply to Studio'),
              ),
              TextButton(
                onPressed: () {
                  controller.resetGenerationDefaults();
                  showStudioFeedback(
                    context,
                    zh ? '已恢复初始默认项' : 'Original defaults restored',
                  );
                },
                child: Text(zh ? '恢复初始默认' : 'Restore original defaults'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
