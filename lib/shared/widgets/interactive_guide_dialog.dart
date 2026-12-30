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
              title: zh ? '切换创作台、词库和参数' : 'Studio, Library and Params',
              desc: zh
                  ? '在「创作台」写提示词或查看生成的图片。切到顶部「词库 · 预设」，轻点词块即可按设定写入正向、负面或角色提示词。点卡片上的「⋮」可置顶、编辑、复制、加分支或删除词块。在「参数设置」选择模型和画幅。'
                  : 'Write prompts and view generated images in Studio. Switch to Library at the top and tap a snippet to insert it into its assigned prompt. Tap ⋮ to pin, edit, duplicate, add a branch or delete. Choose the model and size in Params.',
              tip: zh ? '插入词块后，点提示条上的「去创作台」查看结果。' : 'After inserting a snippet, tap Open Studio in the confirmation bar to see the result.',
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
                  ? '在「创作台」的提示词区切换到「多角色」标签，点「开启 2D 站位拖拽」。舞台与画幅比例一致，拖动彩色圆点或轻点格子即可定位角色，支持 5×5 吸附。'
                  : 'In Studio, switch to the Characters tab in the prompt editor and tap Enable 2D Coords. Drag the numbered dots or tap grid cells to position characters on a stage that matches the image proportions.',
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
              title: zh ? '左栏选词块，右栏写提示词' : 'From snippets to prompts',
              desc: zh
                  ? '宽屏左栏有词块、AI 转换和预设，中间是画布。右栏默认打开「提示词」。「正向提示词」「负面词」「多角色」从上到下排列，默认全部展开。点标题可单独收起或展开。点击或拖放词块会自动展开对应区域并插入内容。切到「生图参数」可调整模型和画幅，「立即生图」始终在右栏底部。'
                  : 'On wide screens, snippets, AI conversion and presets are on the left. The canvas fills the center. The right pane opens to Prompts. Positive, Negative and Characters are stacked and expanded by default. Click a heading to collapse or reopen just that section. Click or drop a snippet to open its assigned section and insert it. Choose Parameters to set the model and size. Generate stays at the bottom.',
              tip: zh ? '积木块标题仅用于本地整理，发送给 NovelAI 时绝不泄露。' : 'Block titles stay strictly local and are never sent to NovelAI.',
            ),
            (
              icon: Icons.open_with_rounded,
              title: zh ? '2D 比例画布自由拖拽多角色站位' : '2D Draggable Character Stage',
              desc: zh
                  ? '在「提示词」的「多角色」区域点「开启 2D 站位拖拽」。舞台与画幅比例一致，拖动带编号的圆点即可调整角色位置，也可以吸附到 5×5 网格。'
                  : 'In the Characters section of Prompts, select Enable 2D Coords. Drag the numbered dots to place characters on a stage that matches the image proportions. You can snap them to a 5×5 grid.',
              tip: zh ? '适用于 V4 / V4.5 / V5 全系列多角色模型。' : 'Works seamlessly with V4 / V4.5 / V5 multi-character models.',
            ),
            (
              icon: Icons.view_column_outlined,
              title: zh ? '自由拖拽分栏与双图滑动对比' : 'Resizable Panes & Split Compare',
              desc: zh
                  ? '拖动画布两侧的竖线可调整左右栏宽度，双击竖线恢复该栏默认宽度。生成两张以上图片后，在画布上开启「对比」，拖动中线查看差异。'
                  : 'Drag either vertical divider beside the canvas to resize that pane. Double-click to reset its width. Once you have two images, turn on Compare and drag the center line to see the differences.',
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

    final step = _step.clamp(0, steps.length - 1);
    final current = steps[step];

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
                    '${step + 1} / ${steps.length}',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: palette.mutedText),
                  ),
                  const Spacer(),
                  if (step > 0)
                    TextButton(
                      onPressed: () => setState(() => _step = step - 1),
                      child: Text(zh ? '上一步' : 'Previous'),
                    ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () {
                      if (step < steps.length - 1) {
                        setState(() => _step = step + 1);
                      } else {
                        Navigator.pop(context);
                      }
                    },
                    child: Text(
                      step < steps.length - 1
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
