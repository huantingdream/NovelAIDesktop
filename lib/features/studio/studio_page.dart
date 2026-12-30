import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/account_models.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/models/shortcut_bindings.dart';
import '../../core/models/story_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/novelai_api.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/character_stage_2d.dart';
import '../../shared/widgets/image_actions.dart';
import '../../shared/widgets/preset_categories.dart';
import '../../shared/widgets/prompt_syntax_bar.dart';
import '../../shared/widgets/prompt_tag_field.dart';
import '../../shared/widgets/resizable_split.dart';
import '../../shared/widgets/split_image_compare.dart';
import '../../shared/widgets/studio_controls.dart';
import 'character_prompts_panel.dart';
import 'canvas_editor_dialog.dart';
import 'clear_prompts_dialog.dart';
import 'generated_image_actions.dart';
import 'generation_confirmation.dart';
import 'prompt_blocks_editor.dart';
import 'studio_library_panel.dart';
import 'image_tools_dialog.dart';
import 'studio_images_panel.dart';

enum _PromptSection {
  positive,
  negative,
  characters;

  static _PromptSection forTarget(SnippetTarget target) => switch (target) {
    SnippetTarget.positive => positive,
    SnippetTarget.negative => negative,
    SnippetTarget.character || SnippetTarget.characterNegative => characters,
  };
}

/// Desktop keeps the canvas between a resizable library and a tabbed editor.
/// On narrow screens the canvas and prompt editor share the Studio page.
class StudioPage extends StatefulWidget {
  const StudioPage({super.key, required this.controller});

  static const maxInspectorWidth = 480.0;
  final AppController controller;

  @override
  State<StudioPage> createState() => StudioPageState();
}

class StudioPageState extends State<StudioPage> {
  late final TextEditingController _rawPromptCtrl;
  late final TextEditingController _negPromptCtrl;
  late final TextEditingController _seedCtrl;
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;

  double _libraryWidth = 282;
  static const _defaultInspectorWidth = 380.0;
  static const _minInspectorWidth = 320.0;
  double _inspectorWidth = _defaultInspectorWidth;
  _PromptSection _compactTab = _PromptSection.positive;
  final _collapsed = <_PromptSection>{};
  final _promptViewport = GlobalKey();
  final _sectionKeys = {for (final s in _PromptSection.values) s: GlobalKey()};
  final _roleKeys = <int, GlobalKey>{};
  int _mobileSubTab = 0; // 0: Studio Canvas & Prompt, 1: Library, 2: Params
  bool _compareMode = false;
  bool _attachingResult = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.controller.config;
    _rawPromptCtrl = TextEditingController(text: cfg.prompt);
    _negPromptCtrl = TextEditingController(text: cfg.negativePrompt);
    _seedCtrl = TextEditingController(text: cfg.seed?.toString() ?? '');
    _widthCtrl = TextEditingController(text: cfg.width.toString());
    _heightCtrl = TextEditingController(text: cfg.height.toString());
    if (widget.controller.hasPendingAiSourceText) {
      _mobileSubTab = 1;
    }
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
    if (widget.controller.hasPendingAiSourceText &&
        _mobileSubTab != 1 &&
        mounted) {
      setState(() => _mobileSubTab = 1);
    }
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

  void submitShortcut() {
    if (!widget.controller.isGenerating) _onGenerate();
  }

