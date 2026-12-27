import 'package:material_ui/material_ui.dart';

import '../../core/models/shortcut_bindings.dart';
import '../../core/theme/app_theme.dart';
import 'feature_guide_dialog.dart';

/// Interactive Desktop Onboarding & Shortcuts Guide accessible anytime from the
/// top bar `?` button.
class InteractiveGuideDialog extends StatefulWidget {
  const InteractiveGuideDialog({
    super.key,
    required this.zh,
    this.shortcuts = const {},
  });

  final bool zh;
  final Map<String, String> shortcuts;

  @override
  State<InteractiveGuideDialog> createState() => _InteractiveGuideDialogState();
}

class _InteractiveGuideDialogState extends State<InteractiveGuideDialog> {
  int _step = 0;

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final keys = ShortcutBindings(widget.shortcuts);
    final submit = keys.label(ShortcutAction.submit);
    final toggle = keys.label(ShortcutAction.toggleLibrary);
    final snippets = keys.label(ShortcutAction.openSnippets);
    final isMobileGuide = MediaQuery.sizeOf(context).width < 760;

    final steps = isMobileGuide
        ? [
            (
              icon: Icons.touch_app_outlined,
              title: zh ? '三标签流畅创作与词库插入' : '3-Tab Studio & 1-Tap Snippets',
              desc: zh
                  ? '创作页顶部提供「创作台 / 词库·预设 / 参数设置」一键切换。在词库中轻点任意词块就会按归属自动写入正向、负面或角色框，点卡片右侧「⋮」可置顶、编辑、复制、加分支或删除（附带撤销）。'
                  : 'Switch cleanly between Studio, Library/Presets, and Params at the top. Tap any snippet to auto-route it into Positive, Negative, or Character prompts, and use ⋮ on each card to edit or delete.',
              tip: zh ? '轻点插入后底部会弹出提示条，点「去创作台」可立刻查看效果。' : 'Tap the feedback bar action to jump straight back to the canvas.',
            ),
            (
              icon: Icons.photo_library_outlined,
              title: zh ? '画廊自定义分类与左右滑图' : 'Gallery Albums & Swipe Lightbox',
              desc: zh
                  ? '在画廊页可创建自定义分类相册（如角色/壁纸/精选），支持按日期分组、按文件大小排序与「多选整理」批量归类或删除。点击任意作品即可全屏左右滑动切图、双指缩放，点底部「信息」弹出完整参数与导参抽屉。'
                  : 'Create custom albums, group by date, batch-organize, and tap any image for a swipeable full-screen viewer with pinch-to-zoom and a full metadata sheet.',
              tip: zh ? '选中任意自定义分类后，点旁边的「管理」或长按即可重命名/删除。' : 'Tap Edit next to any selected album pill (or long-press) to rename or remove it.',
            ),
            (
              icon: Icons.open_with_rounded,
              title: zh ? '2D 触控拖拽多角色站位' : 'Touch 2D Character Stage',
              desc: zh
                  ? '在提示词区切换到「多角色」并开启「2D 站位」，会出现与画幅同比例的 2D 舞台，直接用手指拖动彩色圆点或轻点格子即可定位每个角色（支持 5×5 吸附）。'
                  : 'Enable 2D Coords in Multi-Character to drag numbered role tokens or tap grid cells directly on an aspect-ratio-accurate stage.',
              tip: zh
                  ? '支持 V4 / V4.5 / V5 全系列多角色定位；点「读图导参」可直接从手机相册/文件导入 NovelAI 原图。'
                  : 'Works with V4 / V4.5 / V5 models; tap Import PNG to parse parameters from local images.',
            ),
            (
              icon: Icons.auto_stories_outlined,
              title: zh ? '写文工作台与生图无缝联动' : 'Storyteller & Illustration Bridge',
              desc: zh
                  ? '顶栏切到「写文」即可进入小说续写台。左上角书架管理故事与模板，右上角调参管理核心记忆、设定集与模型，「⋮」提供章节大纲、版本快照、AI 润色与导出分享，底部点「为本段配图」可直接跳到 AI 转换出图并插回故事！'
                  : 'Switch to Story in the top bar: use top-left shelf for stories/templates, top-right sliders for Memory/Lorebook/Model, ⋮ for Outline/Snapshots/Rewrite/Export, and Illustrate to bridge scenes straight into Image Studio.',
              tip: zh ? '移动端导出备份或故事会自动存到应用目录，并弹出「复制全文 / 系统分享」面板；导入也支持直接粘贴剪贴板。' : 'Mobile exports save cleanly into app storage with Copy & Share actions; imports also support pasting directly from clipboard.',
            ),
          ]
        : [
            (
              icon: Icons.file_download_outlined,
              title: zh ? '直接拖入 PNG 读图导参' : 'Drag & Drop PNG Metadata',
              desc: zh
                  ? '直接把桌面或访达中的 NovelAI 原图 PNG 拖到软件窗口任意位置，松手即可自动解析并导入正向词、负面词、多角色坐标、模型、采样器与 Seed，无需点层层弹窗。'
                  : 'Drop any NovelAI PNG directly onto the window to instantly parse prompts, characters, coordinates, seed, and parameters.',
              tip: zh ? '支持同时撤回：导入后点顶栏「撤回」即可无损还原原草稿。' : 'Non-destructive: click Undo in the toolbar to restore your previous draft.',
            ),
            (
              icon: Icons.widgets_outlined,
              title: zh ? '左侧词块 / AI / 预设与画布同屏协作' : 'All-in-One Creation Dock',
              desc: zh
                  ? '「词块 / AI 转换 / 预设」全部直接停靠在创作页左侧，单击词块立刻插入下方提示词，也支持直接拖拽词块到「正向提示词」「负面词」或「多角色」标签及角色框内！主词块还支持一键展开换装分支。'
                  : 'Snippets, AI Converter, and Presets live right beside your Canvas and Prompt Dock. Click to insert immediately or drag snippets onto Positive, Negative, or Character tabs.',
              tip: zh ? '积木块标题仅用于本地整理，发送给 NovelAI 时绝不泄露。' : 'Block titles stay strictly local and are never sent to NovelAI.',
            ),
            (
              icon: Icons.open_with_rounded,
              title: zh ? '2D 比例画布自由拖拽多角色站位' : '2D Draggable Character Stage',
              desc: zh
                  ? '在「多角色」区域开启「自定义站位」后，会出现与当前生图宽高比完全一致的 2D 舞台，直接拖动彩色数字圆点即可把各角色放到画面任意位置，并支持 5×5 网格吸附。'
                  : 'Enable Custom Coords in Multi-Character to drag numbered character tokens freely on an aspect-ratio-accurate 2D stage with optional 5×5 snapping.',
              tip: zh ? '适用于 V4 / V4.5 / V5 全系列多角色模型。' : 'Works seamlessly with V4 / V4.5 / V5 multi-character models.',
            ),
            (
              icon: Icons.view_column_outlined,
              title: zh ? '自由拖拽分栏与双图滑动对比' : 'Resizable Panes & Split Compare',
              desc: zh
                  ? '左右栏之间、画布与底部提示词区之间都可以按住细线自由拖拽调宽调高，双击分割线恢复默认比例；连续出图 ≥2 张时，可在画布右上角开启「对比」拖动中线细看差异。'
                  : 'Drag the vertical or horizontal hairline dividers to customize pane sizes (double-click to reset). Toggle Split Compare on the canvas to compare outputs.',
              tip: zh
                  ? '$submit 立即生图 · $toggle 开关词块栏 · $snippets 打开词块'
                  : '$submit Generate · $toggle Toggle library · $snippets Open snippets',
            ),
            (
              icon: Icons.auto_stories_outlined,
              title: zh
                  ? '写文工作台：一键开篇、设定集与联动配图'
                  : 'Storyteller: Templates, Lorebook & Illustrate',
              desc: zh
                  ? '点击创作页顶栏「写文」。可选 Xialong、GLM-4.6、Erato、Kayra 或自定义 AI 接口。用开篇模板起笔，在右侧管理记忆、作者注与设定集，也可选中段落进行朗读或配图。'
                  : 'Switch to Story to write with Xialong, GLM-4.6, Erato, Kayra or a custom AI provider. Use a starter template, manage memory and lore, or select a passage to narrate or illustrate.',
              tip: zh
                  ? '$submit 续写当前故事，也可随时重写上段或撤回。'
                  : '$submit continues the current story. Retry or undo any AI chunk.',
            ),
          ];

