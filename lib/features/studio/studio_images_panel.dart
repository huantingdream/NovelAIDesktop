import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/studio_images.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';
import '../../shared/widgets/studio_image_picker.dart';
import 'canvas_3d_dialog.dart';
import 'canvas_editor_dialog.dart';
import 'image_tools_dialog.dart';

class StudioImagesPanel extends StatefulWidget {
  const StudioImagesPanel({super.key, required this.controller});
  final AppController controller;

  @override
  State<StudioImagesPanel> createState() => _StudioImagesPanelState();
}

class _StudioImagesPanelState extends State<StudioImagesPanel> {
  bool? _expanded;
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cfg = c.config;
    final images = c.studioImages;
    final s = c.strings;
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final count = images.items.length;
    if (count > _count) _expanded = true;
    _count = count;
    final open = _expanded ?? count > 0;
    final problem = images.problem(cfg, s.zh);
    final showVibes = cfg.model.isV4Family && !cfg.model.isV5;
    final caption = theme.textTheme.labelSmall?.copyWith(
      color: palette.mutedText,
      fontSize: 10.5,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: palette.inputBg,
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            key: const ValueKey('studio-images-toggle'),
            borderRadius: BorderRadius.circular(7),
            onTap: () => setState(() => _expanded = !open),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: palette.hairline),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.layers_outlined,
                    size: 16,
                    color: palette.mutedText,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      s.t('图生图与参考图', 'Image inputs'),
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
                  if (count > 0) ...[
                    Text(
                      '${images.active.length}/$count',
                      style: StudioFonts.monoStyle(
                        size: 11,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Icon(
                    open ? Icons.expand_less : Icons.expand_more,
                    size: 17,
                    color: palette.mutedText,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (problem != null) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: theme.colorScheme.error.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  problem,
                  style: caption?.copyWith(color: theme.colorScheme.error),
                ),
                if (cfg.isV5Medium && images.precise.isNotEmpty)
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 26),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () =>
                        c.updateConfig(cfg.copyWith(v5Effort: V5Effort.high)),
                    child: Text(s.t('切换至 High', 'Switch to High')),
                  ),
                if (!cfg.model.isV5 &&
                    images.precise.any((i) => i.strength.abs() > 1))
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 26),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => c.updateStudioImages(
                      StudioImages(
                        normalize: images.normalize,
                        items: [
                          for (final item in images.items)
                            item.purpose == ImagePurpose.precise &&
                                    item.strength.abs() > 1
                                ? item.copyWith(
                                    strength: item.strength.isNegative
                                        ? -1.0
                                        : 1.0,
                                  )
                                : item,
                        ],
                      ),
                    ),
                    child: Text(s.t('适配强度至 ±1.0', 'Clamp strengths to ±1.0')),
                  ),
              ],
            ),
          ),
        ],
        if (open) ...[
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (ctx, box) {
              Widget tile({
                Key? key,
                required IconData icon,
                required String label,
                required VoidCallback onTap,
                bool fullWidth = false,
              }) {
                final tileWidth = fullWidth
                    ? box.maxWidth
                    : ((box.maxWidth - 6) / 2).floorToDouble();
                return SizedBox(
                  width: tileWidth,
                  child: Material(
                    color: palette.inputBg,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      key: key,
                      borderRadius: BorderRadius.circular(8),
                      hoverColor: palette.hoverBg,
                      onTap: onTap,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: palette.hairline),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              icon,
                              size: 14.5,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }

              final supportedPurposes = [
                for (final purpose in ImagePurpose.values)
                  if (purpose.supported(cfg.model)) purpose,
              ];
              return Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final purpose in supportedPurposes)
                    tile(
                      key: ValueKey('add-${purpose.name}'),
                      icon: purpose.icon,
                      label: purpose == ImagePurpose.base && images.base != null
                          ? s.t('替换底图', 'Replace base')
                          : switch (purpose) {
                              ImagePurpose.base => s.t('底图', 'Base'),
                              ImagePurpose.precise => s.t('精准参考', 'Reference'),
                              ImagePurpose.vibe => s.t('风格图', 'Vibe'),
                            },
                      onTap: () => addStudioImage(context, c, purpose),
                    ),
                  tile(
                    icon: Icons.draw_outlined,
                    label: s.t('空白画布', 'Canvas'),
                    onTap: () => showCanvasEditor(context, c),
                  ),
                  tile(
                    key: const ValueKey('open-3d-pose'),
                    icon: Icons.accessibility_new_rounded,
                    label: s.t('3D 姿势', '3D Pose'),
                    onTap: () async {
                      final png = await showCanvas3DDialog(
                        context,
                        zh: s.zh,
                        width: cfg.width,
                        height: cfg.height,
                      );
                      if (png == null || !context.mounted) return;
                      await chooseStudioImageUse(context, c, () async => png);
                    },
                  ),
                  tile(
                    key: const ValueKey('paste-studio-image'),
                    icon: Icons.content_paste_go_rounded,
                    label: s.t('粘贴图片', 'Paste'),
                    onTap: () => pasteStudioImagesFromClipboard(context, c),
                  ),
                  tile(
                    icon: Icons.auto_fix_high_outlined,
                    label: s.t('图片工具', 'Image tools'),
                    onTap: () => showStudioImageTools(context, c),
                  ),
                ],
              );
            },
          ),
          if (showVibes) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                StudioTopPill(
                  icon: Icons.file_upload_outlined,
                  label: s.t('导入风格编码', 'Import vibes'),
                  onTap: () => importVibes(context, c),
                ),
                if (images.vibes.isNotEmpty)
                  StudioTopPill(
                    icon: Icons.file_download_outlined,
                    label: s.t('导出编码', 'Export vibes'),
                    onTap: () => exportVibes(context, c),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 12, color: palette.mutedText),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  s.t(
                    '仅在生成时发送至当前接口',
                    'Sent to your endpoint on generation only',
                  ),
                  style: caption?.copyWith(fontSize: 10.5),
                ),
              ),
              Tooltip(
                message: s.t(
                  '• 精准参考：V4.5 / V5，每张每次 5 Anlas\n• 风格迁移：V3–V4.5，新编码 2 Anlas（超过 4 张每张 +2）\n• 图生图底图会按输出比例居中裁剪',
                  '• Precise Reference: V4.5 / V5, 5 Anlas per image\n• Vibe Transfer: V3–V4.5, 2 Anlas per new encoding (+2 over 4)\n• Base image is center-cropped to output ratio',
                ),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 13.5,
                    color: palette.mutedText,
                  ),
                ),
              ),
            ],
          ),
          if (cfg.img2img != null && images.base == null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                s.t(
                  '已载入图生图参数，添加底图后生效。',
                  'Image settings loaded. Add a base image to use them.',
                ),
                style: caption?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
          if (images.vibes.isNotEmpty && showVibes) ...[
            const SizedBox(height: 4),
            StudioSwitchRow(
              label: s.t('归一化参考强度', 'Normalize strengths'),
              value: images.normalize,
              onChanged: (v) => c.updateStudioImages(
                StudioImages(items: images.items, normalize: v),
              ),
            ),
          ],
          for (final item in images.items)
            _ImageSettings(controller: c, item: item, key: ObjectKey(item)),
        ],
      ],
    );
  }
}