  Future<void> _onGenerate() async {
    final zh = widget.controller.strings.zh;
    _applyDimensionField(isWidth: true, raw: _widthCtrl.text);
    _applyDimensionField(isWidth: false, raw: _heightCtrl.text);
    if (!widget.controller.isLoggedIn) {
      final c = widget.controller;
      showStudioFeedback(
        context,
        zh
            ? '请先在「用量」页登录 NovelAI 或填写 Persistent API Token'
            : 'Please sign in or configure your Persistent API Token first',
        actionLabel: zh ? '前往登录' : 'Sign In',
        onAction: () => c.selectDestination(AppDestination.account),
        haptic: false,
      );
      return;
    }
    try {
      if (widget.controller.isGenerating ||
          !await confirmGenerationCost(context, widget.controller) ||
          !mounted) {
        return;
      }
      final results = await widget.controller.generateImages();
      if (!mounted) return;
      if (results.isNotEmpty) {
        final savedCount = results.where((r) => r.savedPath != null).length;
        showStudioFeedback(
          context,
          zh
              ? '生图完成：共 ${results.length} 张${savedCount > 0 ? '，已自动保存' : ''}'
              : 'Generated ${results.length} image(s)${savedCount > 0 ? ' (auto-saved)' : ''}',
          haptic: false,
        );
      }
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, e.toString(), haptic: false);
    }
  }

  Future<void> _importFromPng() async {
    final zh = widget.controller.strings.zh;
    try {
      final file = await FileTransferService.pickBinaryFile(
        acceptedTypeGroups: const [FileTransferService.pngTypeGroup],
      );
      if (file == null) return;
      final meta = PngMetadataParser.parse(file.bytes);
      widget.controller.importMetadataToStudio(meta);
      if (!mounted) return;
      showStudioFeedback(
        context,
        zh ? '已导入「${file.name}」参数' : 'Imported metadata from ${file.name}',
        actionLabel: widget.controller.canUndoStudio
            ? (zh ? '撤回' : 'Undo')
            : null,
        onAction: widget.controller.canUndoStudio
            ? widget.controller.undoStudioChange
            : null,
      );
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, e.toString());
    }
  }

  Future<void> _saveAsPresetDialog() async {
    final c = widget.controller;
    final created = await showSaveStudioPresetDialog(context, c);
    if (!mounted || created == null) return;
    showStudioFeedback(
      context,
      c.strings.zh
          ? '已保存预设「${created.name}」'
          : 'Saved preset "${created.name}"',
    );
  }

  void _showSnippetTargets(Set<SnippetTarget> targets) {
    widget.controller.openStudioInspector(StudioInspectorTab.prompts);
    final sections = targets.map(_PromptSection.forTarget).toSet();
    setState(() {
      _compactTab = sections.first;
      _collapsed.removeAll(sections);
    });
    _revealSection(sections.first, activeRole: true);
  }

  void _toggleSection(_PromptSection section) {
    final opening = _collapsed.contains(section);
    setState(() {
      if (opening) {
        _collapsed.remove(section);
      } else {
        _collapsed.add(section);
      }
    });
    if (opening) _revealSection(section);
  }

  // Do not jump while adding more snippets to a section already in view.
  void _revealSection(_PromptSection section, {bool activeRole = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _collapsed.contains(section)) return;
      final viewport = _promptViewport.currentContext?.findRenderObject();
      if (viewport is! RenderBox) return;
      final role = activeRole && section == _PromptSection.characters
          ? _roleKeys[widget.controller.activeCharacterIndex]?.currentContext
          : null;
      final anchor = role ?? _sectionKeys[section]?.currentContext;
      final box = anchor?.findRenderObject();
      if (anchor == null || box is! RenderBox) return;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top >= 0 && top + box.size.height <= viewport.size.height) return;
      Scrollable.ensureVisible(
        anchor,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        alignmentPolicy: top >= 0 && box.size.height <= viewport.size.height
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.explicit,
      );
    });
  }

  /// Respects each snippet's own declared target (`positive`, `negative`,
  /// `character`, `characterNegative`) instead of blindly overwriting it with
  /// whichever panel happened to be open when dropped.
  void _acceptSmartDrop(DraggedSnippetBundle bundle) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final resolvedRoleIdx = c.applySnippetsToStudio(
      items: bundle.items,
      replace: false,
      targetCharacterIndex: c.activeCharacterIndex,
      allowDedicatedSlot: true,
      onRejected: (reason) => showStudioFeedback(context, reason),
    );
    if (resolvedRoleIdx < 0 || bundle.items.isEmpty) return;

    final hasPos = bundle.items.any((s) => s.target == SnippetTarget.positive);
    final hasNeg = bundle.items.any((s) => s.target == SnippetTarget.negative);
    final hasChar = bundle.items.any(
      (s) =>
          s.target == SnippetTarget.character ||
          s.target == SnippetTarget.characterNegative,
    );

    _showSnippetTargets({for (final item in bundle.items) item.target});

    final dests = <String>[
      if (hasPos) (zh ? '基础正向' : 'Positive'),
      if (hasNeg) (zh ? '基础反向' : 'Negative'),
      if (hasChar)
        (zh ? '角色 #${resolvedRoleIdx + 1}' : 'Role #${resolvedRoleIdx + 1}'),
    ];
    showStudioFeedback(
      context,
      zh
          ? '已按词块归属加入「${bundle.title}」→ ${dests.join(' + ')}'
          : 'Routed ${bundle.title} → ${dests.join(' + ')}',
      duration: const Duration(milliseconds: 1800),
      haptic: false,
    );
  }

  String _portraitTarget(ActiveStoryIllustrationTask task) {
    final t = widget.controller.strings.t;
    final name = task.loreName.trim().isEmpty
        ? t('未命名人物', 'Unnamed character')
        : task.loreName;
    return t(
      '「$name」立绘 · 《${task.storyTitle}》',
      'Portrait of $name · “${task.storyTitle}”',
    );
  }

  Future<void> _attachResult(
    GeneratedImageResult selected,
    ActiveStoryIllustrationTask? task, {
    BuildContext? preview,
  }) async {
    if (!mounted || _attachingResult) return;
    final c = widget.controller;
    final t = c.strings.t;
    void fail(String message) {
      if (!mounted) return;
      showStudioFeedback(
        preview != null && preview.mounted ? preview : context,
        message,
        haptic: false,
      );
    }

    // A preview can outlive its task. Never redirect a stale portrait button
    // to a different entry or fall back to inserting it into the story.
    if (!identical(task, c.pendingStoryIllustration)) {
      fail(
        t(
          '关联任务已变更，请返回画布重试。',
          'The task changed. Return to the canvas and try again.',
        ),
      );
      return;
    }
    final storyId = task?.storyId ?? c.activeStory.id;
    final title = task?.storyTitle ?? c.activeStory.title;
    final String success;
    _attachingResult = true;
    try {
      if (task != null && task.isPortrait) {
        final portrait = await c.attachLorePortrait(
          storyId: task.storyId,
          entryId: task.loreEntryId,
          bytes: selected.bytes,
        );
        if (portrait == null) {
          fail(
            t(
              '找不到原故事或人物词条，请返回写文检查。',
              'The story or character entry is no longer available.',
            ),
          );
          return;
        }
        if (!mounted) return;
        final target = _portraitTarget(task);
        success = t('已关联$target', 'Attached · $target');
      } else {
        final image = c.attachImageToStory(
          storyId: storyId,
          imagePath: selected.savedPath!,
          caption: 'Seed ${selected.seed}',
          excerpt: task?.excerpt ?? '',
          chapterId: task?.chapterId,
          offset: task?.offset,
          setAsCover: task?.setAsCover ?? false,
        );
        if (image == null) {
          fail(
            t('无法关联插图，请检查故事和图片。', 'Check the story and image, then try again.'),
          );
          return;
        }
        success = t('已将插图关联到《$title》', 'Attached to "$title"');
      }
    } catch (_) {
      fail(
        t(
          '图片保存失败，请检查存储空间后重试。',
          'Could not save the image. Check available storage and try again.',
        ),
      );
      return;
    } finally {
      _attachingResult = false;
    }
    if (!mounted) return;
    if (task != null && identical(task, c.pendingStoryIllustration)) {
      c.clearPendingStoryIllustration();
    }
    if (preview != null &&
        preview.mounted &&
        ModalRoute.isCurrentOf(preview) == true) {
      Navigator.pop(preview);
    }
    showStudioFeedback(
      context,
      success,
      actionLabel: t('返回写文', 'Open Story'),
      onAction: () => c.returnToStoryStudio(storyId: storyId),
    );
  }

  Widget? _attachmentButton(
    GeneratedImageResult? selected,
    ActiveStoryIllustrationTask? task, {
    BuildContext? preview,
  }) {
    final c = widget.controller;
    final t = c.strings.t;
    final portrait = task != null && task.isPortrait;
    if (selected == null ||
        !portrait && (selected.savedPath == null || c.stories.isEmpty)) {
      return null;
    }
    final icon = portrait
        ? Icons.portrait_outlined
        : Icons.auto_stories_outlined;
    final portraitLabel = t('关联立绘', 'Attach portrait');
    void attach() => _attachResult(selected, task, preview: preview);
    if (preview != null) {
      return FilledButton.icon(
        onPressed: attach,
        icon: Icon(icon, size: 15),
        label: Text(portrait ? portraitLabel : t('插回当前故事', 'Attach to Story')),
      );
    }
    return StudioTopPill(
      icon: icon,
      label: portrait
          ? portraitLabel
          : task != null
          ? t('插回故事', 'Attach')
          : null,
      tooltip: portrait
          ? _portraitTarget(task)
          : t('关联为当前故事插图', 'Attach to Story'),
      accent: task != null,
      onTap: attach,
    );
  }

  void _openCanvasZoom(GeneratedImageResult selected, bool zh) {
    final c = widget.controller;
    final task = c.pendingStoryIllustration;
    showDialog<void>(
      context: context,
      useSafeArea: false,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (_) => ImagePreviewFrame(
        child: Builder(
          builder: (ctx) => Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                onSecondaryTapUp: (d) => showGeneratedImageActions(
                  ctx,
                  c,
                  selected,
                  position: d.globalPosition,
                  inZoom: true,
                ),
                onLongPressStart: (d) => showGeneratedImageActions(
                  ctx,
                  c,
                  selected,
                  position: d.globalPosition,
                  inZoom: true,
                ),
                child: InteractiveViewer(
                  minScale: 0.5,
                  maxScale: 6.0,
                  child: Center(
                    child: Image.memory(
                      selected.bytes,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Seed ${selected.seed}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: StudioFonts.monoStyle(
                              size: 13,
                              color: Colors.white,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: c.strings.t('复制图片', 'Copy image'),
                          onPressed: () => copyImageToClipboard(
                            ctx,
                            c,
                            () async => selected.bytes,
                          ),
                          icon: const Icon(
                            Icons.copy_rounded,
                            color: Colors.white,
                          ),
                        ),
                        Builder(
                          builder: (button) => IconButton(
                            tooltip: c.strings.t('图片操作', 'Image actions'),
                            onPressed: () => showGeneratedImageActions(
                              button,
                              c,
                              selected,
                              inZoom: true,
                            ),
                            icon: const Icon(
                              Icons.more_horiz_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: c.strings.t('关闭', 'Close'),
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (task != null && task.isPortrait)
                          Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .72),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _portraitTarget(task),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            spacing: 8,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (task?.isPortrait == true)
                                ?_attachmentButton(
                                  selected,
                                  task,
                                  preview: ctx,
                                ),
                              FilledButton.tonalIcon(
                                onPressed: () {
                                  c.updateConfig(
                                    c.config.copyWith(seed: selected.seed),
                                  );
                                  Navigator.pop(ctx);
                                  showStudioFeedback(
                                    context,
                                    zh
                                        ? '已锁定种子 Seed ${selected.seed}'
                                        : 'Locked Seed ${selected.seed}',
                                  );
                                },
                                icon: const Icon(
                                  Icons.lock_outline_rounded,
                                  size: 15,
                                ),
                                label: Text(zh ? '锁定此种子' : 'Lock Seed'),
                              ),
                              if (task?.isPortrait != true)
                                ?_attachmentButton(
                                  selected,
                                  task,
                                  preview: ctx,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStoryIllustrationBanner(BuildContext context, AppController c) {
    final task = c.pendingStoryIllustration;
    if (task == null) return const SizedBox.shrink();
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: palette.accentSoft,
        border: Border(
          bottom: BorderSide(color: primary.withValues(alpha: 0.35)),
        ),
      ),
      child: Row(
        children: [
          Icon(
            task.isPortrait
                ? Icons.portrait_outlined
                : Icons.auto_stories_rounded,
            size: 15,
            color: primary,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              task.isPortrait
                  ? _portraitTarget(task)
                  : zh
                  ? '正在为故事《${task.storyTitle}》配图${task.setAsCover ? "（封面）" : ""} · 出图后点画布上方「插回故事」即可关联'
                  : 'Illustrating "${task.storyTitle}" · Tap "Attach" after generating',
              maxLines: task.isPortrait ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: primary,
              ),
            ),
          ),
          TextButton(
            onPressed: () => c.returnToStoryStudio(storyId: task.storyId),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(zh ? '返回写文' : 'Back to Story'),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 15),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            onPressed: c.clearPendingStoryIllustration,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final keys = ShortcutBindings(c.workflow.shortcuts);
    final showLibrary = c.showLibraryPane;
    final showInspector = c.showParamsPane;

    return CallbackShortcuts(
      bindings: {
        if (c.destination == AppDestination.studio &&
            c.studioMode == StudioWorkspaceMode.image)
          keys.activator(ShortcutAction.submit): submitShortcut,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalW = constraints.maxWidth;
          final totalH = constraints.maxHeight;
          // A 960px desktop window also has a 72px navigation rail.
          final isDesktopWide =
              totalW >= (DesktopPlatform.isMobile ? 920 : 880);

          if (!isDesktopWide) {
            final zh = c.strings.zh;
            final palette = StudioPalette.of(context);
            final cfg = c.config;
            final isOpus =
                c.subscription?.tier == SubscriptionTier.opus &&
                (c.subscription?.active ?? false);
            final billing = NovelAiImageService.estimateBilling(
              cfg,
              isOpus: isOpus,
              usage: c.subscriptionStale ? null : c.subscription?.usage,
              images: c.studioImages,
              pendingEncodings: c.pendingVibeEncodings,
            );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildStoryIllustrationBanner(context, c),
                Container(
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                  decoration: BoxDecoration(
                    color: palette.panelBg,
                    border: Border(bottom: BorderSide(color: palette.hairline)),
                  ),
                  child: StudioSegment<int>(
                    compact: true,
                    items: [
                      (
                        value: 0,
                        icon: Icons.brush_outlined,
                        label: zh ? '创作台' : 'Studio',
                      ),
                      (
                        value: 1,
                        icon: Icons.widgets_outlined,
                        label: zh ? '词库 · 预设' : 'Library',
                      ),
                      (
                        value: 2,
                        icon: Icons.tune_rounded,
                        label: c.studioImages.items.isNotEmpty
                            ? (zh
                                  ? '参数 (${c.studioImages.items.length})'
                                  : 'Params (${c.studioImages.items.length})')
                            : (zh ? '参数设置' : 'Params'),
                      ),
                    ],
                    selected: _mobileSubTab,
                    onChanged: (v) => setState(() => _mobileSubTab = v),
                  ),
                ),
                Expanded(
                  child: switch (_mobileSubTab) {
                    1 => StudioLibraryPanel(
                      controller: c,
                      onSnippetsApplied: _showSnippetTargets,
                      onNavigateToStudio: () =>
                          setState(() => _mobileSubTab = 0),
                    ),
                    2 => _buildInspector(context),
                    _ => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.all(10),
                            children: [
                              if (MediaQuery.viewInsetsOf(context).bottom <
                                  120) ...[
                                SizedBox(
                                  height: (totalH * 0.34).clamp(190.0, 320.0),
                                  child: _buildCanvasStage(context),
                                ),
                                const SizedBox(height: 10),
                              ],
                              SizedBox(
                                height:
                                    MediaQuery.viewInsetsOf(context).bottom >=
                                        120
                                    ? (totalH * 0.72).clamp(240.0, 480.0)
                                    : (totalH * 0.48).clamp(320.0, 480.0),
                                child: _buildPromptDock(context),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                          decoration: BoxDecoration(
                            color: palette.sidebarBg,
                            border: Border(
                              top: BorderSide(color: palette.hairline),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (c.generationError != null)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .errorContainer,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    c.generationError!,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onErrorContainer,
                                    ),
                                  ),
                                ),
                              StudioGenerateButton(
                                shortcuts: c.workflow.shortcuts,
                                label: c.isClientQueueBatchRunning
                                    ? (zh
                                          ? '免费连出 ${c.batchProgressCurrent}/${c.batchProgressTotal}...'
                                          : 'Queue ${c.batchProgressCurrent}/${c.batchProgressTotal}...')
                                    : (c.isGenerating
                                          ? (zh ? '正在生成...' : 'Generating...')
                                          : (zh ? '立即生图' : 'Generate')),
                                costBadge: _generationBadge(billing, zh),
                                loading: c.isGenerating,
                                onTap: _onGenerate,
                              ),
                              if (c.isClientQueueBatchRunning) ...[
                                const SizedBox(height: 6),
                                OutlinedButton.icon(
                                  onPressed: c.cancelBatchGeneration,
                                  icon: const Icon(
                                    Icons.stop_circle_outlined,
                                    size: 14,
                                  ),
                                  label: Text(
                                    zh
                                        ? '停止剩余队列（保留已出图）'
                                        : 'Stop Remaining Queue',
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  },
                ),
              ],
            );
          }

          final maxLib = (totalW * 0.34).clamp(236.0, 400.0);
          final clampedLib = _libraryWidth.clamp(236.0, maxLib);
          // Keep room for the canvas even with both sidebars fully open.
          const minCanvas = 280.0;
          final handles = showLibrary ? 14.0 : 7.0;
          final maxInspector =
              (totalW - (showLibrary ? clampedLib : 0) - handles - minCanvas)
                  .clamp(_minInspectorWidth, StudioPage.maxInspectorWidth);
          final inspectorWidth = _inspectorWidth.clamp(
            _minInspectorWidth,
            maxInspector,
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildStoryIllustrationBanner(context, c),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 1. Left Docked Creation Library (Snippets / AI / Presets)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      width: showLibrary ? clampedLib : 0,
                      clipBehavior: Clip.hardEdge,
                      decoration: const BoxDecoration(),
                      child: ExcludeFocus(
                        excluding: !showLibrary,
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: clampedLib,
                          maxWidth: clampedLib,
                          child: StudioLibraryPanel(
                            controller: c,
                            onSnippetsApplied: _showSnippetTargets,
                          ),
                        ),
                      ),
                    ),
                    if (showLibrary)
                      ResizableSplitHandle(
                        axis: Axis.vertical,
                        onDragDelta: (dx) {
                          setState(() {
                            _libraryWidth = (_libraryWidth + dx).clamp(
                              236.0,
                              maxLib,
                            );
                          });
                        },
                        onDoubleTap: () => setState(() => _libraryWidth = 282),
                      ),

                    Expanded(child: _buildCanvasStage(context)),

                    if (showInspector)
                      ResizableSplitHandle(
                        axis: Axis.vertical,
                        onDragDelta: (dx) {
                          setState(() {
                            _inspectorWidth = (inspectorWidth - dx).clamp(
                              _minInspectorWidth,
                              maxInspector,
                            );
                          });
                        },
                        onDoubleTap: () => setState(
                          () => _inspectorWidth = _defaultInspectorWidth,
                        ),
                      ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      width: showInspector ? inspectorWidth : 0,
                      clipBehavior: Clip.hardEdge,
                      decoration: const BoxDecoration(),
                      child: OverflowBox(
                        alignment: Alignment.topRight,
                        minWidth: inspectorWidth,
                        maxWidth: inspectorWidth,
                        child: ExcludeFocus(
                          excluding: !showInspector,
                          child: _buildInspector(context, docked: true),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // -------------------------------------------------------------------------
  // PREVIEW CANVAS
  // -------------------------------------------------------------------------

  Widget _buildCanvasStage(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final selected = c.selectedResult;
    final task = c.pendingStoryIllustration;
    final canCompare = c.sessionResults.length >= 2;
    final compactModelLabel =
        MediaQuery.sizeOf(context).width <
        30 * MediaQuery.textScalerOf(context).scale(11);
    final compareIndex = c.selectedResultIndex == 0 ? 1 : 0;
    final comparison = canCompare ? c.sessionResults[compareIndex] : null;
    final submit = ShortcutBindings(c.workflow.shortcuts)
        .label(ShortcutAction.submit, compact: true);
    final isTouchCompact =
        DesktopPlatform.isMobile || MediaQuery.sizeOf(context).width < 760;

    final saveBadgeText = () {
      final localOn = c.archive.autoSave;
      final driveOn = c.drive.isConnected && c.drive.uploadImages;
      if (c.pendingDriveUploads > 0) {
        return zh
            ? '上传 Drive (${c.pendingDriveUploads})'
            : 'Uploading (${c.pendingDriveUploads})';
      }
      if (localOn && driveOn) return zh ? '本地 + Drive' : 'Local + Drive';
      if (driveOn) return 'Google Drive';
      if (localOn) return zh ? '自动存图' : 'Auto-save';
      return zh ? '手动保存' : 'Manual';
    }();

    return Container(
      color: palette.canvasBg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              painter: _DotGridPainter(color: palette.dotColor),
            ),
          ),
          // Main preview image or calm studio empty state
          Positioned.fill(
            top: 42,
            bottom: c.sessionResults.length > 1 ? 62 : 10,
            left: 14,
            right: 14,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              child: selected == null
                  ? Center(
                      key: const ValueKey('empty-stage'),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: palette.panelBg,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: palette.hairline),
                                ),
                                child: Icon(
                                  Icons.auto_awesome_outlined,
                                  size: 22,
                                  color: primary,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                zh ? '创作画布就绪' : 'Studio Canvas Ready',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                isTouchCompact
                                    ? (zh
                                          ? '切换到上方「词库 · 预设」轻点词块即可拼装提示词 · 点击下方「读图导参」可导入任意 NovelAI 原图参数'
                                          : 'Switch to Library above to tap snippets into prompts · Tap Import PNG below to parse NovelAI metadata')
                                    : (zh
                                          ? '点选左侧词块，或拖到右侧「提示词」。拖入原图 PNG 可导入参数。'
                                          : 'Click a snippet or drag it to Prompts on the right. Drop a NovelAI PNG to import its settings.'),
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                alignment: WrapAlignment.center,
                                children: isTouchCompact
                                    ? [
                                        _HintBadge(
                                          icon: Icons.widgets_outlined,
                                          label: zh ? '词库轻点即用' : 'Tap Snippets',
                                        ),
                                        _HintBadge(
                                          icon: Icons.image_search_outlined,
                                          label: zh ? '读图导入参数' : 'Import PNG',
                                        ),
                                        _HintBadge(
                                          icon: Icons.zoom_in_rounded,
                                          label: zh ? '点击画布放大' : 'Tap to Zoom',
                                        ),
                                      ]
                                    : [
                                        _HintBadge(
                                          icon: Icons.widgets_outlined,
                                          label: zh
                                              ? '左侧词块单击即用'
                                              : '1-Click Snippets',
                                        ),
                                        _HintBadge(
                                          icon: Icons.file_download_outlined,
                                          label: zh ? '拖入 PNG 导参' : 'Drop PNG',
                                        ),
                                        _HintBadge(
                                          icon: Icons.keyboard_return_rounded,
                                          label: zh
                                              ? '$submit 立即生图'
                                              : '$submit Generate',
                                        ),
                                      ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : (_compareMode && canCompare)
                  ? ClipRRect(
                      key: const ValueKey('compare-stage'),
                      borderRadius: BorderRadius.circular(10),
                      child: SplitImageCompare(
                        leftBytes: selected.bytes,
                        rightBytes: comparison!.bytes,
                        onImageMenu: (left, point) => showGeneratedImageActions(
                          context,
                          c,
                          left ? selected : comparison,
                          position: point,
                        ),
                        leftLabel: 'Seed ${selected.seed}',
                        rightLabel: 'Seed ${comparison.seed}',
                      ),
                    )
                  : GestureDetector(
                      onSecondaryTapUp: (d) => showGeneratedImageActions(
                        context,
                        c,
                        selected,
                        position: d.globalPosition,
                      ),
                      onLongPressStart: (d) => showGeneratedImageActions(
                        context,
                        c,
                        selected,
                        position: d.globalPosition,
                      ),
                      onTap: DesktopPlatform.isMobile
                          ? () => _openCanvasZoom(selected, zh)
                          : null,
                      onDoubleTap: DesktopPlatform.isMobile
                          ? null
                          : () => _openCanvasZoom(selected, zh),
                      child: InteractiveViewer(
                        key: ValueKey(
                          'img-${selected.seed}-${selected.createdAt.millisecondsSinceEpoch}',
                        ),
                        minScale: 0.4,
                        maxScale: 5.0,
                        child: Center(
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  blurRadius: 24,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Image.memory(
                              selected.bytes,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ),

          // Floating Top Status & Image Actions Bar
          Positioned(
            top: 8,
            left: 12,
            right: 12,
            child: LayoutBuilder(
              builder: (ctx, barBox) {
                final statusPill = Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  decoration: BoxDecoration(
                    color: palette.panelBg.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        compactModelLabel
                            ? c.config.model.shortLabel
                            : c.config.model.label.replaceFirst(
                                'NovelAI Diffusion ',
                                '',
                              ),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Container(
                          width: 1,
                          height: 11,
                          color: palette.hairline,
                        ),
                      ),
                      Text(
                        '${c.config.width}×${c.config.height}',
                        style: StudioFonts.monoStyle(
                          size: 10.5,
                          color: palette.mutedText,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Container(
                          width: 1,
                          height: 11,
                          color: palette.hairline,
                        ),
                      ),
                      Icon(
                        c.archive.autoSave ||
                                (c.drive.isConnected && c.drive.uploadImages)
                            ? Icons.cloud_done_outlined
                            : Icons.pause_circle_outline_rounded,
                        size: 12,
                        color: c.archive.autoSave ? primary : palette.mutedText,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        saveBadgeText,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                  ),
                );

                final canvasButton = StudioTopPill(
                  icon: Icons.draw_outlined,
                  label: selected == null ? c.strings.t('画布', 'Canvas') : null,
                  tooltip: selected == null
                      ? c.strings.t('新建画布', 'New canvas')
                      : c.strings.t('在画布中编辑', 'Edit on canvas'),
                  onTap: () =>
                      showCanvasEditor(context, c, bytes: selected?.bytes),
                );
                final toolButton = StudioTopPill(
                  icon: Icons.auto_fix_high_outlined,
                  label: selected == null
                      ? c.strings.t('图片工具', 'Image tools')
                      : null,
                  tooltip: selected == null
                      ? c.strings.t('打开本地图片', 'Open local image')
                      : c.strings.t('图片工具', 'Image tools'),
                  onTap: () => showStudioImageTools(
                    context,
                    c,
                    readBytes: selected == null
                        ? null
                        : () async => selected.bytes,
                  ),
                );
                final actionsPill = selected == null
                    ? null
                    : Container(
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: palette.panelBg.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: palette.hairline),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (task?.isPortrait == true)
                              ?_attachmentButton(selected, task),
                            Tooltip(
                              message: c.strings.t('点击复制 Seed', 'Copy Seed'),
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  onTap: () {
                                    Clipboard.setData(
                                      ClipboardData(text: '${selected.seed}'),
                                    );
                                    showStudioFeedback(
                                      context,
                                      c.strings.t(
                                        '已复制 Seed ${selected.seed}',
                                        'Copied Seed ${selected.seed}',
                                      ),
                                    );
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    child: Text(
                                      'Seed ${selected.seed}',
                                      style: StudioFonts.monoStyle(
                                        size: 10.5,
                                        color: palette.mutedText,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            StudioTopPill(
                              icon: Icons.copy_rounded,
                              tooltip: c.strings.t('复制图片', 'Copy image'),
                              onTap: () => copyImageToClipboard(
                                context,
                                c,
                                () async => selected.bytes,
                              ),
                            ),
                            canvasButton,
                            toolButton,
                            Builder(
                              builder: (button) => StudioTopPill(
                                icon: Icons.more_horiz_rounded,
                                tooltip: c.strings.t('图片操作', 'Image actions'),
                                onTap: () => showGeneratedImageActions(
                                  button,
                                  c,
                                  selected,
                                ),
                              ),
                            ),
                            StudioTopPill(
                              icon: Icons.lock_outline_rounded,
                              label: barBox.maxWidth < 400
                                  ? null
                                  : (zh ? '锁种子' : 'Lock'),
                              tooltip: zh ? '锁种子' : 'Lock seed',
                              onTap: () {
                                c.updateConfig(
                                  c.config.copyWith(seed: selected.seed),
                                );
                                showStudioFeedback(
                                  context,
                                  zh
                                      ? '已锁定种子 Seed ${selected.seed}'
                                      : 'Locked Seed ${selected.seed}',
                                );
                              },
                            ),
                            if (task?.isPortrait != true)
                              ?_attachmentButton(selected, task),
                            if (selected.savedPath != null &&
                                !DesktopPlatform.isMobile)
                              StudioTopPill(
                                icon: Icons.folder_open_rounded,
                                tooltip: zh ? '在访达/资源管理器中定位' : 'Reveal file',
                                onTap: () => PlatformOpener.revealFile(
                                  selected.savedPath!,
                                ),
                              ),
                            StudioTopPill(
                              icon: Icons.zoom_in_rounded,
                              tooltip: zh ? '全屏放大' : 'Zoom',
                              onTap: () => _openCanvasZoom(selected, zh),
                            ),
                            if (canCompare)
                              StudioTopPill(
                                icon: Icons.compare_rounded,
                                label: barBox.maxWidth < 400
                                    ? null
                                    : (zh ? '对比' : 'Compare'),
                                tooltip: zh ? '对比' : 'Compare',
                                active: _compareMode,
                                onTap: () => setState(
                                  () => _compareMode = !_compareMode,
                                ),
                              ),
                          ],
                        ),
                      );

                if (actionsPill == null) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          canvasButton,
                          toolButton,
                          const SizedBox(width: 6),
                          statusPill,
                        ],
                      ),
                    ),
                  );
                }

                if (barBox.maxWidth < 560) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        actionsPill,
                        const SizedBox(width: 6),
                        statusPill,
                      ],
                    ),
                  );
                }

                return Row(
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: statusPill,
                      ),
                    ),
                    const SizedBox(width: 6),
                    actionsPill,
                  ],
                );
              },
            ),
          ),

          // Compact Bottom Filmstrip when multiple results exist
          if (c.sessionResults.length > 1)
            Positioned(
              left: 12,
              right: 12,
              bottom: 8,
              child: Center(
                child: Container(
                  height: 50,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: palette.panelBg.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    scrollDirection: Axis.horizontal,
                    itemCount: c.sessionResults.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 5),
                    itemBuilder: (context, idx) {
                      final item = c.sessionResults[idx];
                      final active = idx == c.selectedResultIndex;
                      return MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () => c.selectSessionResult(idx),
                          onSecondaryTapUp: (d) => showGeneratedImageActions(
                            context,
                            c,
                            item,
                            position: d.globalPosition,
                          ),
                          onLongPressStart: (d) => showGeneratedImageActions(
                            context,
                            c,
                            item,
                            position: d.globalPosition,
                          ),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 130),
                            width: 42,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: active ? primary : palette.hairline,
                                width: active ? 1.8 : 1,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Image.memory(
                              item.bytes,
                              fit: BoxFit.cover,
                              cacheWidth: 160,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // PROMPT & MULTI-CHARACTER EDITOR
  // -------------------------------------------------------------------------

  Widget _activeRoleBadge(AppController c, {required bool docked}) {
    final index = c.activeCharacterIndex;
    final count = c.config.characters.length;
    final color = CharacterStage2D
        .tokenColors[index % CharacterStage2D.tokenColors.length];
    final name = c.config.characters[index].name.trim();
    final number = '#${index + 1}';
    final label = name.isEmpty ? number : name;
    final target = c.strings.t('目标: $label', 'Target: $label');
    final canCycle = docked && count > 1;
    final tip = canCycle
        ? c.strings.t('$target（点击切换下一角色）', '$target (tap to cycle)')
        : target;
    return Tooltip(
      message: tip,
      child: MouseRegion(
        cursor: (!docked || canCycle)
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!docked) {
              setState(() => _compactTab = _PromptSection.characters);
            } else if (canCycle) {
              c.selectActiveCharacter((index + 1) % count);
              if (_collapsed.contains(_PromptSection.characters)) {
                setState(() => _collapsed.remove(_PromptSection.characters));
              }
              _revealSection(_PromptSection.characters, activeRole: true);
            }
            // In docked mode with 1 role, absorb tap so header does not fold.
          },
          child: Container(
            height: 22,
            constraints: const BoxConstraints(maxWidth: 100),
            padding: const EdgeInsets.symmetric(horizontal: 7),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: color.withValues(alpha: 0.55)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.circle, color: color, size: 6),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    target,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: color,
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

  String _sectionLabel(_PromptSection section) {
    final t = widget.controller.strings.t;
    return switch (section) {
      _PromptSection.positive => t('正向提示词', 'Positive'),
      _PromptSection.negative => t('负面词', 'Negative'),
      _PromptSection.characters => t('多角色', 'Characters'),
    };
  }

  Widget _buildPromptDock(BuildContext context, {bool docked = false}) {
    final palette = StudioPalette.of(context);
    return Material(
      color: palette.panelBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: docked ? 42 : 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: palette.sidebarBg,
              border: Border(bottom: BorderSide(color: palette.hairline)),
            ),
            child: LayoutBuilder(
              builder: (context, box) =>
                  _promptToolbar(context, box.maxWidth, docked),
            ),
          ),
          Expanded(
            child: docked
                ? SingleChildScrollView(
                    key: _promptViewport,
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final section in _PromptSection.values)
                          _stackedSection(context, section),
                      ],
                    ),
                  )
                : _promptDropZone(
                    SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                      child: _promptEditor(context, _compactTab, docked: false),
                    ),
                  ),
          ),
          if (docked) _buildParamsSummaryStrip(context),
        ],
      ),
    );
  }

  Widget _buildParamsSummaryStrip(BuildContext context) {
    final c = widget.controller;
    final cfg = c.config;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final stepsText = cfg.isV5Medium ? '14' : '${cfg.steps}';
    final parts = <String>[
      cfg.model.shortLabel,
      '${cfg.width}×${cfg.height}',
      '$stepsText${zh ? '步' : 's'} / CFG ${cfg.scale.toStringAsFixed(1)}',
      if (cfg.nSamples > 1) '×${cfg.nSamples}',
      if (cfg.seed != null) '#${cfg.seed}',
    ];
    return Material(
      color: palette.sidebarBg,
      child: InkWell(
        key: const ValueKey('studio-params-summary-strip'),
        onTap: () => c.openStudioInspector(StudioInspectorTab.parameters),
        hoverColor: palette.hoverBg,
        splashFactory: NoSplash.splashFactory,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: palette.hairline)),
          ),
          child: Row(
            children: [
              Icon(Icons.tune_rounded, size: 12.5, color: palette.mutedText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  parts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: StudioFonts.monoStyle(
                    size: 10.5,
                    color: palette.mutedText,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                zh ? '调参' : 'Tune',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: primary,
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 14, color: primary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _promptToolbar(BuildContext context, double width, bool docked) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final space = width / MediaQuery.textScalerOf(context).scale(1);
    final importLabel = zh ? '读图导参' : 'Import PNG';
    final saveLabel = zh ? '存为预设' : 'Save Preset';
    final shortImport = docked && space < (zh ? 375 : 445);
    final shortSave = docked && space < (zh ? 330 : 395);
    final shortClear = docked ? space < (zh ? 290 : 340) : width < 360;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (docked || _compactTab != _PromptSection.negative) ...[
          StudioSegment<bool>(
            compact: true,
            items: [
              (value: true, label: zh ? '积木' : 'Blocks', icon: null),
              (value: false, label: zh ? '文本' : 'Raw', icon: null),
            ],
            selected: c.useBlocksMode,
            onChanged: c.setUseBlocksMode,
          ),
          const SizedBox(width: 6),
        ],
        StudioTopPill(
          icon: Icons.image_search_outlined,
          label: shortImport ? null : importLabel,
          tooltip: shortImport ? importLabel : null,
          onTap: _importFromPng,
        ),
        const SizedBox(width: 4),
        StudioTopPill(
          icon: Icons.bookmark_add_outlined,
          label: shortSave ? null : saveLabel,
          tooltip: shortSave ? saveLabel : null,
          onTap: _saveAsPresetDialog,
        ),
      ],
    );
    return Row(
      children: [
        Expanded(
          child: docked
              ? SingleChildScrollView(
                  primary: false,
                  scrollDirection: Axis.horizontal,
                  child: actions,
                )
              : _compactPromptTabs(actions),
        ),
        const SizedBox(width: 4),
        StudioTopPill(
          icon: Icons.delete_sweep_outlined,
          label: shortClear ? null : (zh ? '清空' : 'Clear'),
          tooltip: zh ? '清空提示词' : 'Clear prompts',
          onTap: () => showClearPromptsDialog(context, c),
        ),
      ],
    );
  }

  Widget _compactPromptTabs(Widget actions) {
    final c = widget.controller;
    final roles = c.config.characters.length;
    return LayoutBuilder(
      builder: (_, space) => SingleChildScrollView(
        primary: false,
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: space.maxWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final section in _PromptSection.values) ...[
                    if (section != _PromptSection.positive)
                      const SizedBox(width: 4),
                    _DockTabButton(
                      key: ValueKey('studio-${section.name}-tab'),
                      label: _sectionLabel(section),
                      badge: switch (section) {
                        _PromptSection.positive =>
                          '${PromptTools.lintPrompt(c.config.prompt).tags}',
                        _PromptSection.characters when roles > 0 => '$roles',
                        _ => null,
                      },
                      dot:
                          section == _PromptSection.negative &&
                          !c.config.isV5Medium &&
                          c.config.negativePrompt.trim().isNotEmpty,
                      selected: _compactTab == section,
                      onTap: () => setState(() => _compactTab = section),
                      onDropSnippet: _acceptSmartDrop,
                    ),
                  ],
                  if (roles > 0) ...[
                    const SizedBox(width: 6),
                    _activeRoleBadge(c, docked: false),
                  ],
                  const SizedBox(width: 8),
                ],
              ),
              actions,
            ],
          ),
        ),
      ),
    );
  }

  Widget _promptDropZone(Widget child, {Key? key}) {
    return DragTarget<DraggedSnippetBundle>(
      key: key,
      onAcceptWithDetails: (d) => _acceptSmartDrop(d.data),
      builder: (context, candidates, _) => Container(
        color: StudioPalette.of(context).accentSoft
            .withValues(alpha: candidates.isEmpty ? 0 : 0.15),
        foregroundDecoration: BoxDecoration(
          border: candidates.isEmpty
              ? null
              : Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 1.5,
                ),
        ),
        child: child,
      ),
    );
  }

  Widget _stackedSection(BuildContext context, _PromptSection section) {
    final c = widget.controller;
    final cfg = c.config;
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final expanded = !_collapsed.contains(section);
    final characters = section == _PromptSection.characters;
    final paused = section == _PromptSection.negative && cfg.isV5Medium;
    final count = switch (section) {
      _PromptSection.positive => PromptSyntaxBar.counts(
        PromptTools.lintPrompt(cfg.prompt),
        c.strings.zh,
      ),
      _PromptSection.negative =>
        paused
            ? c.strings.t('已暂停', 'Paused')
            : PromptSyntaxBar.counts(
                PromptTools.lintPrompt(cfg.negativePrompt),
                c.strings.zh,
              ),
      _PromptSection.characters =>
        '${cfg.characters.length}/${cfg.model.maxCharacters}',
    };
    final icon = switch (section) {
      _PromptSection.positive => Icons.add_circle_outline_rounded,
      _PromptSection.negative => Icons.remove_circle_outline_rounded,
      _PromptSection.characters => Icons.groups_outlined,
    };

    return _promptDropZone(
      key: _sectionKeys[section],
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: palette.sidebarBg,
            child: Semantics(
              button: true,
              expanded: expanded,
              child: InkWell(
                key: ValueKey('studio-${section.name}-section'),
                onTap: () => _toggleSection(section),
                hoverColor: palette.hoverBg,
                splashFactory: NoSplash.splashFactory,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 16,
                        color: expanded
                            ? theme.colorScheme.primary
                            : palette.mutedText,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                _sectionLabel(section),
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              flex: characters ? 1 : 2,
                              child: Text(
                                count,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: palette.mutedText,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (characters && cfg.characters.isNotEmpty) ...[
                        _activeRoleBadge(c, docked: true),
                        const SizedBox(width: 6),
                      ],
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.chevron_right_rounded,
                        size: 18,
                        color: palette.mutedText,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Visibility(
            visible: expanded,
            maintainState: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 12),
              child: _promptEditor(context, section, docked: true),
            ),
          ),
          Divider(height: 1, color: palette.hairline),
        ],
      ),
    );
  }

  Widget _promptEditor(
    BuildContext context,
    _PromptSection section, {
    required bool docked,
  }) {
    final c = widget.controller;
    final zh = c.strings.zh;
    if (section == _PromptSection.characters) {
      return CharacterPromptsPanel(
        controller: c,
        embedded: docked,
        roleAnchor: docked
            ? (i) => _roleKeys.putIfAbsent(i, () => GlobalKey())
            : null,
      );
    }
    final positive = section == _PromptSection.positive;
    if (!positive && c.config.isV5Medium) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(docked ? 4 : 16),
          child: Text(
            c.mediumNegativeNotice,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    final ctrl = positive ? _rawPromptCtrl : _negPromptCtrl;
    void update(String value) => c.updateConfig(
      positive
          ? c.config.copyWith(prompt: value)
          : c.config.copyWith(negativePrompt: value),
      syncBlocksFromRaw: positive,
    );

    final textEditor = Column(
      key: ValueKey(section),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PromptTagField(
          app: c,
          controller: ctrl,
          minLines: docked ? (positive ? 3 : 2) : 4,
          maxLines: docked ? 12 : (positive ? 9 : 8),
          style: StudioFonts.monoStyle(
            size: 12,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          decoration: InputDecoration(
            hintText: positive
                ? (zh
                      ? '输入英文标签或 V5 自然语言描述，或直接点击/拖入左侧词块...'
                      : 'Enter tags or a description, or insert snippets from the library…')
                : (zh
                      ? '输入想排除的元素，或从词库拖入负面词…'
                      : 'Enter undesired tags or drop negative snippets here…'),
          ),
          onChanged: update,
        ),
        const SizedBox(height: 8),
        PromptSyntaxBar(
          controller: ctrl,
          zh: zh,
          onChanged: update,
          showCounts: !docked,
        ),
      ],
    );
    if (!positive) return textEditor;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      child: c.useBlocksMode
          ? PromptBlocksEditor(
              key: const ValueKey('dock-blocks'),
              controller: c,
            )
          : textEditor,
    );
  }

  // -------------------------------------------------------------------------
  // INSPECTOR WITH SHARED GENERATE ACTIONS
  // -------------------------------------------------------------------------

  void _applyDimensionField({required bool isWidth, required String raw}) {
    final c = widget.controller;
    final cfg = c.config;
    final n = int.tryParse(raw.trim());
    if (n == null || n < 64 || n > 2048) {
      if (isWidth) {
        _widthCtrl.text = '${cfg.width}';
      } else {
        _heightCtrl.text = '${cfg.height}';
      }
      return;
    }
    final snapped = (n ~/ 64) * 64;
    if (isWidth) {
      if (snapped != cfg.width) c.updateConfig(cfg.copyWith(width: snapped));
      _widthCtrl.text = '$snapped';
    } else {
      if (snapped != cfg.height) c.updateConfig(cfg.copyWith(height: snapped));
      _heightCtrl.text = '$snapped';
    }
  }

  String _generationBadge(GenerationBillingEstimate billing, bool zh) {
    final c = widget.controller;
    if (billing.kind == GenerationBillingKind.opusQuotaFree &&
        (c.subscriptionStale || c.subscription?.usage == null)) {
      return zh ? 'V5 额度未知' : 'V5 quota unknown';
    }
    return billing.badge(zh);
  }

  Widget _buildInspector(BuildContext context, {bool docked = false}) {
    final c = widget.controller;
    final cfg = c.config;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final isOpus =
        c.subscription?.tier == SubscriptionTier.opus &&
        (c.subscription?.active ?? false);
    final billing = NovelAiImageService.estimateBilling(
      cfg,
      isOpus: isOpus,
      usage: c.subscriptionStale ? null : c.subscription?.usage,
      images: c.studioImages,
      pendingEncodings: c.pendingVibeEncodings,
    );

    // Preserve the open block editor and both scroll positions while switching.
    Widget expandedEditor({required Widget parameters}) {
      return Expanded(
        child: docked
            ? IndexedStack(
                sizing: StackFit.expand,
                index: c.studioInspectorTab.index,
                children: [_buildPromptDock(context, docked: true), parameters],
              )
            : parameters,
      );
    }

    return Material(
      color: palette.panelBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (docked)
            _InspectorTabs(
              zh: zh,
              selected: c.studioInspectorTab,
              onChanged: c.openStudioInspector,
              onDropSnippet: _acceptSmartDrop,
            ),
          expandedEditor(
            parameters: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!docked) ...[
                    Text(
                      zh ? '生图参数' : 'PARAMETERS',
                      style: textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  DropdownButtonFormField<NaiModel>(
                    initialValue: cfg.model,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: zh ? '模型' : 'Model'),
                    items: NaiModel.values.map((m) {
                      final isQuota =
                          m.opusFreePolicy == OpusFreePolicy.rechargingQuota;
                      return DropdownMenuItem(
                        value: m,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                m.label,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            if (isOpus) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: isQuota
                                      ? const Color(0x22F59E0B)
                                      : const Color(0x2256C9A8),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  isQuota
                                      ? (zh ? '免费额度' : 'Quota')
                                      : (zh ? '无限免费' : 'Unlimited'),
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w600,
                                    color: isQuota
                                        ? const Color(0xFFF59E0B)
                                        : const Color(0xFF56C9A8),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }).toList(),
                    onChanged: (v) {
                      if (v != null) c.updateConfig(cfg.copyWith(model: v));
                    },
                  ),
                  if (cfg.characters.length > cfg.model.maxCharacters)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        c.characterLimitNotice,
                        style: textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (cfg.model == NaiModel.v5Full) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 6,
                      runSpacing: 2,
                      children: [
                        Text(
                          zh ? 'V5 精细度 (Effort)' : 'V5 Effort',
                          style: textTheme.labelSmall,
                        ),
                        Text(
                          cfg.isV5Medium
                              ? (zh ? '14 步 · 省 ~42% 额度' : '14 steps · -42%')
                              : (zh ? '完整推理 · 自由步数' : 'Full · Custom steps'),
                          style: textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: cfg.isV5Medium
                                ? const Color(0xFFF59E0B)
                                : palette.mutedText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    StudioSegment<V5Effort>(
                      compact: true,
                      items: const [
                        (value: V5Effort.high, label: 'High', icon: null),
                        (value: V5Effort.medium, label: 'Medium', icon: null),
                      ],
                      selected: cfg.v5Effort,
                      onChanged: (v) =>
                          c.updateConfig(cfg.copyWith(v5Effort: v)),
                    ),
                  ],
                  const SizedBox(height: 8),
                  StudioImagesPanel(controller: c),
                  const SizedBox(height: 12),
                  Text(
                    zh ? '画幅尺寸' : 'Aspect Ratio',
                    style: textTheme.labelSmall,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: kResolutionPresets.map((preset) {
                      final active =
                          cfg.width == preset.width &&
                          cfg.height == preset.height;
                      return AspectRatioTile(
                        label: zh ? preset.labelZh : preset.labelEn,
                        width: preset.width,
                        height: preset.height,
                        selected: active,
                        onTap: () => c.updateConfig(
                          cfg.copyWith(
                            width: preset.width,
                            height: preset.height,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _widthCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          style: StudioFonts.monoStyle(
                            size: 11.5,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          decoration: InputDecoration(
                            labelText: zh ? '宽' : 'W',
                          ),
                          onSubmitted: (v) =>
                              _applyDimensionField(isWidth: true, raw: v),
                          onTapOutside: (_) => _applyDimensionField(
                            isWidth: true,
                            raw: _widthCtrl.text,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: zh ? '交换宽高' : 'Swap',
                        icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                        onPressed: () => c.updateConfig(
                          cfg.copyWith(width: cfg.height, height: cfg.width),
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _heightCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          style: StudioFonts.monoStyle(
                            size: 11.5,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          decoration: InputDecoration(
                            labelText: zh ? '高' : 'H',
                          ),
                          onSubmitted: (v) =>
                              _applyDimensionField(isWidth: false, raw: v),
                          onTapOutside: (_) => _applyDimensionField(
                            isWidth: false,
                            raw: _heightCtrl.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(height: 1, color: palette.hairline),
                  const SizedBox(height: 10),
                  if (cfg.isV5Medium) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 7,
                      ),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: const Color(0x18F59E0B),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0x55F59E0B)),
                      ),
                      child: Text(
                        zh
                            ? '固定 14 步和 Euler Ancestral 采样器。负面词、负面预设和 CFG 重缩放将在切回 High 后恢复。'
                            : 'Fixed at 14 steps with Euler Ancestral. Switch to High to restore negative prompts, presets and CFG rescale.',
                        style: textTheme.labelSmall?.copyWith(
                          fontSize: 10.5,
                          height: 1.35,
                          color: const Color(0xFFF59E0B),
                        ),
                      ),
                    ),
                    StudioParamSlider(
                      label: zh ? '引导系数 (CFG)' : 'Prompt Guidance',
                      valueText: cfg.scale.toStringAsFixed(1),
                      value: cfg.scale,
                      min: 1.0,
                      max: 10.0,
                      divisions: 90,
                      onChanged: (v) => c.updateConfig(cfg.copyWith(scale: v)),
                    ),
                  ] else ...[
                    StudioParamSlider(
                      label: zh ? '步数 (Steps)' : 'Steps',
                      valueText: '${cfg.steps}',
                      value: cfg.steps.toDouble(),
                      min: 10,
                      max: 50,
                      divisions: 40,
                      onChanged: (v) =>
                          c.updateConfig(cfg.copyWith(steps: v.round())),
                    ),
                    StudioParamSlider(
                      label: zh ? '引导系数 (CFG)' : 'Prompt Guidance',
                      valueText: cfg.scale.toStringAsFixed(1),
                      value: cfg.scale,
                      min: 1.0,
                      max: 10.0,
                      divisions: 90,
                      onChanged: (v) => c.updateConfig(cfg.copyWith(scale: v)),
                    ),
                    StudioParamSlider(
                      label: zh ? 'CFG 重缩放' : 'CFG Rescale',
                      valueText: cfg.cfgRescale.toStringAsFixed(2),
                      value: cfg.cfgRescale,
                      min: 0.0,
                      max: 1.0,
                      divisions: 20,
                      onChanged: (v) =>
                          c.updateConfig(cfg.copyWith(cfgRescale: v)),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<NaiSampler>(
                      initialValue: cfg.sampler,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: zh ? '采样器' : 'Sampler',
                      ),
                      items: NaiSampler.values
                          .map(
                            (s) => DropdownMenuItem(
                              value: s,
                              child: Text(
                                s.label,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) c.updateConfig(cfg.copyWith(sampler: v));
                      },
                    ),
                  ],
                  const SizedBox(height: 8),
                  DropdownButtonFormField<NaiNoiseSchedule>(
                    initialValue: cfg.noiseSchedule,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: zh ? '噪声调度' : 'Noise Schedule',
                    ),
                    items: NaiNoiseSchedule.values
                        .map(
                          (s) => DropdownMenuItem(
                            value: s,
                            child: Text(
                              s.label,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        c.updateConfig(cfg.copyWith(noiseSchedule: v));
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  Text(zh ? '单批张数' : 'Batch Size', style: textTheme.labelSmall),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      for (final n in const [1, 2, 3, 4])
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: n < 4 ? 4 : 0),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () =>
                                    c.updateConfig(cfg.copyWith(nSamples: n)),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 110),
                                  height: 27,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: cfg.nSamples == n
                                        ? palette.accentSoft
                                        : palette.inputBg,
                                    borderRadius: BorderRadius.circular(7),
                                    border: Border.all(
                                      color: cfg.nSamples == n
                                          ? Theme.of(context)
                                                .colorScheme
                                                .primary
                                          : palette.hairline,
                                    ),
                                  ),
                                  child: Text(
                                    '$n',
                                    style: StudioFonts.monoStyle(
                                      size: 11.5,
                                      weight: cfg.nSamples == n
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: cfg.nSamples == n
                                          ? Theme.of(context)
                                                .colorScheme
                                                .primary
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (cfg.nSamples > 1 && c.studioImages.active.isEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          zh ? '批量方式' : 'Batch Mode',
                          style: textTheme.labelSmall,
                        ),
                        const Spacer(),
                        Text(
                          billing.usesClientQueueBatch
                              ? (zh ? 'Opus 免费连出生效' : 'Free queue active')
                              : (zh ? '自动原生并发' : 'Auto native'),
                          style: textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: billing.usesClientQueueBatch
                                ? const Color(0xFF56C9A8)
                                : palette.mutedText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    StudioSegment<BatchGenerationMode>(
                      compact: true,
                      items: [
                        (
                          value: BatchGenerationMode.clientFreeFirst,
                          label: zh ? '免费连出 (自动)' : 'Free Queue',
                          icon: null,
                        ),
                        (
                          value: BatchGenerationMode.native,
                          label: zh ? '原生批量' : 'Native',
                          icon: null,
                        ),
                      ],
                      selected: cfg.batchMode,
                      onChanged: (v) =>
                          c.updateConfig(cfg.copyWith(batchMode: v)),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _seedCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          style: StudioFonts.monoStyle(
                            size: 11.5,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          decoration: InputDecoration(
                            labelText: zh ? '种子 (空=随机)' : 'Seed (random)',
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
                        onPressed: () {
                          c.updateConfig(cfg.copyWith(clearSeed: true));
                          showStudioFeedback(
                            context,
                            zh ? '已切换为随机种子' : 'Randomized seed',
                          );
                        },
                        icon: const Icon(Icons.shuffle_rounded, size: 16),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(height: 1, color: palette.hairline),
                  const SizedBox(height: 4),
                  StudioSwitchRow(
                    label: zh
                        ? '追加官方质量词 (Add Quality Tags)'
                        : 'Add Quality Tags',
                    subtitle: cfg.model.isV5 && cfg.qualityToggle
                        ? cfg.qualitySuffix
                        : (zh
                              ? '自动附加模型对应的质量词'
                              : 'Adds quality tags for this model'),
                    value: cfg.qualityToggle,
                    onChanged: (v) =>
                        c.updateConfig(cfg.copyWith(qualityToggle: v)),
                  ),
                  if (cfg.model.isV5) ...[
                    if (cfg.qualityToggle)
                      StudioSegment<V5Quality>(
                        compact: true,
                        items: [
                          (
                            value: V5Quality.light,
                            label: zh ? '轻量' : 'Light',
                            icon: null,
                          ),
                          (
                            value: V5Quality.standard,
                            label: zh ? '标准' : 'Standard',
                            icon: null,
                          ),
                        ],
                        selected: cfg.v5Quality,
                        onChanged: (v) =>
                            c.updateConfig(cfg.copyWith(v5Quality: v)),
                      ),
                    StudioSwitchRow(
                      label: zh ? '透明背景' : 'Transparent background',
                      subtitle: zh
                          ? '生成时添加 transparent background'
                          : 'Adds the transparent background tag',
                      value: cfg.transparentBackground,
                      onChanged: (v) => c.updateConfig(
                        cfg.copyWith(transparentBackground: v),
                      ),
                    ),
                  ],
                  if (!cfg.isV5Medium) ...[
                    const SizedBox(height: 6),
                    Text(
                      zh ? '自动负面预设 (UC Preset)' : 'Undesired Content Preset',
                      style: textTheme.labelSmall,
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      children: [
                        for (final item in [
                          (0, zh ? '重度' : 'Heavy', Icons.shield_outlined),
                          (1, zh ? '轻度' : 'Light', Icons.tune_rounded),
                          (
                            2,
                            zh ? '人物' : 'Human',
                            Icons.person_outline_rounded,
                          ),
                          if (cfg.model.isV5)
                            (4, zh ? '兽人' : 'Furry', Icons.pets_outlined),
                          (3, zh ? '关闭' : 'None', Icons.block_rounded),
                        ])
                          StudioTopPill(
                            icon: item.$3,
                            label: item.$2,
                            active: cfg.effectiveUcPreset == item.$1,
                            accent: cfg.effectiveUcPreset == item.$1,
                            onTap: () =>
                                c.updateConfig(cfg.copyWith(ucPreset: item.$1)),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 4),
                  if (cfg.model.isV4Family)
                    StudioSwitchRow(
                      label: zh ? 'Variety+ 多样性' : 'Variety+',
                      value: cfg.varietyPlus,
                      onChanged: (v) =>
                          c.updateConfig(cfg.copyWith(varietyPlus: v)),
                    )
                  else ...[
                    StudioSwitchRow(
                      label: 'SMEA',
                      value: cfg.smea,
                      onChanged: (v) => c.updateConfig(cfg.copyWith(smea: v)),
                    ),
                    if (cfg.smea)
                      StudioSwitchRow(
                        label: 'SMEA DYN',
                        value: cfg.smeaDyn,
                        onChanged: (v) =>
                            c.updateConfig(cfg.copyWith(smeaDyn: v)),
                      ),
                  ],
                ],
              ),
            ),
          ),

          // Sticky Pinned Bottom Action Footer
          Container(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
            decoration: BoxDecoration(
              color: palette.sidebarBg,
              border: Border(top: BorderSide(color: palette.hairline)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (c.generationError != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      c.generationError!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Icon(
                        switch (billing.kind) {
                          GenerationBillingKind.opusUnlimitedFree =>
                            Icons.all_inclusive_rounded,
                          GenerationBillingKind.opusQuotaFree =>
                            Icons.battery_charging_full_rounded,
                          GenerationBillingKind.paidAnlas =>
                            Icons.toll_outlined,
                        },
                        size: 13,
                        color: switch (billing.kind) {
                          GenerationBillingKind.opusUnlimitedFree =>
                            const Color(0xFF56C9A8),
                          GenerationBillingKind.opusQuotaFree => const Color(
                            0xFFF59E0B,
                          ),
                          GenerationBillingKind.paidAnlas => palette.mutedText,
                        },
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          billing.note(zh),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall?.copyWith(
                            fontSize: 10.5,
                            height: 1.3,
                            color: switch (billing.kind) {
                              GenerationBillingKind.opusUnlimitedFree =>
                                const Color(0xFF56C9A8),
                              GenerationBillingKind.opusQuotaFree =>
                                const Color(0xFFF59E0B),
                              GenerationBillingKind.paidAnlas =>
                                palette.mutedText,
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                StudioGenerateButton(
                  shortcuts: c.workflow.shortcuts,
                  label: c.isClientQueueBatchRunning
                      ? (zh
                            ? '免费连出 ${c.batchProgressCurrent}/${c.batchProgressTotal}...'
                            : 'Queue ${c.batchProgressCurrent}/${c.batchProgressTotal}...')
                      : (c.isGenerating
                            ? (zh ? '正在生成...' : 'Generating...')
                            : (zh ? '立即生图' : 'Generate')),
                  costBadge: _generationBadge(billing, zh),
                  loading: c.isGenerating,
                  onTap: _onGenerate,
                ),
                if (c.isClientQueueBatchRunning) ...[
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: c.cancelBatchGeneration,
                    icon: const Icon(Icons.stop_circle_outlined, size: 14),
                    label: Text(zh ? '停止剩余队列（保留已出图）' : 'Stop Remaining Queue'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InspectorTabs extends StatelessWidget {
  const _InspectorTabs({
    required this.zh,
    required this.selected,
    required this.onChanged,
    required this.onDropSnippet,
  });

  final bool zh;
  final StudioInspectorTab selected;
  final ValueChanged<StudioInspectorTab> onChanged;
  final ValueChanged<DraggedSnippetBundle> onDropSnippet;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;

    Widget tab(StudioInspectorTab value, {bool hovering = false}) {
      final prompts = value == StudioInspectorTab.prompts;
      final active = value == selected;
      final emphasized = active || hovering;
      return Semantics(
        selected: active,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: hovering ? palette.accentSoft : palette.panelBg,
            border: Border(
              bottom: BorderSide(
                color: emphasized ? primary : palette.hairline,
                width: emphasized ? 2 : 1,
              ),
            ),
          ),
          child: TextButton.icon(
            key: ValueKey(
              prompts ? 'studio-prompts-tab' : 'studio-parameters-tab',
            ),
            onPressed: () => onChanged(value),
            style: TextButton.styleFrom(
              foregroundColor: emphasized ? primary : palette.mutedText,
              overlayColor: primary,
              shape: const RoundedRectangleBorder(),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontSize: 13,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            icon: Icon(
              prompts ? Icons.edit_note_rounded : Icons.tune_rounded,
              size: 17,
            ),
            label: Text(
              prompts ? (zh ? '提示词' : 'Prompts') : (zh ? '生图参数' : 'Parameters'),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 44,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: DragTarget<DraggedSnippetBundle>(
              onAcceptWithDetails: (drop) => onDropSnippet(drop.data),
              builder: (_, candidates, _) => tab(
                StudioInspectorTab.prompts,
                hovering: candidates.isNotEmpty,
              ),
            ),
          ),
          Expanded(child: tab(StudioInspectorTab.parameters)),
        ],
      ),
    );
  }
}

class _DockTabButton extends StatefulWidget {
  const _DockTabButton({
    super.key,
    required this.label,
    this.badge,
    this.dot = false,
    required this.selected,
    required this.onTap,
    required this.onDropSnippet,
  });

  final String label;
  final String? badge;
  final bool dot;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<DraggedSnippetBundle> onDropSnippet;

  @override
  State<_DockTabButton> createState() => _DockTabButtonState();
}

class _DockTabButtonState extends State<_DockTabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final onSurface = Theme.of(context).colorScheme.onSurface;

    return DragTarget<DraggedSnippetBundle>(
      onAcceptWithDetails: (d) => widget.onDropSnippet(d.data),
      builder: (ctx, candidates, _) {
        final hoveringDrop = candidates.isNotEmpty;
        final bg = hoveringDrop
            ? palette.accentSoft
            : (widget.selected
                  ? palette.elevatedBg
                  : (_hovered
                        ? palette.hoverBg
                        : palette.hoverBg.withValues(alpha: 0.0)));
        final fg = hoveringDrop || widget.selected
            ? onSurface
            : (_hovered ? onSurface : palette.mutedText);

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: hoveringDrop
                      ? primary
                      : (widget.selected
                            ? palette.hairline
                            : palette.hairline.withValues(alpha: 0.0)),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                  if (widget.badge != null) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: widget.selected
                            ? palette.accentSoft
                            : palette.inputBg,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        widget.badge!,
                        style: StudioFonts.monoStyle(
                          size: 9.5,
                          weight: FontWeight.w600,
                          color: widget.selected ? primary : palette.mutedText,
                        ),
                      ),
                    ),
                  ] else if (widget.dot) ...[
                    const SizedBox(width: 5),
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: primary.withValues(alpha: 0.75),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HintBadge extends StatelessWidget {
  const _HintBadge({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: palette.panelBg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: palette.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: palette.mutedText),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(fontSize: 10.5, color: palette.mutedText),
          ),
        ],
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
