import 'package:material_ui/material_ui.dart';

import '../../core/models/shortcut_bindings.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/theme/app_theme.dart';

/// The searchable reference is independent of the short onboarding tour.
class FeatureGuideButton extends StatelessWidget {
  const FeatureGuideButton({
    super.key,
    required this.zh,
    this.shortcuts = const {},
  });
  final bool zh;
  final Map<String, String> shortcuts;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const ValueKey('open-feature-guide'),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (_) => FeatureGuideDialog(zh: zh, shortcuts: shortcuts),
    ),
    icon: const Icon(Icons.menu_book_outlined, size: 17),
    label: Text(zh ? '功能指南' : 'Feature guide'),
  );
}

enum _Section {
  start(Icons.explore_outlined, '快速开始', 'Getting started'),
  studio(Icons.draw_outlined, '创作 · 生图', 'Studio · Images'),
  inputs(Icons.layers_outlined, '底图与参考图', 'Image inputs'),
  tools(Icons.auto_fix_high_outlined, '图片工具', 'Image tools'),
  canvas(Icons.brush_outlined, '画布与图层', 'Canvas and layers'),
  story(Icons.auto_stories_outlined, '创作 · 写文', 'Studio · Stories'),
  library(Icons.widgets_outlined, '词库', 'Library'),
  gallery(Icons.photo_library_outlined, '画廊', 'Gallery'),
  usage(Icons.data_usage_outlined, '用量', 'Account'),
  settings(Icons.settings_outlined, '设置', 'Settings'),
  keys(Icons.keyboard_outlined, '快捷键', 'Shortcuts');

  const _Section(this.icon, this.zh, this.en);
  final IconData icon;
  final String zh, en;
  String label(bool chinese) => chinese ? zh : en;
}

class _Topic {
  const _Topic(
    this.section,
    this.title,
    this.englishTitle,
    this.text,
    this.englishText,
  );
  final _Section section;
  final String title, englishTitle, text, englishText;

  bool matches(List<String> terms) {
    final content =
        '${section.zh} ${section.en} $title $englishTitle $text $englishText'
            .toLowerCase();
    final compact = content.replaceAll(' ', '');
    return terms.every(compact.contains);
  }
}