class _ImageSettings extends StatelessWidget {
  const _ImageSettings({
    super.key,
    required this.controller,
    required this.item,
  });
  final AppController controller;
  final StudioImage item;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.strings;
    final model = c.config.model;
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final isRef = item.purpose == ImagePurpose.precise;
    final isBase = item.purpose == ImagePurpose.base;
    final base = isBase ? c.config.img2img : null;
    void updateBase({
      double? strength,
      double? noise,
      bool? colorCorrect,
      bool clearNoiseSeed = false,
    }) {
      final settings = Img2ImgSettings(
        strength: strength ?? base?.strength ?? item.strength,
        noise: noise ?? base?.noise ?? item.noise,
        colorCorrect: colorCorrect ?? base?.colorCorrect ?? item.colorCorrect,
        extraNoiseSeed: clearNoiseSeed ? null : base?.extraNoiseSeed,
      );
      c.updateConfig(c.config.copyWith(img2img: settings));
    }

    void update(StudioImage? next) =>
        c.updateStudioImages(c.studioImages.replace(item, next));
    Widget slider(
      String label,
      double value,
      ValueChanged<double> onChanged, {
      double max = 1,
      bool negative = false,
    }) => StudioParamSlider(
      label: label,
      valueText:
          '${negative && value > 0 ? '-' : ''}${value.toStringAsFixed(2)}',
      value: value.clamp(0, max),
      min: 0,
      max: max,
      divisions: max == 1 ? 100 : 250,
      onChanged: onChanged,
    );
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: palette.hairline),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (item.encodedFor == null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: Image.memory(
                    item.bytes,
                    width: 36,
                    height: 42,
                    fit: BoxFit.contain,
                    cacheWidth: 144,
                    filterQuality: FilterQuality.medium,
                  ),
                )
              else
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 24,
                  color: theme.colorScheme.primary,
                ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.purpose.title(s.zh),
                      style: theme.textTheme.labelSmall,
                    ),
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        color: palette.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
              StudioSwitch(
                value: item.enabled,
                onChanged: (v) => update(item.copyWith(enabled: v)),
              ),
              IconButton(
                tooltip: s.t('移除图片', 'Remove image'),
                onPressed: () => update(null),
                icon: const Icon(Icons.close, size: 16),
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 30,
                ),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          if (item.enabled) ...[
            const SizedBox(height: 8),
            if (isRef) ...[
              DropdownButtonFormField<ReferenceType>(
                initialValue: item.type,
                isExpanded: true,
                isDense: true,
                decoration: InputDecoration(
                  labelText: s.t('参考类型', 'Reference type'),
                ),
                items: [
                  for (final type in ReferenceType.values)
                    if (type != ReferenceType.outfit ||
                        model.isV5 ||
                        item.type == type)
                      DropdownMenuItem(
                        value: type,
                        child: Text(
                          s.zh ? type.zh : type.en,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    update(
                      item.copyWith(
                        type: v,
                        sameOutfit: v == ReferenceType.combined,
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 8),
            ],
            slider(
              s.t('强度', 'Strength'),
              base?.strength ?? item.strength.abs(),
              (v) => isBase
                  ? updateBase(strength: v)
                  : update(
                      item.copyWith(
                        strength: item.strength.isNegative ? -v : v,
                      ),
                    ),
              max: isRef && model.isV5 ? 5 : 1,
              negative: isRef && item.strength.isNegative,
            ),
            if (isRef) ...[
              StudioSwitchRow(
                label: s.t('负强度', 'Negative strength'),
                value: item.strength.isNegative,
                onChanged: (negative) => update(
                  item.copyWith(
                    strength: negative
                        ? -item.strength.abs()
                        : item.strength.abs(),
                  ),
                ),
              ),
              if (model.isV5 && item.type.hasCharacter)
                StudioSwitchRow(
                  label: s.t('保持原服装', 'Keep outfit'),
                  value: item.sameOutfit,
                  onChanged: (v) => update(item.copyWith(sameOutfit: v)),
                ),
              if (!model.isV5)
                slider(
                  s.t('保真度', 'Fidelity'),
                  item.fidelity,
                  (v) => update(item.copyWith(fidelity: v)),
                ),
            ] else if (isBase) ...[
              slider(
                s.t('噪声', 'Noise'),
                base?.noise ?? item.noise,
                (v) => updateBase(noise: v),
              ),
              StudioSwitchRow(
                label: s.t('色彩校正', 'Color correction'),
                value: base?.colorCorrect ?? item.colorCorrect,
                onChanged: (v) => updateBase(colorCorrect: v),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: StudioTopPill(
                  icon: Icons.auto_fix_high_outlined,
                  label: s.t('编辑底图', 'Edit base'),
                  tooltip: s.t('用图片工具编辑底图', 'Open base image in Image tools'),
                  onTap: () => showStudioImageTools(
                    context,
                    c,
                    readBytes: () async => item.bytes,
                  ),
                ),
              ),
              if (base?.extraNoiseSeed case final seed?)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.t('噪声种子 $seed', 'Noise seed $seed'),
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                    IconButton(
                      tooltip: s.t('跟随主种子', 'Use generation seed'),
                      onPressed: () => updateBase(clearNoiseSeed: true),
                      icon: const Icon(Icons.link_rounded, size: 16),
                    ),
                  ],
                ),
              Text(
                s.t('底图会按输出比例居中裁剪。', 'Cropped to the selected aspect ratio.'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.mutedText,
                ),
              ),
            ] else if (item.encodedFor == null)
              slider(
                s.t('信息提取量', 'Information extracted'),
                item.information,
                (v) => update(item.copyWith(information: v)),
              )
            else
              Text(
                s.t(
                  '已编码 · ${item.encodedFor!.shortLabel}',
                  'Encoded · ${item.encodedFor!.shortLabel}',
                ),
                style: theme.textTheme.labelSmall,
              ),
          ],
        ],
      ),
    );
  }
}
