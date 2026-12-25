import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/story_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/novelai_text_service.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

class StoryStudioPage extends StatefulWidget {
  const StoryStudioPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<StoryStudioPage> createState() => _StoryStudioPageState();
}

class _StoryStudioPageState extends State<StoryStudioPage> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _contentCtrl = TextEditingController();
  final TextEditingController _memoryCtrl = TextEditingController();
  final TextEditingController _authorsNoteCtrl = TextEditingController();
  final TextEditingController _guidanceCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _editorScrollCtrl = ScrollController();

  String _boundStoryId = '';
  int _boundContentVersion = -1;
  int _inspectorTab = 0; // 0: Context, 1: Lorebook, 2: Model & Params
  bool _showBeginnerGuide = true;
  bool _syncingControllers = false;

  @override
  void initState() {
    super.initState();
    _syncFromController(forceAll: true);
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _memoryCtrl.dispose();
    _authorsNoteCtrl.dispose();
    _guidanceCtrl.dispose();
    _searchCtrl.dispose();
    _editorScrollCtrl.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    _syncFromController();
  }

  void _syncFromController({bool forceAll = false}) {
    final c = widget.controller;
    final doc = c.activeStory;
    final switchedStory = forceAll || doc.id != _boundStoryId;
    final versionChanged = c.storyContentVersion != _boundContentVersion;

    if (!switchedStory && !versionChanged) return;
    _syncingControllers = true;
    try {
      if (switchedStory) {
        _boundStoryId = doc.id;
        _titleCtrl.text = doc.title;
        _memoryCtrl.text = doc.memory;
        _authorsNoteCtrl.text = doc.authorsNote;
      }
      if (switchedStory || versionChanged) {
        _boundContentVersion = c.storyContentVersion;
        if (_contentCtrl.text != doc.content) {
          _contentCtrl.value = TextEditingValue(
            text: doc.content,
            selection: TextSelection.collapsed(offset: doc.content.length),
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_editorScrollCtrl.hasClients) {
              _editorScrollCtrl.animateTo(
                _editorScrollCtrl.position.maxScrollExtent,
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
              );
            }
          });
        }
      }
    } finally {
      _syncingControllers = false;
    }
  }

  void _commitStoryEdits() {
    if (_syncingControllers) return;
    final c = widget.controller;
    final doc = c.activeStory;
    c.updateActiveStory(
      doc.copyWith(
        title: _titleCtrl.text.trim().isEmpty
            ? (c.strings.zh ? '未命名故事' : 'Untitled Story')
            : _titleCtrl.text,
        content: _contentCtrl.text,
        memory: _memoryCtrl.text,
        authorsNote: _authorsNoteCtrl.text,
      ),
    );
  }

  Future<void> _triggerContinue() async {
    final c = widget.controller;
    if (c.isGeneratingStory) return;
    final guidance = _guidanceCtrl.text.trim();
    if (guidance.isNotEmpty) {
      _guidanceCtrl.clear();
    }
    await c.continueStory(guidance: guidance);
  }

  Future<void> _exportStory() async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final doc = c.activeStory;
    final safeName = doc.title
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim();
    final location = await getSaveLocation(
      suggestedName: '${safeName.isEmpty ? "story" : safeName}.md',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Markdown / Text', extensions: ['md', 'txt']),
      ],
    );
    if (location == null) return;
    final buf = StringBuffer()
      ..writeln('# ${doc.title}')
      ..writeln()
      ..writeln(doc.content);
    await File(location.path).writeAsString(buf.toString(), flush: true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          zh ? '已导出至 ${location.path}' : 'Exported to ${location.path}',
        ),
      ),
    );
  }

  void _illustrateCurrentScene() {
    final c = widget.controller;
    final zh = c.strings.zh;
    final sel = _contentCtrl.selection;
    String excerpt = '';
    if (sel.isValid && !sel.isCollapsed) {
      excerpt = _contentCtrl.text.substring(sel.start, sel.end).trim();
    }
    if (excerpt.isEmpty) {
      final full = _contentCtrl.text.trim();
      if (full.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              zh
                  ? '正文为空，请先写一段剧情再生成插图提示词'
                  : 'Write a paragraph first to illustrate it.',
            ),
          ),
        );
        return;
      }
      final paras = full
          .split(RegExp(r'\n{2,}'))
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      excerpt = paras.isNotEmpty
          ? paras.last
          : (full.length > 320 ? full.substring(full.length - 320) : full);
    }
    c.sendStoryExcerptToImageStudio(excerpt);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          zh
              ? '已将当前段落载入生图台「AI 转换」，点击生成提示词即可配图'
              : 'Scene sent to Image Studio AI Converter!',
        ),
      ),
    );
  }

  void _showContextPreviewDialog(
    BuildContext context,
    AssembledStoryContext assembled,
    bool zh,
  ) {
    final palette = StudioPalette.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '发给 AI 的完整上下文预览' : 'Assembled Context Preview'),
        content: SizedBox(
          width: 640,
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                zh
                    ? '约 ${assembled.estimatedTokens} tokens · 已自动触发 ${assembled.triggeredLorebook.length} 条设定集词条${assembled.trimmedPrefix ? "（已自动裁剪较早段落以适配上下文窗口）" : ""}'
                    : '~${assembled.estimatedTokens} tokens · ${assembled.triggeredLorebook.length} Lorebook entries active',
                style: Theme.of(ctx).textTheme.bodySmall
                    ?.copyWith(color: palette.mutedText),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.elevatedBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      assembled.promptText,
                      style: const TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 12.5,
                        height: 1.55,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '知道了' : 'Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _openLorebookEditor({LorebookEntry? existing}) async {
    final zh = widget.controller.strings.zh;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final keysCtrl = TextEditingController(
      text: existing?.keys.join(', ') ?? '',
    );
    final contentCtrl = TextEditingController(text: existing?.content ?? '');
    var alwaysActive = existing?.alwaysActive ?? false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(
            existing == null
                ? (zh ? '新增设定集词条 (Lorebook)' : 'New Lorebook Entry')
                : (zh ? '编辑设定集词条' : 'Edit Lorebook Entry'),
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    zh ? '当故事正文提到任意「触发关键词」时，该设定会自动注入 AI 上下文，防止长文吃设定。' : 'Injected automatically whenever any trigger keyword appears in recent story text.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: zh ? '词条名称（人物 / 地点 / 道具）' : 'Entry Name',
                      hintText: zh ? '例如：艾莉丝（银发少女）' : 'e.g. Iris',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: keysCtrl,
                    decoration: InputDecoration(
                      labelText: zh
                          ? '触发关键词（逗号分隔）'
                          : 'Trigger Keywords (comma-separated)',
                      hintText: zh ? '艾莉丝, 银发少女, 占星师' : 'Iris, silver hair',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: contentCtrl,
                    maxLines: 5,
                    decoration: InputDecoration(
                      labelText: zh ? '设定内容' : 'Lore Content',
                      hintText: zh
                          ? '简洁描述外貌、性格、关系或物品作用（建议 1~3 句话）'
                          : 'Concise description of character, place, or item',
                    ),
                  ),
                  const SizedBox(height: 8),
                  StudioSwitchRow(
                    label: zh ? '常驻生效（不依赖关键词）' : 'Always active',
                    subtitle: zh
                        ? '开启后每次续写都会注入，适合核心世界观规则'
                        : 'Always injected regardless of keywords',
                    value: alwaysActive,
                    onChanged: (v) => setS(() => alwaysActive = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty ||
                    contentCtrl.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: Text(zh ? '保存词条' : 'Save'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      final keys = keysCtrl.text
          .split(RegExp(r'[,，\n]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      widget.controller.upsertLorebookEntry(
        LorebookEntry(
          id: existing?.id ?? '',
          name: nameCtrl.text.trim(),
          keys: keys,
          content: contentCtrl.text.trim(),
          enabled: existing?.enabled ?? true,
          alwaysActive: alwaysActive,
        ),
      );
    }

    nameCtrl.dispose();
    keysCtrl.dispose();
    contentCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final isMac = DesktopPlatform.isMacOS;
    final doc = c.activeStory;
    final assembled = StoryContextBuilder.assemble(
      doc,
      guidance: _guidanceCtrl.text,
      maxChars: c.storyConfig.model.maxContextChars,
    );

    return CallbackShortcuts(
      bindings: {
        SingleActivator(
          LogicalKeyboardKey.enter,
          meta: isMac,
          control: !isMac,
        ): () {
          unawaited(_triggerContinue());
        },
      },
      child: Row(
        children: [
          if (c.showStoryShelfPane) ...[
            SizedBox(
              width: 256,
              child: _buildShelfColumn(context, c, zh, palette),
            ),
            Container(width: 1, color: palette.hairline),
          ],
          Expanded(
            child: _buildEditorColumn(context, c, doc, assembled, zh, palette),
          ),
          if (c.showStoryInspectorPane) ...[
            Container(width: 1, color: palette.hairline),
            SizedBox(
              width: 320,
              child: _buildInspectorColumn(
                context,
                c,
                doc,
                assembled,
                zh,
                palette,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildShelfColumn(
    BuildContext context,
    AppController c,
    bool zh,
    StudioPalette palette,
  ) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = c.stories.where((s) {
      if (query.isEmpty) return true;
      return s.title.toLowerCase().contains(query) ||
          s.content.toLowerCase().contains(query);
    }).toList();

    return Container(
      color: palette.panelBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Row(
              children: [
                Text(
                  zh ? '故事书架' : 'Stories',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: () => c.createBlankStory(),
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: Text(zh ? '新建' : 'New'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 12.5),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 16),
                hintText: zh ? '搜索故事标题或内容...' : 'Search stories...',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
              children: [
                for (final story in filtered)
                  _StoryShelfTile(
                    story: story,
                    selected: story.id == c.activeStory.id,
                    zh: zh,
                    onTap: () => c.selectStory(story.id),
                    onDuplicate: () => c.duplicateStory(story.id),
                    onDelete: () => c.deleteStory(story.id),
                  ),
                const SizedBox(height: 12),
                Divider(height: 1, color: palette.hairline),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_stories_rounded,
                        size: 14,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        zh ? '新手一键开篇模板' : 'Quick-Start Templates',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    zh
                        ? '已预填记忆、作者注和设定集，点一下就能直接点「续写」体验！'
                        : 'Pre-filled with Memory, Author\'s Note & Lorebook.',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: palette.mutedText, height: 1.35),
                  ),
                ),
                const SizedBox(height: 8),
                for (final tpl in kStoryStarterTemplates)
                  _TemplateStarterCard(
                    template: tpl,
                    zh: zh,
                    onTap: () {
                      c.createStoryFromTemplate(tpl);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            zh
                                ? '已创建模板故事「${tpl.title}」，直接点下方「续写故事」试试吧！'
                                : 'Created "${tpl.title}". Click Continue Story to begin!',
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditorColumn(
    BuildContext context,
    AppController c,
    StoryDocument doc,
    AssembledStoryContext assembled,
    bool zh,
    StudioPalette palette,
  ) {
    final primary = Theme.of(context).colorScheme.primary;
    final mod = DesktopPlatform.primaryModifierLabel;
    final charCount = doc.content.trim().length;

    return Container(
      color: palette.canvasBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top editorial header
          Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
            decoration: BoxDecoration(
              color: palette.panelBg,
              border: Border(bottom: BorderSide(color: palette.hairline)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _titleCtrl,
                    onChanged: (_) => _commitStoryEdits(),
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                      hintText: zh ? '输入故事标题...' : 'Story title...',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: palette.elevatedBg,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Text(
                    zh
                        ? '$charCount 字 · 约 ${assembled.estimatedTokens} tokens · 触发 ${assembled.triggeredLorebook.length} 设定'
                        : '$charCount chars · ~${assembled.estimatedTokens} tok · ${assembled.triggeredLorebook.length} lore',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontFamily: 'JetBrainsMono',
                      color: palette.mutedText,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: zh ? '查看发给 AI 的完整上下文' : 'Preview context',
                  child: IconButton(
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    onPressed: () =>
                        _showContextPreviewDialog(context, assembled, zh),
                  ),
                ),
                Tooltip(
                  message: zh ? '导出为 Markdown / TXT' : 'Export Story',
                  child: IconButton(
                    icon: const Icon(Icons.download_outlined, size: 18),
                    onPressed: _exportStory,
                  ),
                ),
                Tooltip(
                  message: zh ? '显示/隐藏新手上手提示' : 'Toggle Beginner Tips',
                  child: IconButton(
                    icon: Icon(
                      _showBeginnerGuide
                          ? Icons.lightbulb_rounded
                          : Icons.lightbulb_outline_rounded,
                      size: 18,
                      color: _showBeginnerGuide ? primary : null,
                    ),
                    onPressed: () => setState(
                      () => _showBeginnerGuide = !_showBeginnerGuide,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Dismissible Beginner Guide Banner
          if (_showBeginnerGuide)
            Container(
              margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              decoration: BoxDecoration(
                color: palette.accentSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: primary.withValues(alpha: 0.28)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 17, color: primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          zh
                              ? 'NovelAI 写文新手 3 步上手'
                              : 'Quick Guide to NovelAI Storyteller',
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          zh
                              ? '1. 它是「续写引擎」：在正文写几句开头（或点左侧一键开篇模板），直接点下方「续写故事」就会顺着文风往下写；\n'
                                    '2. 想控制走向：在底部输入一句大白话剧情引导（不满意随时点「重写上段」或「撤回」）；\n'
                                    '3. 防止吃设定：右侧可填「核心记忆」「作者注」与按关键词自动生效的「设定集」。没有 NovelAI 文本月卡也能在右侧切换「自定义 AI 接口」直接写！'
                              : '1. NovelAI continues your prose directly — write an opening or pick a template on the left and press Continue;\n'
                                    '2. Steer the plot anytime using the guidance bar below, or click Retry / Undo;\n'
                                    '3. Use Memory, Author\'s Note, and keyword-triggered Lorebook on the right to keep characters consistent.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(height: 1.45),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 16),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    onPressed: () => setState(() => _showBeginnerGuide = false),
                  ),
                ],
              ),
            ),

          // Error / Subscription hint banner
          if (c.storyError != null)
            Container(
              margin: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0x22EF4444),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0x66EF4444)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: Color(0xFFF87171),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      c.storyError!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (c.storyNeedsSubscriptionHint &&
                      c.aiProfiles.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () {
                        c.updateStoryConfig(
                          c.storyConfig.copyWith(
                            backend: StoryEngineBackend.customAi,
                          ),
                        );
                      },
                      child: Text(zh ? '改用自定义 AI 写文' : 'Use Custom AI'),
                    ),
                  ] else if (c.storyNeedsSubscriptionHint &&
                      c.aiProfiles.isEmpty) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () =>
                          c.selectDestination(AppDestination.settings),
                      child: Text(zh ? '去配自定义 AI' : 'Add AI Provider'),
                    ),
                  ],
                ],
              ),
            ),

          // Main Story Editor
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: Container(
                decoration: BoxDecoration(
                  color: palette.panelBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: palette.hairline),
                ),
                child: Scrollbar(
                  controller: _editorScrollCtrl,
                  child: SingleChildScrollView(
                    controller: _editorScrollCtrl,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 26,
                      vertical: 22,
                    ),
                    child: TextField(
                      controller: _contentCtrl,
                      onChanged: (_) => _commitStoryEdits(),
                      maxLines: null,
                      minLines: 18,
                      readOnly: c.isGeneratingStory,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontSize: 15.5,
                        height: 1.82,
                        letterSpacing: 0.2,
                      ),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                        hintText: zh
                            ? '在这里开始写你的故事开头（或者直接点击左侧「新手一键开篇模板」体验）…\n\n小提示：选中正文中的任意一段，再点下方「为本段配图」，可以直接把剧情转成生图提示词！'
                            : 'Begin writing your story here, or pick a quick-start template on the left…',
                        hintStyle: TextStyle(
                          color: palette.mutedText,
                          height: 1.7,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Bottom Action & Guidance Dock
          Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
            decoration: BoxDecoration(
              color: palette.panelBg,
              border: Border(top: BorderSide(color: palette.hairline)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _guidanceCtrl,
                  enabled: !c.isGeneratingStory,
                  onSubmitted: (_) => unawaited(_triggerContinue()),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(
                      doc.adventureMode
                          ? Icons.sports_esports_outlined
                          : Icons.edit_note_rounded,
                      size: 18,
                    ),
                    hintText: doc.adventureMode
                        ? (zh
                              ? '文字冒险模式 · 输入你的行动（例如：推开橡木大门走进大厅，举起煤油灯查看四周）'
                              : 'Adventure mode · Enter your action...')
                        : (zh
                              ? '可选：用大白话引导下一段剧情（留空则直接自由续写），例如：让银发少女拿出那枚残月怀表…'
                              : 'Optional plot guidance (leave blank to continue freely)...'),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: c.isGeneratingStory || !c.canUndoStory
                          ? null
                          : c.undoLastStoryContinuation,
                      icon: const Icon(Icons.undo_rounded, size: 15),
                      label: Text(zh ? '撤回' : 'Undo'),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: c.isGeneratingStory || !c.canUndoStory
                          ? null
                          : () => unawaited(c.retryLastStoryContinuation()),
                      icon: const Icon(Icons.refresh_rounded, size: 15),
                      label: Text(zh ? '重写上段' : 'Retry'),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: c.isGeneratingStory
                          ? null
                          : _illustrateCurrentScene,
                      icon: const Icon(Icons.palette_outlined, size: 15),
                      label: Text(zh ? '为本段配图' : 'Illustrate'),
                    ),
                    const Spacer(),
                    if (c.isGeneratingStory)
                      FilledButton.icon(
                        onPressed: c.stopStoryGeneration,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFDC2626),
                        ),
                        icon: const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                        label: Text(zh ? '停止生成' : 'Stop'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: () => unawaited(_triggerContinue()),
                        icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                        label: Text(
                          doc.adventureMode
                              ? (zh ? '执行行动 ($mod+↵)' : 'Act ($mod+↵)')
                              : (zh ? '续写故事 ($mod+↵)' : 'Continue ($mod+↵)'),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInspectorColumn(
    BuildContext context,
    AppController c,
    StoryDocument doc,
    AssembledStoryContext assembled,
    bool zh,
    StudioPalette palette,
  ) {
    final triggeredIds = assembled.triggeredLorebook.map((e) => e.id).toSet();

    return Container(
      color: palette.panelBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: StudioSegment<int>(
              items: [
                (value: 0, icon: null, label: zh ? '记忆与文风' : 'Context'),
                (
                  value: 1,
                  icon: null,
                  label: zh
                      ? '设定集 (${doc.lorebook.length})'
                      : 'Lore (${doc.lorebook.length})',
                ),
                (value: 2, icon: null, label: zh ? '模型参数' : 'Model'),
              ],
              selected: _inspectorTab,
              onChanged: (v) => setState(() => _inspectorTab = v),
            ),
          ),
          Divider(height: 1, color: palette.hairline),
          Expanded(
            child: switch (_inspectorTab) {
              0 => _buildContextTab(context, c, doc, zh, palette),
              1 => _buildLorebookTab(
                context,
                c,
                doc,
                triggeredIds,
                zh,
                palette,
              ),
              _ => _buildModelParamsTab(context, c, zh, palette),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildContextTab(
    BuildContext context,
    AppController c,
    StoryDocument doc,
    bool zh,
    StudioPalette palette,
  ) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        StudioSwitchRow(
          label: zh ? '互动文字冒险模式 (RPG)' : 'Text Adventure Mode',
          subtitle: zh
              ? '开启后底部变为「行动输入」，AI 自动扮演主持人演绎结果'
              : 'Turns guidance bar into player actions (> Action)',
          value: doc.adventureMode,
          onChanged: (v) => c.updateActiveStory(doc.copyWith(adventureMode: v)),
        ),
        const SizedBox(height: 14),
        Text(
          zh ? '核心记忆 (Memory)' : 'Memory',
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          zh ? '放在上下文最顶部，写故事背景、主角身份、当前主线目标——防止 AI 写着写着忘掉设定。' : 'Pinned at the top of context: world, protagonist, and current goal.',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: palette.mutedText),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _memoryCtrl,
          onChanged: (_) => _commitStoryEdits(),
          maxLines: 5,
          style: const TextStyle(fontSize: 12.5, height: 1.5),
          decoration: InputDecoration(
            hintText: zh
                ? '[ 题材: 奇幻轻小说; 主角: ...; 背景: ... ]'
                : '[ Genre: Fantasy; Protagonist: ... ]',
          ),
        ),
        const SizedBox(height: 16),
        Text(
          zh ? '作者注 / 文风控制 (Author\'s Note)' : 'Author\'s Note',
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          zh ? '紧贴最新剧情插入，最适合控制当下的氛围、语气和节奏。点下方标签即可一键套用：' : 'Injected near the bottom of your story to strongly steer tone & pacing:',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: palette.mutedText),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final chip in kAuthorNoteStyleChips)
              ActionChip(
                label: Text(
                  zh ? chip.zh : chip.en,
                  style: const TextStyle(fontSize: 11.5),
                ),
                onPressed: () {
                  _authorsNoteCtrl.text = chip.snippet;
                  _commitStoryEdits();
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _authorsNoteCtrl,
          onChanged: (_) => _commitStoryEdits(),
          maxLines: 4,
          style: const TextStyle(fontSize: 12.5, height: 1.5),
          decoration: InputDecoration(
            hintText: zh
                ? '[ 文风: 画面感强、对话自然生动、氛围温馨 ]'
                : '[ Style: vivid imagery, natural dialogue ]',
          ),
        ),
      ],
    );
  }

  Widget _buildLorebookTab(
    BuildContext context,
    AppController c,
    StoryDocument doc,
    Set<String> triggeredIds,
    bool zh,
    StudioPalette palette,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                zh ? '设定集就像“智能角色/道具百科”：正文最近提到触发词时自动生效，未提到时不占上下文空间。' : 'Smart encyclopedia: entries activate automatically when keywords appear in your story.',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: palette.mutedText, height: 1.4),
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                onPressed: () => _openLorebookEditor(),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(zh ? '新增设定词条' : 'Add Lorebook Entry'),
              ),
            ],
          ),
        ),
        Expanded(
          child: doc.lorebook.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      zh
                          ? '还没有设定集词条。\n点上方按钮添加主角、配角或世界观设定吧！'
                          : 'No Lorebook entries yet.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: palette.mutedText),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                  itemCount: doc.lorebook.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final entry = doc.lorebook[i];
                    final active = triggeredIds.contains(entry.id);
                    return Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: palette.elevatedBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: active
                              ? const Color(0x884ADE80)
                              : palette.hairline,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  entry.name,
                                  style: Theme.of(context).textTheme.labelLarge
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (active)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0x224ADE80),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    entry.alwaysActive
                                        ? (zh ? '常驻' : 'Always')
                                        : (zh ? '已触发' : 'Active'),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: Color(0xFF4ADE80),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 15),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 26,
                                  minHeight: 26,
                                ),
                                onPressed: () =>
                                    _openLorebookEditor(existing: entry),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 15,
                                ),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 26,
                                  minHeight: 26,
                                ),
                                onPressed: () =>
                                    c.deleteLorebookEntry(entry.id),
                              ),
                            ],
                          ),
                          if (entry.keys.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              '${zh ? "触发词：" : "Keys: "}${entry.keys.join(" · ")}',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: palette.mutedText),
                            ),
                          ],
                          const SizedBox(height: 5),
                          Text(
                            entry.content,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(height: 1.4),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildModelParamsTab(
    BuildContext context,
    AppController c,
    bool zh,
    StudioPalette palette,
  ) {
    final cfg = c.storyConfig;
    final primary = Theme.of(context).colorScheme.primary;
    final activeProfile = c.activeAiProfile;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          zh ? '写文引擎' : 'Story Engine',
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        StudioSegment<StoryEngineBackend>(
          items: [
            (
              value: StoryEngineBackend.novelAi,
              icon: Icons.auto_awesome_rounded,
              label: zh ? 'NovelAI 官方' : 'NovelAI',
            ),
            (
              value: StoryEngineBackend.customAi,
              icon: Icons.smart_toy_outlined,
              label: zh ? '自定义 AI' : 'Custom AI',
            ),
          ],
          selected: cfg.backend,
          onChanged: (b) => c.updateStoryConfig(cfg.copyWith(backend: b)),
        ),
        const SizedBox(height: 12),
        if (cfg.backend == StoryEngineBackend.novelAi) ...[
          Text(
            zh ? '选择 NovelAI 故事模型' : 'NovelAI Story Model',
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          for (final model in NaiTextModel.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: GestureDetector(
                onTap: () => c.updateStoryConfig(cfg.copyWith(model: model)),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cfg.model == model
                          ? palette.accentSoft
                          : palette.elevatedBg,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: cfg.model == model ? primary : palette.hairline,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                model.label(zh),
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: palette.panelBg,
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(color: palette.hairline),
                              ),
                              child: Text(
                                model.tierHint,
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontFamily: 'JetBrainsMono',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          model.desc(zh),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: palette.mutedText,
                                height: 1.35,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: palette.elevatedBg,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: palette.hairline),
            ),
            child: activeProfile == null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        zh
                            ? '尚未配置自定义 AI 接口（如 DeepSeek / Gemini / OpenAI / Claude）。'
                            : 'No custom AI provider configured yet.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: () =>
                            c.selectDestination(AppDestination.settings),
                        child: Text(zh ? '前往「设置 → AI 接口」配置' : 'Open Settings'),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${zh ? "当前启用：" : "Active: "}${activeProfile.name}',
                        style: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${activeProfile.model} · ${activeProfile.baseUrl}',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: palette.mutedText),
                      ),
                    ],
                  ),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          zh ? '一键写作风格预设（推荐新手直接选）' : 'Writing Style Preset',
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        StudioSegment<StoryStylePreset>(
          items: StoryStylePreset.values
              .map(
                (p) => (
                  value: p,
                  icon: null,
                  label: zh
                      ? switch (p) {
                          StoryStylePreset.balanced => '均衡自然',
                          StoryStylePreset.creative => '脑洞创意',
                          StoryStylePreset.focused => '严谨贴合',
                        }
                      : p.enLabel,
                ),
              )
              .toList(),
          selected: cfg.stylePreset,
          onChanged: (p) => c.updateStoryConfig(cfg.applyPreset(p)),
        ),
        const SizedBox(height: 4),
        Text(
          cfg.stylePreset.desc(zh),
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: palette.mutedText),
        ),
        const SizedBox(height: 14),
        Text(
          zh ? '每次续写篇幅' : 'Continuation Length',
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        StudioSegment<int>(
          items: [
            (value: 80, icon: null, label: zh ? '短 (80)' : 'Short (80)'),
            (value: 160, icon: null, label: zh ? '中 (160)' : 'Med (160)'),
            (value: 280, icon: null, label: zh ? '长 (280)' : 'Long (280)'),
          ],
          selected: cfg.maxLength <= 100
              ? 80
              : (cfg.maxLength >= 240 ? 280 : 160),
          onChanged: (v) => c.updateStoryConfig(cfg.copyWith(maxLength: v)),
        ),
        const SizedBox(height: 12),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 4),
          title: Text(
            zh ? '高级采样参数（可选微调）' : 'Advanced Sampling (Optional)',
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          children: [
            _ParamSliderRow(
              label: zh ? '随机度 Temperature' : 'Temperature',
              valueLabel: cfg.temperature.toStringAsFixed(2),
              value: cfg.temperature.clamp(0.2, 2.0),
              min: 0.2,
              max: 2.0,
              divisions: 36,
              onChanged: (v) =>
                  c.updateStoryConfig(cfg.copyWith(temperature: v)),
            ),
            _ParamSliderRow(
              label: zh ? '最大长度 Max Tokens' : 'Max Tokens',
              valueLabel: '${cfg.maxLength}',
              value: cfg.maxLength.toDouble().clamp(40, 400),
              min: 40,
              max: 400,
              divisions: 18,
              onChanged: (v) =>
                  c.updateStoryConfig(cfg.copyWith(maxLength: v.round())),
            ),
            _ParamSliderRow(
              label: 'Top-P',
              valueLabel: cfg.topP.toStringAsFixed(2),
              value: cfg.topP.clamp(0.5, 1.0),
              min: 0.5,
              max: 1.0,
              divisions: 25,
              onChanged: (v) => c.updateStoryConfig(cfg.copyWith(topP: v)),
            ),
            _ParamSliderRow(
              label: zh ? '重复惩罚 Rep. Penalty' : 'Repetition Penalty',
              valueLabel: cfg.repetitionPenalty.toStringAsFixed(2),
              value: cfg.repetitionPenalty.clamp(1.0, 4.0),
              min: 1.0,
              max: 4.0,
              divisions: 30,
              onChanged: (v) =>
                  c.updateStoryConfig(cfg.copyWith(repetitionPenalty: v)),
            ),
            StudioSwitchRow(
              label: zh ? '尽量补全完整句子' : 'Finish complete sentence',
              subtitle: zh
                  ? '防止在句号前突然截断'
                  : 'Avoid cutting off mid-sentence at token limit',
              value: cfg.generateUntilSentence,
              onChanged: (v) =>
                  c.updateStoryConfig(cfg.copyWith(generateUntilSentence: v)),
            ),
          ],
        ),
      ],
    );
  }
}