    final current = steps[_step.clamp(0, steps.length - 1)];

    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: isMobileGuide ? 16 : 40,
        vertical: 20,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(isMobileGuide ? 16 : 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: palette.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(current.icon, size: 19, color: primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isMobileGuide
                              ? (zh ? '移动端使用与操作指南' : 'Mobile Interaction Guide')
                              : (zh
                                    ? '桌面端交互与快捷指南'
                                    : 'Desktop Interaction Guide'),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: palette.mutedText),
                        ),
                        Text(
                          current.title,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: FeatureGuideButton(zh: zh, shortcuts: widget.shortcuts),
              ),
              const SizedBox(height: 4),
              // Step indicator pills
              Row(
                children: [
                  for (var i = 0; i < steps.length; i++)
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _step = i),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          height: 4,
                          margin: EdgeInsets.only(
                            right: i < steps.length - 1 ? 6 : 0,
                          ),
                          decoration: BoxDecoration(
                            color: i <= _step ? primary : palette.hairline,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: palette.elevatedBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      current.desc,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(height: 1.55),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.lightbulb_outline_rounded,
                            size: 15,
                            color: primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              current.tip,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: primary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Text(
                    '${_step + 1} / ${steps.length}',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: palette.mutedText),
                  ),
                  const Spacer(),
                  if (_step > 0)
                    TextButton(
                      onPressed: () => setState(() => _step--),
                      child: Text(zh ? '上一步' : 'Previous'),
                    ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () {
                      if (_step < steps.length - 1) {
                        setState(() => _step++);
                      } else {
                        Navigator.pop(context);
                      }
                    },
                    child: Text(
                      _step < steps.length - 1
                          ? (zh ? '下一条' : 'Next')
                          : (zh ? '开始创作' : 'Start Creating'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