List<_Topic> _topics(Map<String, String> shortcuts) {
  final mod = DesktopPlatform.primaryModifierLabel;
  final keys = ShortcutBindings(shortcuts);
  final submit = keys.label(ShortcutAction.submit);
  final toggle = keys.label(ShortcutAction.toggleLibrary);
  final snippets = keys.label(ShortcutAction.openSnippets);
  return [
    const _Topic(
      _Section.start,
      '第一次生成图片',
      'Generate your first image',
      '在「用量」登录 NovelAI。回到「创作」选择「生图」，在正向提示词输入主体和场景，如 a red kite above the sea。切到「生图参数」（窄屏为「参数设置」），选模型、画幅和 1 张输出。确认预计用量后点「立即生图」。',
      'Sign in to NovelAI under Account. Open Studio and choose Image. In Positive, describe a subject and setting, such as “a red kite above the sea”. Switch to Parameters (Params on narrow screens) and choose a model, size and one image. Check the estimate and select Generate.',
    ),
    const _Topic(
      _Section.start,
      '找到各个工作区',
      'Find your workspace',
      '左栏或底部导航可在创作、词库、画廊、用量、设置之间切换。创作顶栏可以切换生图和写文。点账号胶囊查看余额，点问号看快速导览。',
      'Use the side rail or bottom bar to switch between Studio, Library, Gallery, Account and Settings. In Studio, use the top bar to switch between images and stories. Select the account badge to check your balance or the question mark for a quick tour.',
    ),
    const _Topic(
      _Section.start,
      '整理桌面与手机布局',
      'Adapt the layout',
      '桌面宽屏下，左栏放词块、AI 转换和预设，中间是画布。右栏默认打开「提示词」，可切换到「生图参数」。「立即生图」始终在右栏底部。拖动画布两侧的竖线调整栏宽，双击恢复默认宽度。顶栏可收起左右栏。窄屏上方可切换「创作台」「词库 · 预设」「参数设置」。',
      'On wide screens, snippets, AI conversion and presets are on the left. The canvas fills the center. The right pane opens to Prompts. Switch to Parameters to adjust generation settings. Generate stays at the bottom of both tabs. Drag either vertical divider to resize a pane or double-click to reset its width. Hide panes from the top bar. On narrow screens, switch between Studio, Library and Params at the top.',
    ),
    const _Topic(
      _Section.studio,
      '提示词、积木与词块',
      'Prompts, blocks and snippets',
      '宽屏右栏的「提示词」从上到下依次是「正向提示词」「负面词」「多角色」，默认全部展开。点区域标题可单独折叠或展开。点击或拖放词块会自动展开对应区域并插入内容，拖到角色卡可指定人物。手机和窄屏用标签切换这三个区域。\n\n'
          '正向词描述想看到的内容，负面词写想减少的内容。积木模式下，悬停可预览，长内容可滚动查看。点积木标题可编辑、调权重或静音，再点收起。拖动左侧手柄排序，标题仅供本地整理。点「清空」可分别勾选正向提示词、负面词和角色。下次沿用上次确认的选择，误清可在顶栏撤回。',
      'On wide screens, the Prompts tab shows Positive, Negative and Characters stacked in the right pane. All three start expanded. Click a heading to collapse or reopen just that section. Clicking or dropping a snippet opens its assigned section and inserts the text. Drop it on a character card to target that character. On phones and narrow screens, use tabs to switch sections.\n\n'
          'Describe what to draw in Positive and what to avoid in Negative. In Blocks mode, hover to preview a prompt and scroll to read more. Tap a block title to edit, adjust its weight or mute it. Tap again to collapse. Drag the grip to reorder. Titles stay local. Choose Clear to select prompts or characters to remove. The app remembers your last confirmed selection. Use Undo in the top bar to restore it.',
    ),
    const _Topic(
      _Section.studio,
      '标签联想和语法',
      'Tag suggestions and syntax',
      '登录后输入标签，用 ↑ ↓ 选词，Tab 或 Enter 插入，Esc 收起。可在「设置 → 外观与语言」关闭标签自动联想，停止发送当前标签片段。语法栏可以加减权重、插入随机候选、整理重复词和检查括号。',
      'While signed in, use ↑ ↓ to select a suggested tag, Tab or Enter to insert and Esc to dismiss. Disable Tag suggestions in Settings → Appearance to stop sending the current tag fragment. The syntax bar adjusts weights, inserts random choices and checks duplicates and brackets.',
    ),
    const _Topic(
      _Section.studio,
      '多角色与 2D 站位',
      'Characters and 2D placement',
      '先在正向词写共同场景，再给每个角色单独写外观和负面词。开启 2D 站位后拖动编号圆点。V4 和 V4.5 最多 6 人，V5 最多 22 人。切换模型会保留角色，超出上限时需调整人数。',
      'Describe the shared scene in the base prompt and add appearance and negative tags on each character card. Enable 2D placement and drag the numbered dots. V4 and V4.5 allow six characters, V5 allows 22. Switching models keeps all characters. Reduce their number if you exceed the new limit.',
    ),
    const _Topic(
      _Section.studio,
      '模型、画幅与 V5 精细度',
      'Models, size and V5 effort',
      '在「生图参数」选模型，再选横图、竖图、方图或自定义宽高。V5 可加透明背景和轻量或标准质量词。V5 Full 的 Medium 固定 14 步与 Euler Ancestral，暂停自定义负面词、负面预设与 CFG 重缩放。切回 High 可恢复。',
      'In Parameters, choose a model, then a portrait, landscape, square or custom size. V5 offers transparent backgrounds and Light or Standard quality tags. V5 Full Medium uses 14 Euler Ancestral steps. Return to High for custom negatives, negative presets and CFG rescale.',
    ),
    const _Topic(
      _Section.studio,
      '步数、CFG、采样器和 Seed',
      'Steps, CFG, sampling and seed',
      '步数影响迭代次数。提高 CFG 会加强提示词的影响，过高时可调低或试试 CFG 重缩放。采样器和噪声调度会改变结果。种子留空表示随机，锁定 Seed 后每次只改一项参数，方便比较。',
      'Steps set the number of iterations. Higher CFG pushes the image toward the prompt. Lower it or try CFG rescale if it looks overdone. Sampler and noise schedule affect the output. Leave the seed blank to randomize it or lock a seed to compare one change at a time.',
    ),
    const _Topic(
      _Section.studio,
      '批量、预览与对比',
      'Batches, preview and compare',
      '选择出图张数后看生成按钮旁的估算。符合条件时可逐张连出，使用图片输入时走原生批量。点历史缩略图切换结果，有两张以上时可开启对比并拖动中线。图片菜单还能复制、收藏或关联到故事。',
      'Check the estimate after choosing a batch size. Eligible requests can run one image at a time. Image inputs use native batches. Select a thumbnail to view it, or compare two results by dragging the divider. Use the image menu to copy, favorite or attach art to a story.',
    ),
    const _Topic(
      _Section.studio,
      'AI 转换与预设',
      'AI conversion and presets',
      '在左栏「AI 转换」选已配置的服务，输入中文场景描述或改写当前草稿。检查拆分的角色和提示词，再决定替换还是追加。常用画风可保存为预设，下次只勾选需要应用的部分。',
      'Choose a configured provider under AI conversion. Describe a scene or rewrite the current draft. Check the character prompts before appending or replacing text. Save a style as a preset and select which parts to apply next time.',
    ),
    const _Topic(
      _Section.inputs,
      '图生图底图',
      'Image-to-image',
      '展开「生图参数 → 图生图与参考图」，或从图片菜单选「用于生图」。添加 PNG、JPEG 或 WebP，按输出画幅居中裁切。保留原构图可先降低强度和噪声，颜色偏移时试试色彩校正。导参后需另选底图。',
      'Expand Image inputs under Parameters or choose Use for generation from an image menu. PNG, JPEG and WebP inputs are center-cropped to the output aspect. Start with lower strength and noise to keep the composition. Try color correction for shifts in hue. Add the source separately after importing settings.',
    ),
    const _Topic(
      _Section.inputs,
      '精准参考',
      'Precise Reference',
      '先停用风格迁移，最多启用 16 张精准参考，可选角色、画风或两者。V4.5 可调保真度，V5 可参考服装或优先同款服装。V5 Full 需选 High。每张输出图的每张精准参考另计 5 Anlas。',
      'Disable Vibe Transfer and enable up to 16 references for character, style or both. V4.5 offers Fidelity. V5 adds outfit references and Prefer same outfit. Select High for V5 Full. Each reference adds 5 Anlas per output image.',
    ),
    const _Topic(
      _Section.inputs,
      '风格迁移与编码',
      'Vibe Transfer and encodings',
      'V3、V4、V4.5 可启用最多 16 张风格图。V4 和 V4.5 每次新编码收取 2 Anlas，更改提取量可能需要重新编码。超过 4 张后，每多一张每次出图另计 2 Anlas。可以归一化多张图的参考强度。',
      'V3, V4 and V4.5 accept up to 16 vibes. On V4 and V4.5 each new encoding costs 2 Anlas. Changing extraction may require another encoding. Each vibe beyond four adds 2 Anlas per output. Normalize strengths to balance several vibes.',
    ),
    const _Topic(
      _Section.inputs,
      '复用 Vibe 文件',
      'Reuse Vibe files',
      'V4 和 V4.5 可导入同一模型的 .naiv4vibe、.naiv4vibeBundle 或带编码的 PNG，已有风格图时可追加或替换。原图生成过一次后可以导出已缓存的编码。纯编码文件没有原图，不能改变提取量。',
      'On V4 and V4.5, import a matching .naiv4vibe, .naiv4vibeBundle or a PNG with embedded encodings. Append or replace existing vibes. Export cached encodings after generating. Encoding-only files omit the original image, so extraction stays fixed.',
    ),
    const _Topic(
      _Section.tools,
      '打开工具与选择原图',
      'Choose an image to edit',
      '在创作页打开「图片工具」，或从画廊图片菜单进入。可以用已有作品，也可选择 32 MB 以内的 PNG、JPEG 或 WebP。核对参数与费用提示后再提交。处理结果会出现在创作页，保留当前草稿。',
      'Open Image tools in Studio or from a Gallery image menu. Use an existing result or choose a PNG, JPEG or WebP up to 32 MB. Check settings and any cost warnings before submitting. Results appear in Studio and your draft stays intact.',
    ),
    const _Topic(
      _Section.tools,
      '局部重绘与聚焦',
      'Inpainting and focus',
      '用画笔或矩形框选要改的地方，蓝色表示重绘。擦除可以缩小选区，撤销和重做可以修正笔画。小区域可开启聚焦，调节上下文保留周边细节。用滚轮或双指缩放，选手掌平移，点百分比复位。',
      'Paint or draw a rectangle. Blue marks the area to regenerate. Erase, undo or redo to refine it. For small details, enable Focus and adjust the surrounding context. Zoom with the wheel or pinch, choose the hand to pan and tap the percentage to reset.',
    ),
    const _Topic(
      _Section.tools,
      '扩图与接缝',
      'Outpainting',
      '选择左、上、右、下任意一边，按 64 像素调节扩展范围，可依次设置多边。新增区域和相邻的一小条边缘会一起重绘。提示词写清希望延伸的背景。',
      'Choose an edge and extend it in 64-pixel steps. Repeat for other edges. The new area and a narrow strip of the original are repainted together. Describe how the background should continue.',
    ),
    const _Topic(
      _Section.tools,
      '重绘与扩图的参数',
      'Inpaint and outpaint settings',
      '填入正向提示词，原图含有参数时可选择「使用原图提示词」。V4 和 V4.5 可调重绘强度。V5 Curated 会切换到 V4.5 Curated。重绘和扩图都需停用风格迁移，使用精准参考时请选择 V4.5。',
      'Enter a prompt or select Use original prompt if available. Set inpaint strength on V4 and V4.5. V5 Curated switches to V4.5 Curated for these tools. Disable Vibe Transfer for both operations and choose V4.5 for precise references.',
    ),
    const _Topic(
      _Section.tools,
      '增强与超分放大',
      'Enhance and upscale',
      '增强按提示词、强度和噪声重新绘制。可选倍率取决于原图尺寸，部分 V5 图片还可选 Max。选「超分放大」无需提示词，成图尺寸以服务端返回为准。',
      'Enhance redraws using your prompt, strength and noise. Available scales depend on the source dimensions. Some V5 images also support Max. Choose Upscale for higher resolution without a prompt. The server determines the final size.',
    ),
    const _Topic(
      _Section.tools,
      '导演工具',
      'Director Tools',
      '可选去背景、线稿、草图、上色、表情或去杂物。上色时可用提示词指明颜色，颜色过浓可调高减淡强度。表情可选目标情绪，去杂物可保留对话气泡。',
      'Choose Remove BG, Line Art, Sketch, Colorize, Emotion or Declutter. Describe colors when colorizing and raise Defry to reduce saturation. Choose a target expression for Emotion or keep speech bubbles when decluttering.',
    ),
    const _Topic(
      _Section.canvas,
      '新建、导出与用于图生图',
      'Draw, export and use as a base image',
      '在创作页点「画布」新建白色画布，已有作品时可直接编辑，也可以在「图片工具」中打开原图。导出会将可见图层合成 PNG。点「用于图生图」会替换底图，保留提示词和生成参数。关闭后图层不会保留。',
      'Open Canvas in Studio to draw on white or edit the selected result. Image tools can also open a source image. Export saves the visible layers as a merged PNG. Use as base replaces the Image2Image input and keeps prompts and generation settings. Closing the editor ends the layer session.',
    ),
    const _Topic(
      _Section.canvas,
      '画笔、橡皮擦与调色板',
      'Brush, eraser and palette',
      '点色块调整色相、饱和度和明度。画笔 B、橡皮擦 E 和模糊 R 可调大小、力度和压感，支持圆头、柔边和方头。取色 C 从画面采样，填充 G 按容差填满相连的近似色区域。仿制图章 J 先点取样位置再绘制，Alt 点击可重新取样。',
      'Select the swatch for hue, saturation and value. Draw B, Erase E and Blur R support size, strength, pen pressure and round, soft or square tips. Pick C samples a color. Fill G covers adjacent pixels within tolerance. For Clone J, tap a source first, then draw. Alt-click to resample.',
    ),
    const _Topic(
      _Section.canvas,
      '矩形选区、套索与变形',
      'Rectangle, lasso and transform',
      '按 S 画矩形，按 L 绕出自由选区。可只在选区内绘画或填充。按 T 后拖动可移动选区或当前图层，拖右下角缩放，按住 Shift 保持比例，Alt 从中心缩放。工具属性可调旋转角度，点勾号确认。画布尺寸可裁剪、扩边或对齐生图尺寸。',
      'Use S for a rectangle or L for a freehand selection to limit painting and fills. Press T and drag to move the selection or layer. Drag the corner to resize. Shift keeps proportions and Alt scales from the center. Rotate in tool settings and confirm with the checkmark. Resize canvas crops, pads or snaps to generation sizes.',
    ),
    const _Topic(
      _Section.canvas,
      '图层、混合模式与 3D 投影',
      'Layers, blending and 3D projection',
      '在右栏或手机「工具与图层」中新建或导入图层，点击名称选择当前层。可以调不透明度、混合模式与 HSV，隐藏、复制、调整顺序或向下合并。选择「添加 3D 投影」，导入模型后调整角度、骨骼和透视。确认后得到透明图片图层。',
      'Open the side panel or Tools and layers on a phone to add or import layers. Select a layer by name. Adjust opacity, blending and HSV, hide, duplicate, reorder or merge down. Add 3D projection opens model import, rotation, posing and perspective controls. Confirm to add a transparent raster layer.',
    ),
    _Topic(
      _Section.canvas,
      '画布快捷键与缩放',
      'Canvas shortcuts and zoom',
      '$mod + Z 撤销，$mod + Shift + Z 重做。按住 $mod 点击可快速取色。方括号键调整笔刷。滚轮或双指缩放，中键拖动或按 H 平移，点缩放百分比复位。手机可横滑工具栏查看更多工具。',
      'Use $mod + Z to undo and $mod + Shift + Z to redo. Hold $mod and click to sample a color. Bracket keys adjust brush size. Zoom with the wheel or pinch. Middle-drag or use H to pan. Select the percentage to reset. Swipe the toolbar on phones for more tools.',
    ),
    const _Topic(
      _Section.story,
      '书架、编辑与阅读',
      'Bookshelf, writing and reading',
      '在创作顶栏切到「写文」。用书架新建故事、选择模板或导入文本。正文支持 Markdown，使用 ## 标题可生成章节大纲。切到阅读或双栏查看排版，用 Aa 调整字体和字号。',
      'Choose Story in Studio. Create a story, choose a template or import text from the shelf. Use Markdown and ## headings to build an outline. Switch to reading or split view and adjust typography with Aa.',
    ),
    const _Topic(
      _Section.story,
      '整本与分章节',
      'Book and chapter views',
      '在标题下切换「整本」和「分章节」。两种视图编辑同一份正文。整本续写接在书末，分章续写接在当前章末。写作光标、阅读位置和上次选择的章节保存在本机。旧故事按 Markdown 标题、第一卷、第一章、Chapter 1 等识别，未识别的正文会保留。',
      'Choose Book or Chapter below the title. Both edit the same text. Continuations append to the end of the book or the selected chapter. The cursor, reading position and selected chapter stay on this device. Existing prose is preserved when Markdown, Chinese or English headings are detected.',
    ),
    const _Topic(
      _Section.story,
      '分卷、排序、拆分与合并',
      'Volumes, ordering, splits and merges',
      '从左栏「目录」或标题下的章节名进入。查看全书、分卷与章节字数，拖动章节排序或移入另一卷。把光标放在正文中，点剪刀拆分。章节菜单可以重命名、移卷或与相邻章节合并。删卷保留正文。用快照可备份分章结构。',
      'Open Chapters in the shelf or select the chapter name. Check counts by book, volume and chapter. Drag to reorder or move between volumes. Place the cursor in the text and select the scissors to split. Use the chapter menu to rename, move or merge. Removing a volume keeps its text. Snapshots include chapter boundaries.',
    ),
    const _Topic(
      _Section.story,
      '全书大纲与章节摘要',
      'Book outline and chapter summaries',
      '在书架顶端编辑大纲。章节设置可以覆盖全书记忆和作者注。摘要可手写，或点「AI 总结本章」将本章发送给设置中的 AI 接口。分章续写优先保留上章结尾，即使它已有摘要。其余空间按容量选取前文摘要或节选、大纲和匹配的设定。上下文预览可核对本次内容。',
      'Edit the outline at the top of the shelf. Override memory or the author’s note per chapter. Write a summary or select Summarize with AI to send this chapter to your configured provider. Chapter mode keeps the previous ending even when a summary exists, then includes earlier summaries or excerpts, the outline and matching lore as space permits. Check the context preview.',
    ),
    const _Topic(
      _Section.story,
      '章节长度、悬念与收卷',
      'Chapter targets and volume finales',
      '在模型参数中设置每章目标字数，或在「章节摘要与设置」中单独指定。分章续写会根据剩余字数调低本次输出上限，接近章末时提示模型留悬念。「本章收卷」会提示模型收束本卷情节。字数是近似目标，达到后可以开新章、开下一卷或继续写。',
      'Set a default target under Model or override it in Chapter summary and settings. In chapter mode, the output cap shrinks as you approach the target. The model is asked to leave a thread open or wrap up this volume. The target is approximate. Open the next chapter or volume, or keep writing.',
    ),
    const _Topic(
      _Section.story,
      '自动分章与接着写',
      'Generated headings and Resume',
      '模型参数中的「按续写标题分章」默认开启。分章续写完成后，单独一行的「第二章」「Chapter 2」或「## 章名」会开启新章。普通换行只分段。Xialong 在输出正文前停止时，会从上一场景自动接续一次。若仍无正文，可以补充剧情方向再点「接着写」。',
      'Split at generated headings is on by default under Model. In chapter mode, a standalone “Chapter 2” or “## Title” starts a new chapter when generation finishes. If Xialong stops before writing, it resumes once automatically. If it still returns no prose, add plot guidance and select Resume.',
    ),
    const _Topic(
      _Section.story,
      '设定集与人物立绘',
      'Lorebook portraits',
      '拖动词条手柄排序，或用排序菜单按名称排列或把常驻词条放在前面。在词条点「去生图画立绘」，生成后点「关联立绘」。也可从本地、剪贴板或画廊关联。点词条里的缩略图可查看、用作生图参考或解绑。立绘随故事同步到 Drive，不会插入正文、替换封面或出现在 EPUB 中。',
      'Drag the handles to reorder entries, sort by name or put always-active entries first. Choose Illustrate on the entry and Attach portrait on the result. You can also link files, pasted pictures or gallery images. Open a thumbnail to view, use as a reference or unlink it. Portraits sync with the story via Drive and stay separate from the manuscript, cover and EPUB.',
    ),
    const _Topic(
      _Section.story,
      '图书导入、导出与按章同步',
      'Book files and chapter sync',
      'TXT、Markdown、EPUB 可导入为新书或追加到当前书，也可以整本或单章导出。EPUB 保留封面与正文插图。追加时保留当前书的封面。开启「存图与 Drive」的词库、预设和故事同步，可自动合并不同章节的修改，封面和插图原图也会同步。同章冲突可用「每次询问」处理。文件导出不能替代包含摘要和设置的配置备份。',
      'Import TXT, Markdown or EPUB as a new book or append to the current book. Export the whole book or one chapter. EPUB preserves covers and inline pictures. Appending keeps the current cover. Enable story sync in Save & Drive to combine chapter edits and sync original images. Use Ask each time for conflicts. Use a configuration backup to retain summaries and settings.',
    ),
    const _Topic(
      _Section.story,
      '续写、记忆与设定集',
      'Continue, memory and Lorebook',
      '在设定与参数中选择模型和续写篇幅。核心记忆写长期背景，作者注写当前语气，设定集按最近正文里的关键词触发。查看上下文预览确认发送内容，再填写剧情方向或直接续写。冒险模式下输入下一步行动。',
      'Choose a model and continuation length. Put lasting facts in Memory and current tone in Author’s Note. Lorebook entries activate on keywords in recent text. Preview the context, add optional guidance and continue. In adventure mode, enter an action.',
    ),
    const _Topic(
      _Section.story,
      '写文模型能看到多少内容',
      'How much text the model can read',
      '模型参数按模型与订阅档位显示基础窗口、手动上限和预留的续写量，单位是词元。Xialong 与 GLM-4.6 可手动把预览发到文本接口计数，续写长文时也会在发送前核对。脚本和临时摘要会影响实际输入。',
      'Model shows the context window for your plan and model, your manual limit and the output reserve in tokens. You can send previews to the Xialong or GLM-4.6 tokenizer. Long inputs are checked on continuation. Scripts and temporary recaps can change the final input.',
    ),
    const _Topic(
      _Section.story,
      '用外置 AI 精简前文',
      'Summarize with custom AI',
      '配置外置 AI 后默认开启，可在模型参数中关闭。点击续写时，放不下的旧正文可能发给选中的外置 AI 生成摘要，最多三段，可能产生费用。摘要仅在本次会话中复用，不改正文和手写摘要。重要线索建议写入大纲或章节摘要。',
      'Enabled by default if a custom AI profile is configured. Turn it off under Model. Continuing may send up to three omitted passages to the selected provider for a recap. Charges may apply. Recaps stay in memory. Save key events in the outline or chapter summaries.',
    ),
    const _Topic(
      _Section.story,
      '上下文、词元偏置与禁词',
      'Context, phrase bias and banned tokens',
      '在模型面板设置上下文上限、作者注位置和设定集回溯范围。Kayra 与 Erato 的短语偏置和禁词需填写对应分词器的词元 ID 序列。Xialong 与 GLM-4.6 可设系统提示词和单词元偏置，不支持禁词。旧版 Clio 配置会改用 Kayra。',
      'Set context size, note depth and lorebook search range by model. For Kayra and Erato, use token IDs for phrase bias or bans. Xialong and GLM-4.6 support system prompts and single-token bias without bans. Old Clio settings switch to Kayra.',
    ),
    const _Topic(
      _Section.story,
      '与官网交换故事文件',
      'NovelAI story files',
      '从书架或写文菜单导入 .story、.scenario 和 .lorebook。用「与官网交换故事文件」导出正文、记忆、作者注和基础设定集，或打开官网。文件不含历史、插图、脚本或生成参数。官网加密故事不会自动同步，请保留原文件。',
      'Import .story, .scenario and .lorebook files from the shelf or story menu. NovelAI story files exports text, Memory, Author’s Note and basic lore, or opens the website. History, art, scripts and generation parameters are omitted. Encrypted web stories do not sync automatically. Keep the originals.',
    ),
    const _Topic(
      _Section.story,
      '写作脚本与权限',
      'Story scripts and permissions',
      '打开「写作脚本」，新建或导入 .naiscript。脚本仅存本机，保存后需要手动启用。可限定当前故事。仅启用信任的脚本。脚本能读取正文、记忆、作者注、设定集与系统提示。支持八种钩子，可处理冒险输入、临时调整上下文或修改续写结果。',
      'Open Story scripts to create or import a .naiscript. Scripts stay local and need to be enabled after saving. Limit access to the current story if needed. Only enable trusted scripts. They can read text, memory, notes, lore and system prompts. Eight hooks support changes to adventure input, request context and model responses.',
    ),
    const _Topic(
      _Section.story,
      '语音朗读与 MP3',
      'Text to speech and MP3',
      '选中段落后点扬声器或在更多菜单选择「语音朗读」。未选中时可逐段浏览正文。选择 TTS v1 或 v2 并填写音色种子，点击生成才发送当前片段。在 Windows 和 macOS 可直接播放或停止，点击保存可导出 MP3。',
      'Select a passage and click the speaker or choose Text to speech from the menu. Without a selection, browse the story in parts. Choose TTS v1 or v2 and a voice seed. Only Generate sends the current part. Play and stop on Windows or macOS, or save the MP3.',
    ),
    const _Topic(
      _Section.story,
      '版本、润色与插图',
      'Snapshots, rewriting and illustrations',
      '改写前先保存快照。选中段落后可润色、扩写或为本段配图。从画廊关联插图，也可将生成结果插回故事。在更多菜单导出 Markdown。手机上从右上角 ⋮ 打开这些操作。',
      'Save a snapshot before changing course. Select a paragraph to polish, expand or illustrate it. Attach an image from Gallery or send a result back to the story. Export Markdown from the menu. On phones, open ⋮ at the top right.',
    ),
    _Topic(
      _Section.story,
      '插入和调整故事图片',
      'Insert and arrange story images',
      '在正文工具栏点图片按钮，选择本地文件或粘贴图片。电脑上也可将图片拖到正文，或在写作光标处按 $mod+V。阅读和双栏中，拖动图下的移动按钮调整位置，拖动宽度手柄等比缩放。点编辑按钮可修改图注、对齐和所属章节，也可在插图条右键或长按选择「位置与大小」。EPUB 和 Drive 保留每处插图的排版。',
      'Choose local files or paste from the image button in the writing toolbar. On desktop, drop images onto the text or press $mod+V at the caret. In Read or Split, drag the move or resize handle under an image. Edit its caption, alignment or chapter from Edit, or right-click or hold a thumbnail and choose Position and size. EPUB and Drive preserve each placement.',
    ),
    const _Topic(
      _Section.library,
      '分类、分组与批量整理',
      'Categories, subgroups and bulk actions',
      '在创作页点「全部分类」或「更多」可搜索分类和子分组，点结果直接筛选。选中的分类有超过 4 个子分组时，点「未分组」后的「更多子组」可搜索和切换该分类下的所有子分组。快捷分类按自定义顺序显示。词库页可单独搜索分类，点箭头展开或收起子分组。批量移动或删除前先检查勾选范围。清理空分类会保留已有词块。',
      'In Studio, choose All or More to search categories and subgroups, then select a result to filter snippets. If a category has more than four subgroups, select More groups next to Other to search and switch between its subgroups. Shortcuts follow your custom order. In Library, use the category search or the arrows to expand and collapse groups. Check selections before batch actions. Removing empty categories keeps your snippets.',
    ),
    const _Topic(
      _Section.library,
      '每张角色卡单选一个人物',
      'One character per slot',
      '内置分类「角色」（部分词库叫「角色词」）固定在首位，不能删除或改名，默认开启角色单选。自建分类开启单选后仍可排序和删除。在创作页选中目标卡，点人物主词块即可换人，再点同一个可取消。要同时画两个人，先点「+ 新角色」再选第二人。可在词库分类菜单里切换「角色单选」，仅影响写入人物正向的主词块。普通服装和姿势词块仍可追加。',
      'The built-in character category (角色 or 角色词) is pinned first and cannot be renamed or deleted. It uses single selection by default. Other single-selection categories remain movable and deletable. Select a target slot, then click a character to switch or click again to deselect. Choose + Role before picking a second person. Toggle One character per slot in the Library category menu. It only affects parent snippets targeting character prompts. Regular outfit and pose snippets still stack.',
    ),
    const _Topic(
      _Section.library,
      '换装分支与多选拼装',
      'Outfit branches and combinations',
      '把人物固定描述写入主词块，服装、发型和配饰放到子分支。互斥搭配用单选，可叠加的细节用多选。先在拼装台检查组合与目标角色，再插入提示词。',
      'Keep fixed traits in a parent snippet and add branches for outfits, hair or accessories. Use single choice for mutually exclusive items or multiple choice for layers. Check the combination and target character before inserting it.',
    ),
    const _Topic(
      _Section.library,
      '预设管理',
      'Manage presets',
      '从创作参数或 PNG 保存预设，选好主分类后可填写或选择子分类。在「词库 → 预设管理」编辑画风、角色和生成参数，置顶常用项或批量归类。删除子分类时预设回到主分类，删除主分类时预设移到「未分类」。',
      'Save a preset from Studio or a PNG. Choose a category and optionally enter or select a subcategory. In Library → Presets, edit style, characters and generation settings, pin favorites or move several presets together. Removing a subcategory returns its presets to the parent. Removing a category moves all its presets to Uncategorized.',
    ),
    const _Topic(
      _Section.gallery,
      '本地浏览与读图导参',
      'Browse and import PNG settings',
      '按目录、收藏、提示词、模型或 Seed 找图。打开大图可缩放查看，在信息区查看参数并导回创作页。也可导入外部原始 PNG。社交平台压缩过的图片可能已丢失参数。',
      'Find images by folder, favorites, prompt, model or seed. Zoom into a preview and use its information panel to send settings back to Studio. External original PNGs also work. Recompressed images may have lost their metadata.',
    ),
    const _Topic(
      _Section.gallery,
      '多选整理与删除',
      'Organize and delete',
      '选择「多选整理」后连续划过缩略图，可批量归类、收藏或删除。从已选项开始划动可取消选择。云端删除会把 Drive 文件移入回收站。创作页删除会永久移除本地原图，并把本次生成对应的 Drive 副本移入回收站。',
      'In multi-select mode, sweep across thumbnails to categorize, favorite or delete. Start on a selected item to deselect. Cloud deletion moves Drive files to Trash. Deletion from Studio permanently removes local originals and moves the matching Drive copies to Trash.',
    ),
    const _Topic(
      _Section.gallery,
      '云端画廊',
      'Cloud gallery',
      '在「设置 → 存图与 Drive」连接账号，再切换到画廊云端页浏览、导参或批量下载。先确认 Drive 账号和根目录。旧版文件夹可从设置里检查并迁移。',
      'Connect a Google account under Settings → Save & Drive. Then open the cloud gallery to browse, import settings or batch-download. Check the account and root folder. Use the migration option in Settings for older folders.',
    ),
    const _Topic(
      _Section.usage,
      '登录与查询余额',
      'Sign in and refresh balances',
      '在「用量」选择 Persistent API Token 或邮箱密码，点验证并登录。生图、图片处理和原生续写后会自动查询余额和额度。也可在账号卡手动刷新。展开账号详情查看订阅权益、优先任务和试用次数。不要分享凭证或把它们写入提示词。',
      'Sign in from Account with a persistent API token or email and password. The app checks balances and quota after generation, image edits and NovelAI continuations. You can also refresh the account card. Expand details for priority and trial usage. Keep credentials private and out of prompts.',
    ),
    const _Topic(
      _Section.usage,
      '官方账号管理',
      'Official account management',
      '从「用量」打开官方账号页面。注册、修改邮箱或密码、密码重置、订阅和购买在浏览器中完成。更改登录信息前请先备份故事。从「管理订阅」或「购买 Anlas」切回客户端后，账号卡会自动刷新一次。',
      'Open the official account pages from Account. Sign up, change your email or password, reset your password, subscribe or purchase in the browser. Back up stories before changing login details. The account card refreshes once when you return from Manage subscription or Buy Anlas.',
    ),
    const _Topic(
      _Section.usage,
      'Opus、Anlas 与趋势',
      'Opus, Anlas and trends',
      'V5 的 Opus 额度会逐渐恢复，用完后可能扣除 Anlas。参考图、批量、较大尺寸和更多步数会影响费用。切换图表查看出图数和估算消耗。张数预测与生成前提示仅供参考，实际扣费看服务端。',
      'Opus V5 quota recharges over time. Once depleted, requests may use Anlas. References, batches, resolution and steps affect cost. Switch charts to compare output counts with estimated usage. The service determines the final charge.',
    ),
    const _Topic(
      _Section.settings,
      '外观、语言与更新',
      'Appearance, language and updates',
      '在「外观与语言」点击主题或切换简体中文和 English，界面会立即更新。用「检查更新」查看新版本。更新窗口会显示正在同步的内容、估计进度和其他未完成任务。等任务完成并保存工作后，再点安装。',
      'Select a theme or switch between Chinese and English under Appearance. Changes take effect immediately. Check for updates shows what is syncing, estimated progress and other active tasks. Wait for them to finish and save your work before installing.',
    ),
    const _Topic(
      _Section.settings,
      '窗口位置、托盘与退出',
      'Window position, tray and quitting',
      '桌面端可记住窗口位置、大小与最大化状态，或用「重置窗口并居中」。开启关闭后继续运行时，Windows 从托盘恢复或右键退出，macOS 从 Dock 恢复或按 ⌘Q 退出。常驻托盘或菜单栏图标可单独设置。',
      'Remember the window position, size and maximized state, or reset and center the window. If the app stays open after closing, restore from the Windows tray or right-click to quit. On macOS use the Dock to restore or ⌘Q to quit. Configure persistent tray or menu bar icons separately.',
    ),
    const _Topic(
      _Section.settings,
      '生图启动默认项',
      'Image generation defaults',
      '在「操作与快捷键」选默认模型和画幅，展开「更多生成参数」调步数、CFG、采样器和张数等。可使用当前创作参数或恢复初始默认。自动保存后下次启动生效，点「应用到当前创作」可立即使用。不会保存提示词、角色、种子或图片。',
      'In Workflow & Keys, choose the default model and size. Expand more settings for steps, CFG, sampler and batch size. Copy the current Studio settings or restore defaults. Changes apply at next launch, or apply them to Studio now. Prompts, characters, seeds and images are excluded.',
    ),
    const _Topic(
      _Section.settings,
      '意外退出后恢复生图草稿',
      'Recover an image draft after an unexpected exit',
      '在设置的「操作」分栏开启后，当前生图草稿仅暂存于本机。意外中断后再次启动，选择「恢复草稿」可接着编辑提示词、积木、人物和参数，图片需重新选择。选择「放弃草稿」会删除暂存并沿用启动默认项。正常退出或关闭开关也会清除暂存。',
      'Enable draft recovery in Workflow settings to keep a local checkpoint. After an interruption, choose Restore draft to continue editing prompts, blocks, characters and settings. Reattach any images. Discard draft clears the checkpoint and keeps your startup defaults. A normal exit or turning recovery off also clears the checkpoint.',
    ),
    const _Topic(
      _Section.settings,
      '费用确认、批量提醒与快捷键',
      'Cost confirmation, alerts and shortcuts',
      '在「操作与快捷键」设置每批 Anlas 阈值。开启后，超出阈值或无法估价时会先询问。可分别打开系统通知和提示音。点击快捷键后按下新的组合，冲突时会提示。费用偏好和自定义快捷键可随 Drive 配置同步。',
      'Workflow settings can ask before a batch exceeds your Anlas threshold or has no estimate. Enable desktop alerts and sound independently. Click a shortcut and press a new combination. Cost preferences and shortcuts can sync with Drive.',
    ),
    const _Topic(
      _Section.settings,
      '启动与缓存',
      'Startup and cache',
      '在「外观与语言」控制登录系统后自动启动和最小化。缓存管理可调整解码图片内存和磁盘上限。清理缓存不影响原图、词库或草稿，重新编码风格图可能产生费用。这些设置只作用于本机。',
      'Appearance controls launch at login and minimized startup. Set memory and disk limits in Network & Backup. Clearing the cache keeps original images, library and drafts. Vibes may need paid re-encoding. These preferences are local.',
    ),
    const _Topic(
      _Section.settings,
      '自动存图和 Google Drive 同步',
      'Auto-save and Google Drive sync',
      '在「存图与 Drive」设置本地目录和文件名模板，手机使用应用目录。连接 Drive 后可分别同步词库、统计和原图。点顶栏账号旁的同步图标查看进度和上次同步时间。手机顶栏空间不足时，可从「设置 → 存图与 Drive」查看。遇到冲突选「每次询问」逐项比较。从同步历史恢复后会暂停自动同步，核对后手动同步。',
      'In Save & Drive set a folder and filename template. Phones use app storage. Connect Drive and choose library, usage or original image uploads separately. Select the sync icon next to your account for progress and the last sync time. On narrow phones, open Settings → Save & Drive. Choose Ask each time to review conflicts. Restoring history pauses auto-sync until you review and sync again.',
    ),
    const _Topic(
      _Section.settings,
      'AI 接口、网络与迁移',
      'AI providers, network and backup',
      '在「AI 接口」选择协议、地址、模型并测试连接。转换和自定义续写会把相关内容发送到所选服务。在「网络与迁移」设置代理和服务地址，导入或导出 JSON 备份。凭证和原图需另行保管。',
      'Under AI Providers choose a protocol, endpoint and model, then test the connection. Conversion and custom continuations send relevant content to that provider. Network & Backup manages proxies, service addresses and JSON import or export. Keep original images and credentials separately.',
    ),
    _Topic(
      _Section.keys,
      submit,
      submit,
      '在创作页生成图片或续写故事，在图片工具中提交当前操作。提交前请确认模型和预计费用。',
      'Generate an image, continue a story or apply the active image tool. Check the model and estimate first.',
    ),
    _Topic(
      _Section.keys,
      '切换页面',
      'Switch pages',
      [
        for (final action in ShortcutAction.values.skip(1).take(5))
          '${keys.label(action)}  ${action.zh}',
      ].join('\n'),
      [
        for (final action in ShortcutAction.values.skip(1).take(5))
          '${keys.label(action)}  ${action.en}',
      ].join('\n'),
    ),
    _Topic(
      _Section.keys,
      '$toggle · $snippets',
      '$toggle · $snippets',
      '$toggle 收起或展开创作左栏，写文时切换书架。$snippets 返回创作页并选中生图词块栏。',
      '$toggle toggles the Studio library or story shelf. $snippets returns to Studio and opens the image snippet pane.',
    ),
    const _Topic(
      _Section.keys,
      '自定义快捷键',
      'Keyboard shortcuts',
      '在桌面版设置中点击要修改的组合键，按下新组合后保存。已占用的组合会显示冲突。可单独恢复，也可重置全部快捷键。',
      'In desktop settings, click a shortcut, press a new combination and save. Conflicting bindings are flagged. Reset one shortcut or restore all defaults.',
    ),
    const _Topic(
      _Section.keys,
      '鼠标与触控',
      'Mouse and touch',
      '桌面拖入 NovelAI PNG 可读图导参。右键或长按打开更多操作。手机在画廊大图中左右滑动切换图片，双指缩放。重绘时先选手掌工具再拖动画布。',
      'Drop a NovelAI PNG onto the desktop app to import settings. Right-click or long-press for more actions. Swipe between gallery images on phones and pinch to zoom. Choose the hand tool to pan the inpainting canvas.',
    ),
  ];
}