class _StoryShelfTile extends StatefulWidget {
  const _StoryShelfTile({
    required this.story,
    required this.selected,
    required this.zh,
    required this.onTap,
    required this.onDuplicate,
    required this.onDelete,
  });

  final StoryDocument story;
  final bool selected;
  final bool zh;
  final VoidCallback onTap;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  State<_StoryShelfTile> createState() => _StoryShelfTileState();
}

class _StoryShelfTileState extends State<_StoryShelfTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final bg = widget.selected
        ? palette.accentSoft
        : (_hovered ? palette.hoverBg : palette.hoverBg.withValues(alpha: 0.0));

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: widget.selected
                    ? primary.withValues(alpha: 0.4)
                    : palette.hairline.withValues(alpha: 0.0),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (widget.story.adventureMode) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              margin: const EdgeInsets.only(right: 5),
                              decoration: BoxDecoration(
                                color: primary.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'RPG',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: primary,
                                ),
                              ),
                            ),
                          ],
                          Expanded(
                            child: Text(
                              widget.story.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(
                                    fontWeight: widget.selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                  ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${widget.story.content.trim().length} ${widget.zh ? "字" : "chars"} · ${widget.story.lorebook.length} ${widget.zh ? "设定" : "lore"}',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: palette.mutedText, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                if (_hovered || widget.selected) ...[
                  IconButton(
                    icon: const Icon(Icons.copy_outlined, size: 14),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    tooltip: widget.zh ? '复制故事' : 'Duplicate',
                    onPressed: widget.onDuplicate,
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 14),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    tooltip: widget.zh ? '删除故事' : 'Delete',
                    onPressed: widget.onDelete,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TemplateStarterCard extends StatefulWidget {
  const _TemplateStarterCard({
    required this.template,
    required this.zh,
    required this.onTap,
  });

  final StoryStarterTemplate template;
  final bool zh;
  final VoidCallback onTap;

  @override
  State<_TemplateStarterCard> createState() => _TemplateStarterCardState();
}

class _TemplateStarterCardState extends State<_TemplateStarterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: _hovered ? palette.hoverBg : palette.elevatedBg,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: _hovered
                    ? primary.withValues(alpha: 0.4)
                    : palette.hairline,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.zh ? widget.template.zhName : widget.template.enName,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.zh ? widget.template.zhTag : widget.template.enTag,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: palette.mutedText, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ParamSliderRow extends StatelessWidget {
  const _ParamSliderRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(label, style: Theme.of(context).textTheme.labelSmall),
            const Spacer(),
            Text(
              valueLabel,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(fontFamily: 'JetBrainsMono'),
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
