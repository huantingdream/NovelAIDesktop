import 'package:material_ui/material_ui.dart';

import '../../core/models/image_tools.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

class ImageToolOptionsPanel extends StatelessWidget {
  const ImageToolOptionsPanel({
    super.key,
    required this.tool,
    required this.value,
    required this.onChanged,
    required this.zh,
    required this.width,
    required this.height,
  });

  final ImageTool tool;
  final ImageToolOptions value;
  final ValueChanged<ImageToolOptions> onChanged;
  final bool zh;
  final int width;
  final int height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = StudioPalette.of(context);
    final hint = theme.textTheme.bodySmall?.copyWith(color: palette.mutedText);
    if (tool == ImageTool.upscale) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (width > 0 && height > 0) ...[
            Text(zh ? '预计输出尺寸' : 'Expected output', style: hint),
            const SizedBox(height: 4),
            Text(
              '$width × $height  →  ${width * 2} × ${height * 2}',
              style: StudioFonts.monoStyle(
                size: 13,
                weight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            zh ? '放大只发送原图。最终尺寸以服务器返回的图片为准。' : 'Upscale sends only the source image. The server determines the final size.',
            style: hint,
          ),
        ],
      );
    }
    if (tool != ImageTool.director) return const SizedBox.shrink();

    final selected = value.director;
    final emotion = selected == DirectorTool.emotion;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final columns = box.maxWidth >= 316
                ? 3
                : box.maxWidth >= 192
                ? 2
                : 1;
            final itemWidth = (box.maxWidth - (columns - 1) * 6) / columns;
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final item in DirectorTool.values)
                  SizedBox(
                    width: itemWidth,
                    child: _directorButton(context, item),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        Text(_description(selected), style: hint),
        if (selected == DirectorTool.declutter)
          StudioSwitchRow(
            label: zh ? '保留对话气泡' : 'Keep speech bubbles',
            value: value.keepBubbles,
            onChanged: (v) => onChanged(value.copyWith(keepBubbles: v)),
          ),
        if (emotion) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<DirectorEmotion>(
            key: const ValueKey('director-emotion-choice'),
            initialValue: value.emotion,
            isExpanded: true,
            menuMaxHeight: 280,
            decoration: InputDecoration(labelText: zh ? '目标表情' : 'Expression'),
            items: [
              for (final mood in DirectorEmotion.values)
                DropdownMenuItem(
                  value: mood,
                  child: Text(zh ? mood.zh : mood.en),
                ),
            ],
            onChanged: (mood) {
              if (mood != null) onChanged(value.copyWith(emotion: mood));
            },
          ),
        ],
        if (selected.usesPrompt) ...[
          const SizedBox(height: 12),
          StudioParamSlider(
            label: emotion
                ? (zh ? '表情强度' : 'Emotion level')
                : (zh ? 'Defry 柔和度' : 'Defry'),
            valueText: emotion
                ? '${6 - value.defry} / 6'
                : '${value.defry} / 5',
            value: (emotion ? 5 - value.defry : value.defry).toDouble(),
            min: 0,
            max: 5,
            divisions: 5,
            onChanged: (level) => onChanged(
              value.copyWith(
                defry: emotion ? 5 - level.round() : level.round(),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextFormField(
            key: const ValueKey('director-prompt'),
            initialValue: value.prompt,
            minLines: 2,
            maxLines: 4,
            style: StudioFonts.monoStyle(
              size: 12,
              color: theme.colorScheme.onSurface,
            ),
            decoration: InputDecoration(
              labelText: zh ? '提示词（可选）' : 'Prompt (optional)',
              hintText: emotion ? 'smile, closed eyes' : 'red hair, blue eyes',
              alignLabelWithHint: true,
            ),
            onChanged: (text) => onChanged(value.copyWith(prompt: text)),
          ),
        ],
      ],
    );
  }

  Widget _directorButton(BuildContext context, DirectorTool item) {
    final selected = item == value.director;
    final palette = StudioPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final label = zh ? item.zh : item.en;
    final icon = switch (item) {
      DirectorTool.removeBackground => Icons.content_cut_rounded,
      DirectorTool.lineArt => Icons.gesture_rounded,
      DirectorTool.sketch => Icons.draw_outlined,
      DirectorTool.colorize => Icons.palette_outlined,
      DirectorTool.emotion => Icons.mood_rounded,
      DirectorTool.declutter => Icons.cleaning_services_outlined,
    };
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? palette.accentSoft : palette.inputBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: selected ? scheme.primary : palette.hairline),
        ),
        child: InkWell(
          key: ValueKey('director-${item.id}'),
          borderRadius: BorderRadius.circular(8),
          hoverColor: palette.hoverBg,
          onTap: () => onChanged(value.copyWith(director: item)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 9),
            child: Column(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected ? scheme.primary : palette.mutedText,
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: selected ? scheme.primary : scheme.onSurface,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _description(DirectorTool item) => switch (item) {
    DirectorTool.removeBackground => zh ? '去除背景，保留混合、生成和原图蒙版三个版本。' : 'Remove the background and keep the blended, generated and masked versions.',
    DirectorTool.lineArt =>
      zh ? '提取轮廓，生成黑白线稿。' : 'Extract clean black-and-white outlines.',
    DirectorTool.sketch =>
      zh ? '将原图转换为铅笔草图。' : 'Turn the image into a pencil sketch.',
    DirectorTool.colorize => zh ? '为线稿上色。颜色过浓或噪点明显时，可调高减淡强度。' : 'Add color to line art. Increase Defry to reduce noise or oversaturation.',
    DirectorTool.emotion =>
      zh
          ? '改变人物表情。单人、正面、五官清晰的图片效果较好。'
          : 'Change the expression. A clear, front-facing portrait works best.',
    DirectorTool.declutter =>
      zh
          ? '清理多余的文字、气泡和画面杂物。'
          : 'Remove stray text, speech bubbles and visual clutter.',
  };
}