class FeatureGuideDialog extends StatefulWidget {
  const FeatureGuideDialog({
    super.key,
    required this.zh,
    this.shortcuts = const {},
  });
  final bool zh;
  final Map<String, String> shortcuts;
  @override
  State<FeatureGuideDialog> createState() => _FeatureGuideDialogState();
}

class _FeatureGuideDialogState extends State<FeatureGuideDialog> {
  final _search = TextEditingController();
  _Section _section = _Section.start;
  late final _topicsList = _topics(widget.shortcuts);
  bool get zh => widget.zh;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _select(_Section section) {
    FocusScope.of(context).unfocus();
    setState(() {
      _section = section;
      _search.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final query = _search.text.trim().toLowerCase();
    final terms = query.split(RegExp(r'\s+'));
    final visible = _topicsList
        .where(
          (item) =>
              query.isEmpty ? item.section == _section : item.matches(terms),
        )
        .toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 880,
        height: 640,
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 650;
            final compact = box.maxHeight < 220;
            final close = IconButton(
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_rounded, size: 20),
            );
            final pad = wide ? 20.0 : 12.0;
            final results = visible.isEmpty
                ? Center(
                    child: Text(
                      zh
                          ? '没有找到相关说明，请换个关键词。'
                          : 'No matches. Try another keyword.',
                    ),
                  )
                : ListView.separated(
                    key: ValueKey((_section, query)),
                    padding: EdgeInsets.all(pad),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 28, color: palette.hairline),
                    itemBuilder: (context, i) {
                      final item = visible[i];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (query.isNotEmpty || i == 0)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Text(
                                item.section.label(zh),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: primary,
                                ),
                              ),
                            ),
                          Text(
                            zh ? item.title : item.englishTitle,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            zh ? item.text : item.englishText,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.6,
                            ),
                          ),
                        ],
                      );
                    },
                  );
            return Column(
              children: [
                if (!compact)
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad, 8, 8, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.menu_book_outlined,
                          size: 21,
                          color: primary,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            zh ? '功能指南' : 'Feature guide',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        close,
                      ],
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, compact ? 6 : 0, pad, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('feature-guide-search'),
                          controller: _search,
                          textInputAction: TextInputAction.search,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: zh
                                ? '搜索功能、操作或快捷键'
                                : 'Search tools or shortcuts',
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 19,
                            ),
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: zh ? '清除搜索' : 'Clear search',
                                    onPressed: () => _select(_section),
                                    icon: const Icon(
                                      Icons.clear_rounded,
                                      size: 18,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      if (compact) close,
                    ],
                  ),
                ),
                SizedBox(height: compact ? 6 : pad),
                if (!wide && !compact && query.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    child: DropdownButtonFormField<_Section>(
                      key: const ValueKey('feature-guide-sections'),
                      initialValue: _section,
                      isExpanded: true,
                      isDense: true,
                      decoration: InputDecoration(
                        labelText: zh ? '指南章节' : 'Guide Section',
                      ),
                      items: [
                        for (final group in _Section.values)
                          DropdownMenuItem(
                            value: group,
                            child: Row(
                              children: [
                                Icon(group.icon, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    group.label(zh),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      onChanged: (section) {
                        if (section != null) _select(section);
                      },
                    ),
                  ),
                Divider(height: 1, color: palette.hairline),
                Expanded(
                  child: wide
                      ? Row(
                          children: [
                            SizedBox(
                              width: 210,
                              child: Material(
                                color: palette.panelBg,
                                child: ListView(
                                  primary: false,
                                  padding: const EdgeInsets.all(10),
                                  children: [
                                    for (final group in _Section.values)
                                      ListTile(
                                        key: ValueKey('guide-${group.name}'),
                                        dense: true,
                                        selected:
                                            group == _section && query.isEmpty,
                                        selectedTileColor: palette.accentSoft,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        leading: Icon(group.icon, size: 18),
                                        minLeadingWidth: 18,
                                        horizontalTitleGap: 10,
                                        title: Text(group.label(zh)),
                                        onTap: () => _select(group),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            VerticalDivider(width: 1, color: palette.hairline),
                            Expanded(child: results),
                          ],
                        )
                      : results,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
