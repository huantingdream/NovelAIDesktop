import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart' show XFile, XTypeGroup;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/prompt_models.dart';
import '../../core/models/shortcut_bindings.dart';
import '../../core/models/story_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/image_archive.dart';
import '../../core/services/image_clipboard.dart';
import '../../core/services/story_book_actions.dart';
import '../../core/services/story_book_files.dart';
import '../../core/services/novelai_text_service.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/action_menu_region.dart';
import '../../shared/widgets/image_actions.dart';
import '../../shared/widgets/resizable_split.dart';
import '../../shared/widgets/responsive_pair.dart';
import '../../shared/widgets/studio_controls.dart';
import '../../shared/widgets/studio_image_picker.dart';
import 'story_advanced_settings.dart';
import 'story_book_panel.dart';
import 'story_book_settings.dart';
import 'story_context_meter.dart';
import 'story_file_transfer.dart';
import 'story_illustrations.dart';
import 'story_scripts_dialog.dart';
import 'story_markdown_view.dart';
import 'story_speech_dialog.dart';

part 'story_book_view.dart';
part 'story_art_tools.dart';
part 'story_art_layout.dart';
part 'story_portraits.dart';

class StoryStudioPage extends StatefulWidget {
  const StoryStudioPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<StoryStudioPage> createState() => StoryStudioPageState();
}

class StoryStudioPageState extends State<StoryStudioPage> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _contentCtrl = TextEditingController();
  final TextEditingController _memoryCtrl = TextEditingController();
  final TextEditingController _authorsNoteCtrl = TextEditingController();
  final TextEditingController _guidanceCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _editorScrollCtrl = ScrollController();
  final ScrollController _previewScrollCtrl = ScrollController();
  final _proseField = GlobalKey();
  final _proseStack = GlobalKey();
  final _markdownView = GlobalKey<StoryMarkdownViewState>();
  final _dropCaret = ValueNotifier<Rect?>(null);
  final _droppingFiles = ValueNotifier<bool>(false);

  void showStoryDrop(Offset? global) => _previewDrop(global);
  Future<void> dropStoryPictures(List<XFile> files, Offset global) =>
      _dropFiles(files, global);

  String _boundStoryId = '';
  String _boundChapterId = '';
  bool _showDirectory = false;
  void _toggleDirectory(bool value) {
    _flushPendingEdits();
    setState(() => _showDirectory = value);
  }

  bool _restoringPosition = false;
  int _positionEpoch = 0;
  int _boundContentVersion = -1;
  int _inspectorTab = 0; // 0: Context, 1: Lorebook, 2: Model & Params
  String _shelfCategoryFilter = ''; // '' = all, '__pinned__' = starred
  bool? _showBeginnerGuideOverride;
  bool _dismissedRecapNotice = false;
  bool _showIllustrationsStrip = true;
  bool _syncingControllers = false;
  bool _hasUncommittedEdits = false;
  Timer? _editDebounceTimer;
  Timer? _editCheckpoint;
  Timer? _guidanceDebounceTimer;
  String _selectedPreviewText = '';
  bool _extractingLore = false;
  double _shelfWidth = 256;
  double _inspectorWidth = 324;

  // Cached assembled context so hover/minor UI rebuilds don't re-scan prose.
  String _cachedAssembleKey = '';
  AssembledStoryContext? _cachedAssembled;
  late StoryGenerationConfig _previewConfig;

  @override
  void initState() {
    super.initState();
    widget.controller.flushStoryEdits = _flushPendingEdits;
    _guidanceCtrl.addListener(_updateGuidanceEstimate);
    _contentCtrl.addListener(_rememberPosition);
    _editorScrollCtrl.addListener(_rememberPosition);
    _previewScrollCtrl.addListener(_rememberPosition);
    _syncFromController(forceAll: true);
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    if (widget.controller.flushStoryEdits == _flushPendingEdits) {
      widget.controller.flushStoryEdits = null;
    }
    _rememberPosition();
    _editDebounceTimer?.cancel();
    _editCheckpoint?.cancel();
    _guidanceDebounceTimer?.cancel();
    if (_hasUncommittedEdits) {
      _commitStoryEdits(notify: false, immediatePersist: true);
    }
    widget.controller.removeListener(_onControllerChanged);
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _memoryCtrl.dispose();
    _authorsNoteCtrl.dispose();
    _guidanceCtrl.dispose();
    _searchCtrl.dispose();
    _editorScrollCtrl.dispose();
    _previewScrollCtrl.dispose();
    _dropCaret.dispose();
    _droppingFiles.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    _syncFromController();
    if (_shelfCategoryFilter.isNotEmpty &&
        !widget.controller.stories.any(
          (story) => _shelfCategoryFilter == '__pinned__'
              ? story.pinned
              : story.category.trim() == _shelfCategoryFilter,
        )) {
      _shelfCategoryFilter = '';
    }
  }

  bool _isCurrentStory(
    AppController c,
    String id, {
    String? chapterId,
    String? originalText,
  }) {
    if (!mounted || !identical(c, widget.controller)) return false;
    if (c.activeStory.id == id &&
        (chapterId == null || c.activeChapterId == chapterId) &&
        (originalText == null ||
            (c.activeStoryText == originalText &&
                _contentCtrl.text == originalText))) {
      return true;
    }
    showStudioFeedback(
      context,
      c.strings.zh
          ? '故事或正文已变更，未应用本次操作，请重新尝试。'
          : 'The story or text changed. Nothing was applied. Please try again.',
    );
    return false;
  }

  void _syncFromController({bool forceAll = false}) {
    final c = widget.controller;
    final doc = c.activeStory;
    final selected = c.activeChapterId;
    final switchedStory = forceAll || doc.id != _boundStoryId;
    final switchedScope = switchedStory || _boundChapterId != selected;
    final versionChanged = c.storyContentVersion != _boundContentVersion;

    if (!switchedScope && !versionChanged) return;
    _syncingControllers = true;
    try {
      if (switchedScope) {
        _boundChapterId = selected;
        _editDebounceTimer?.cancel();
        _editCheckpoint?.cancel();
        _editCheckpoint = null;
        _hasUncommittedEdits = false;
        _selectedPreviewText = '';
        _boundStoryId = doc.id;
        if (switchedStory) _showDirectory = selected.isNotEmpty;
      }
      if (!_hasUncommittedEdits) {
        if (_titleCtrl.text != doc.title) _titleCtrl.text = doc.title;
        if (_memoryCtrl.text != doc.memory) _memoryCtrl.text = doc.memory;
        if (_authorsNoteCtrl.text != doc.authorsNote) {
          _authorsNoteCtrl.text = doc.authorsNote;
        }
      }
      if (switchedScope || versionChanged) {
        _boundContentVersion = c.storyContentVersion;
        final text = c.activeStoryText;
        final saved = c.storyProgress.positions[selected];
        if (switchedScope || _contentCtrl.text != text) {
          final prevOffset = _contentCtrl.selection.isValid
              ? _contentCtrl.selection.baseOffset
              : text.length;
          final targetOffset = switchedScope
              ? (saved?.cursor ?? (selected.isEmpty ? text.length : 0)).clamp(
                  0,
                  text.length,
                )
              : (c.isGeneratingStory
                    ? text.length
                    : prevOffset.clamp(0, text.length));
          _contentCtrl.value = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: targetOffset),
          );
          if (switchedScope) {
            _restorePosition(saved);
          } else if (c.isGeneratingStory) {
            _scrollReadersToBottom();
          }
        }
      }
    } finally {
      _syncingControllers = false;
    }
  }

  void _scrollReadersToBottom() {
    final streaming = widget.controller.isGeneratingStory;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final ctrl in [_editorScrollCtrl, _previewScrollCtrl]) {
        if (!ctrl.hasClients) continue;
        final pos = ctrl.position;
        if (streaming) {
          if (pos.maxScrollExtent - pos.pixels <= 160) {
            ctrl.jumpTo(pos.maxScrollExtent);
          }
        } else {
          ctrl.animateTo(
            pos.maxScrollExtent,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
          );
        }
      }
    });
  }

  /// Debounced edit commit that respects CJK IME composition so typing in
  /// Core Memory, Author's Note, Title, or Story Body never lags or stutters.
  void _scheduleStoryCommit(TextEditingController source) {
    if (_syncingControllers) return;
    _hasUncommittedEdits = true;
    // Do not disrupt active IME pinyin/kana composition mid-stroke.
    if (source.value.composing.isValid && !source.value.composing.isCollapsed) {
      return;
    }
    _editDebounceTimer?.cancel();
    // Continuous typing must not defer every save until the keyboard pauses.
    _editCheckpoint ??= Timer(const Duration(seconds: 3), () {
      _editCheckpoint = null;
      if (!mounted || !_hasUncommittedEdits) return;
      final composing =
          [_contentCtrl, _titleCtrl, _memoryCtrl, _authorsNoteCtrl].any(
            (ctrl) =>
                ctrl.value.composing.isValid &&
                !ctrl.value.composing.isCollapsed,
          );
      if (!composing) _flushPendingEdits(immediatePersist: true);
    });
    _editDebounceTimer = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      _commitStoryEdits();
    });
  }

  void _flushPendingEdits({bool immediatePersist = false}) {
    _editDebounceTimer?.cancel();
    if (_hasUncommittedEdits) {
      _commitStoryEdits(immediatePersist: immediatePersist);
    }
  }

  void _commitStoryEdits({bool notify = true, bool immediatePersist = false}) {
    if (_syncingControllers) return;
    _editCheckpoint?.cancel();
    _editCheckpoint = null;
    _hasUncommittedEdits = false;
    final c = widget.controller;
    final doc = c.activeStory;
    if (doc.id != _boundStoryId || c.activeChapterId != _boundChapterId) return;
    final nextTitle = _titleCtrl.text.trim().isEmpty
        ? (c.strings.zh ? '未命名故事' : 'Untitled Story')
        : _titleCtrl.text;
    if (doc.title == nextTitle &&
        c.activeStoryText == _contentCtrl.text &&
        doc.memory == _memoryCtrl.text &&
        doc.authorsNote == _authorsNoteCtrl.text) {
      return;
    }
    c.updateActiveStory(
      c
          .editStoryText(doc, _boundChapterId, _contentCtrl.text)
          .copyWith(
            title: nextTitle,
            memory: _memoryCtrl.text,
            authorsNote: _authorsNoteCtrl.text,
          ),
      notify: notify,
      rememberPreviousText: c.activeStoryText != _contentCtrl.text,
      immediatePersist: immediatePersist,
    );
  }

  void _updateGuidanceEstimate() {
    _guidanceDebounceTimer?.cancel();
    _guidanceDebounceTimer = Timer(const Duration(milliseconds: 280), () {
      if (mounted) setState(() {});
    });
  }

  String? _cachedAssembleScope;

  AssembledStoryContext _resolveAssembled(AppController c, StoryDocument doc) {
    final scope = '${doc.id}|${c.activeChapterId}|${c.storyConfig.model.id}';
    if (c.isGeneratingStory &&
        _cachedAssembled != null &&
        _cachedAssembleScope == scope) {
      return _cachedAssembled!;
    }
    final guidance = c.continuationGuidance(_guidanceCtrl.text);
    final plan = c.storyContextBudget(c.storyConfig);
    final planLimit = plan.subscriptionLimit;
    final key =
        '${c.strings.zh}|${c.canResumeXialong}|${doc.id}|${c.activeChapterId}|${doc.updatedAtMs}|${doc.book.length}|${doc.memory.length}|'
        '${doc.authorsNote.length}|${doc.lorebook.length}|${doc.adventureMode}|'
        '${c.storyConfig.model.id}|${identityHashCode(c.storyConfig)}|'
        '$planLimit|${plan.reservedOutput}|$guidance';
    if (_cachedAssembled != null && _cachedAssembleKey == key) {
      return _cachedAssembled!;
    }
    final source = c.storyForModel(doc);
    _previewConfig = c.storyRequestConfig(source);
    final built = StoryContextBuilder.forGeneration(
      source,
      _previewConfig,
      guidance: guidance,
      resumeXialong: c.canResumeXialong,
      subscriptionLimit: planLimit,
    );
    _cachedAssembleScope = scope;
    _cachedAssembleKey = key;
    _cachedAssembled = built;
    return built;
  }

  void submitShortcut() => unawaited(_triggerContinue());

  Future<void> _triggerContinue() async {
    final c = widget.controller;
    if (c.isGeneratingStory) return;
    _flushPendingEdits();
    final guidance = _guidanceCtrl.text.trim();
    if (guidance.isNotEmpty) {
      _guidanceCtrl.clear();
    }
    final storyId = c.activeStory.id;
    final chapter = c.activeChapterId;
    final count = c.activeStory.book.chapters.length;
    await c.continueStory(guidance: guidance);
    if (!mounted) return;
    if (c.storyError != null &&
        guidance.isNotEmpty &&
        _guidanceCtrl.text.trim().isEmpty &&
        c.activeStory.id == storyId) {
      _guidanceCtrl.text = guidance;
    }
    if (c.activeStory.id == storyId &&
        chapter.isNotEmpty &&
        c.activeChapterId != chapter &&
        c.activeStory.book.chapters.length > count) {
      final name = c.activeStory.book.chapter(c.activeChapterId)?.title;
      if (name != null) {
        showStudioFeedback(
          context,
          c.strings.t('已分章，正在编辑「$name」', 'Chapter created. Editing “$name”'),
        );
      }
    }
  }

  void _applyMarkdownFormat({
    required String prefix,
    String suffix = '',
    bool lineStart = false,
    String placeholder = '',
  }) {
    final c = widget.controller;
    if (c.isGeneratingStory) return;
    final val = _contentCtrl.value;
    final text = val.text;
    final sel = val.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;

    if (lineStart) {
      // Insert at beginning of current line or as a clean standalone line
      final before = text.substring(0, start);
      final after = text.substring(end);
      final selected = text.substring(start, end);
      final needsLeadingNewline = before.isNotEmpty && !before.endsWith('\n');
      final inserted =
          '${needsLeadingNewline ? '\n' : ''}$prefix${selected.isEmpty ? placeholder : selected}$suffix';
      final nextText = '$before$inserted$after';
      final caret = (before.length + inserted.length).clamp(0, nextText.length);
      _contentCtrl.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: caret),
      );
    } else {
      final before = text.substring(0, start);
      final selected = text.substring(start, end);
      final after = text.substring(end);
      final inner = selected.isEmpty ? placeholder : selected;
      final nextText = '$before$prefix$inner$suffix$after';
      final selStart = before.length + prefix.length;
      final selEnd = selStart + inner.length;
      _contentCtrl.value = TextEditingValue(
        text: nextText,
        selection: selected.isEmpty
            ? TextSelection(baseOffset: selStart, extentOffset: selEnd)
            : TextSelection.collapsed(offset: selEnd + suffix.length),
      );
    }
    _scheduleStoryCommit(_contentCtrl);
  }

  Future<void> _copyStoryText() async {
    _flushPendingEdits();
    final zh = widget.controller.strings.zh;
    await Clipboard.setData(
      ClipboardData(text: widget.controller.activeStoryText),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          zh ? '已复制故事正文（Markdown）到剪贴板' : 'Copied story text to clipboard',
        ),
      ),
    );
  }

  void _importStoryRawText(String raw, {String fallbackTitle = ''}) {
    final c = widget.controller;
    final zh = c.strings.zh;
    var title = fallbackTitle.trim().isEmpty
        ? (zh ? '导入的故事' : 'Imported Story')
        : fallbackTitle.trim();
    var content = raw.replaceAll('\r\n', '\n').trimLeft();
    // If text begins with `# Title`, extract it cleanly as story title.
    final h1 = RegExp(r'^#\s+(.+?)\s*\n+').firstMatch(content);
    if (h1 != null) {
      title = h1.group(1)!.trim();
      content = content.substring(h1.end);
    }
    c.importStoryText(title: title, content: content);
    if (!mounted) return;
    showStudioFeedback(
      context,
      zh ? '已导入故事「$title」' : 'Imported story "$title"',
    );
  }

  Future<void> _importStoryFromFile() async {
    _flushPendingEdits();
    await importNovelAiStoryFile(context, widget.controller);
  }

  Future<void> _openStoryFiles({bool loreOnly = false}) async {
    _flushPendingEdits(immediatePersist: true);
    await showStoryFileTransfer(
      context,
      widget.controller,
      exportMarkdown: loreOnly ? null : _exportStory,
      chapterId: _boundChapterId.isEmpty ? null : _boundChapterId,
      loreOnly: loreOnly,
    );
  }

  Future<void> _importStoryFromPaste() async {
    _flushPendingEdits();
    final zh = widget.controller.strings.zh;
    final raw = await showPasteImportDialog(
      context,
      title: zh ? '粘贴文本 / Markdown 导入故事' : 'Import Story from Pasted Text',
      hintText: zh ? '粘贴小说正文或 Markdown（第一行写 # 标题 可自动识别为故事标题）...' : 'Paste story text or Markdown (# Title on line 1 sets the title)...',
      confirmLabel: zh ? '导入为新故事' : 'Import Story',
      zh: zh,
    );
    if (raw == null || raw.isEmpty || !mounted) return;
    _importStoryRawText(raw);
  }

  Future<void> _exportStory() async {
    _flushPendingEdits(immediatePersist: true);
    final c = widget.controller;
    if (c.activeChapterId.isNotEmpty) {
      await showBookExport(context, c, chapterId: c.activeChapterId);
      return;
    }
    final zh = c.strings.zh;
    final doc = c.activeStory;
    final safeName = ImageArchiveService.safeSegment(doc.title);
    final fileName = '${safeName.isEmpty ? "story" : safeName}.md';
    final buf = StringBuffer()
      ..writeln('# ${doc.title}')
      ..writeln()
      ..writeln(doc.content);
    final markdown = buf.toString();
    try {
      final saved = await FileTransferService.saveTextFile(
        suggestedName: fileName,
        acceptedTypeGroups: const [FileTransferService.storyTextTypeGroup],
        content: markdown,
        fallbackRootDir: c.effectiveSaveRootDir,
        mobileSubdir: 'Stories',
      );
      if (saved == null || !mounted) return;
      if (saved.savedToAppStorage) {
        await showSavedExportSheet(
          context,
          title: zh ? '故事 Markdown 已导出' : 'Story Exported',
          savedPath: saved.path,
          content: markdown,
          shareSubject: doc.title,
          zh: zh,
        );
      } else {
        showStudioFeedback(
          context,
          zh ? '已导出至 ${saved.path}' : 'Exported to ${saved.path}',
        );
      }
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, zh ? '导出失败：$e' : 'Export failed: $e');
    }
  }

  void _deleteStoryWithUndo(StoryDocument story) {
    _flushPendingEdits();
    final c = widget.controller;
    final zh = c.strings.zh;
    final removed = c.deleteStory(story.id);
    if (removed == null || !mounted) return;
    showStudioFeedback(
      context,
      zh ? '已删除故事「${removed.title}」' : 'Deleted "${removed.title}"',
      actionLabel: zh ? '撤销' : 'Undo',
      onAction: () => c.restoreStory(removed),
      haptic: false,
    );
  }

  String get _artSelection {
    final mode = widget.controller.storyConfig.viewMode;
    if (mode == StoryViewMode.edit ||
        (mode == StoryViewMode.split && !_contentCtrl.selection.isCollapsed)) {
      return '';
    }
    return _selectedPreviewText.trim();
  }

  StoryArtAnchor _artAnchor(StoryBook book) => storyArtAnchor(
    book,
    widget.controller.activeChapterId,
    _contentCtrl.selection,
    previewText: _artSelection,
  );

  void _illustrateCurrentScene({bool setAsCover = false}) {
    _flushPendingEdits();
    final c = widget.controller;
    final zh = c.strings.zh;
    final book = c.activeStory.book;
    final target = _artAnchor(book);
    String excerpt = _artSelection;
    if (excerpt.isEmpty) {
      final sel = _contentCtrl.selection;
      if (sel.isValid && !sel.isCollapsed) {
        final s = sel.start.clamp(0, _contentCtrl.text.length);
        final e = sel.end.clamp(0, _contentCtrl.text.length);
        if (e > s) {
          excerpt = _contentCtrl.text.substring(s, e).trim();
        }
      }
    }
    if (excerpt.isEmpty) {
      final text = book.chapter(target.chapterId)?.text ?? _contentCtrl.text;
      excerpt = storyParagraphAt(text, target.offset);
      if (excerpt.isEmpty) {
        showStudioFeedback(
          context,
          zh
              ? '正文为空，请先写一段剧情再生成插图提示词'
              : 'Write a paragraph first to illustrate it.',
        );
        return;
      }
    }
    c.sendStoryExcerptToImageStudio(
      excerpt,
      setAsCover: setAsCover,
      chapterId: target.chapterId,
      offset: target.offset,
    );
    showStudioFeedback(
      context,
      zh
          ? '已将当前段落载入生图台「AI 转换」，出图后可一键插回本故事'
          : 'Scene sent to Image Studio AI Converter!',
    );
  }

  Future<void> _openRewriteDialog() async {
    _flushPendingEdits();
    final c = widget.controller;
    final storyId = c.activeStory.id;
    final chapterId = c.activeChapterId;
    final zh = c.strings.zh;
    final full = _contentCtrl.text;
    if (full.trim().isEmpty) {
      showStudioFeedback(
        context,
        zh ? '正文为空，请先写一段内容再润色改写' : 'Write a paragraph first to rewrite.',
      );
      return;
    }

    int start = 0;
    int end = full.length;
    final sel = _contentCtrl.selection;
    final previewPicked = _selectedPreviewText.trim();
    final usePreview =
        (c.storyConfig.viewMode == StoryViewMode.preview ||
            !sel.isValid ||
            sel.isCollapsed) &&
        previewPicked.isNotEmpty;
    final previewHit = usePreview ? full.indexOf(previewPicked) : -1;
    if (previewHit >= 0) {
      start = previewHit;
      end = previewHit + previewPicked.length;
    } else if (sel.isValid && !sel.isCollapsed) {
      start = safeStoryOffset(full, sel.start);
      end = safeStoryOffset(full, sel.end);
    } else {
      // A single line break separates many imported novel paragraphs. A
      // manual chapter split may have no surrounding line breaks at all.
      final trimmedRight = full.trimRight();
      end = trimmedRight.length;
      start = trimmedRight.lastIndexOf(RegExp(r'[\r\n]')) + 1;
      if (chapterId.isEmpty) {
        final book = c.activeStory.book;
        start = math.max(start, book.startOf(book.atOffset(end - 1).id));
      }
    }
    final selected = full.substring(start, end);
    final original = selected.trim();
    if (original.isEmpty) return;
    // Replace exactly what was previewed and sent, retaining the original
    // indentation, paragraph separators and any selected outer whitespace.
    start += selected.length - selected.trimLeft().length;
    end = start + original.length;

    bool current() =>
        _isCurrentStory(c, storyId, chapterId: chapterId, originalText: full);

    final instrCtrl = TextEditingController(
      text: kStoryRewritePresets.first.instruction,
    );
    String? rewritten;
    String? errorMsg;
    var loading = false;

    final applied = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final palette = StudioPalette.of(ctx);
          Future<void> runRewrite() async {
            if (loading) return;
            if (!current()) {
              Navigator.pop(ctx, false);
              return;
            }
            setS(() {
              loading = true;
              errorMsg = null;
            });
            String? result;
            String? error;
            try {
              result = await c.rewriteStoryExcerpt(
                excerpt: original,
                instruction: instrCtrl.text,
              );
            } catch (e) {
              error = e.toString();
            }
            if (!ctx.mounted || ModalRoute.of(ctx)?.isActive != true) return;
            setS(() {
              rewritten = result;
              errorMsg = error;
              loading = false;
            });
          }

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 20,
            ),
            title: Text(zh ? 'AI 段落润色 / 扩写 / 改写' : 'AI Rewrite & Polish'),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      zh ? '原文片段' : 'Original Excerpt',
                      style: Theme.of(ctx).textTheme.labelMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 120),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: palette.inputBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: palette.hairline),
                      ),
                      child: SingleChildScrollView(
                        child: Text(
                          original,
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final preset in kStoryRewritePresets)
                          ActionChip(
                            label: Text(zh ? preset.zh : preset.en),
                            onPressed: loading
                                ? null
                                : () => setS(() {
                                    instrCtrl.text = preset.instruction;
                                    rewritten = null;
                                    errorMsg = null;
                                  }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: instrCtrl,
                      readOnly: loading,
                      onChanged: (_) {
                        if (rewritten == null && errorMsg == null) return;
                        setS(() {
                          rewritten = null;
                          errorMsg = null;
                        });
                      },
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: zh ? '改写要求' : 'Rewrite Instruction',
                      ),
                    ),
                    if (errorMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorMsg!,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ],
                    if (rewritten != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        zh ? '改写预览' : 'Rewritten Preview',
                        style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: Theme.of(ctx).colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 180),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: palette.accentSoft,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Theme.of(ctx).colorScheme.primary
                                .withValues(alpha: 0.4),
                          ),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            rewritten!,
                            style: Theme.of(ctx).textTheme.bodyMedium,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              OutlinedButton.icon(
                onPressed: loading ? null : runRewrite,
                icon: loading
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_fix_high_rounded, size: 15),
                label: Text(
                  rewritten == null
                      ? (zh ? '开始改写' : 'Generate')
                      : (zh ? '重新生成' : 'Regenerate'),
                ),
              ),
              if (rewritten?.trim().isNotEmpty == true)
                FilledButton(
                  onPressed: loading ? null : () => Navigator.pop(ctx, true),
                  child: Text(zh ? '替换原文' : 'Apply'),
                ),
            ],
          );
        },
      ),
    );

    if (applied == true && rewritten?.trim().isNotEmpty == true && current()) {
      final nextContent =
          '${full.substring(0, start)}${rewritten!.trim()}${full.substring(end)}';
      c.applyRewrittenStoryContent(nextContent);
      if (mounted) {
        showStudioFeedback(
          context,
          zh ? '已应用 AI 改写（可随时点「撤回」还原）' : 'Applied AI rewrite (undoable)',
        );
      }
    }
    instrCtrl.dispose();
  }

  void _jumpToChapter(StoryChapterHeading heading) {
    final c = widget.controller;
    final text = _contentCtrl.text;
    final offset = heading.charOffset.clamp(0, text.length);
    _contentCtrl.selection = TextSelection.collapsed(offset: offset);
    final ratio = text.isEmpty ? 0.0 : (offset / text.length).clamp(0.0, 1.0);
    if (c.storyConfig.viewMode == StoryViewMode.preview) {
      if (_previewScrollCtrl.hasClients) {
        _previewScrollCtrl.animateTo(
          _previewScrollCtrl.position.maxScrollExtent * ratio,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_editorScrollCtrl.hasClients || text.isEmpty) return;
      _editorScrollCtrl.animateTo(
        _editorScrollCtrl.position.maxScrollExtent * ratio,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _showOutlineDialog(BuildContext context, bool zh) {
    _flushPendingEdits();
    final headings = StoryChapterHeading.extract(_contentCtrl.text);
    final palette = StudioPalette.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        title: Row(
          children: [
            Expanded(child: Text(zh ? '文内标题' : 'Headings')),
            FilledButton.tonalIcon(
              onPressed: () {
                Navigator.pop(ctx);
                final nextIdx = headings.length + 1;
                _applyMarkdownFormat(
                  prefix: '\n## ',
                  lineStart: true,
                  placeholder: zh ? '第 $nextIdx 章 新场景' : 'Chapter $nextIdx',
                );
              },
              icon: const Icon(Icons.add_rounded, size: 15),
              label: Text(zh ? '插入标题' : 'Add heading'),
            ),
          ],
        ),
        content: SizedBox(
          width: 420,
          height: 320,
          child: headings.isEmpty
              ? Center(
                  child: Text(
                    zh
                        ? '暂未检测到 Markdown 标题。\n点击「插入标题」或使用 ## 标题。管理卷和章节请打开左栏「目录」。'
                        : 'No Markdown headings yet. Use ## Heading or click Add heading. Manage volumes and chapters in the Chapters pane.',
                    textAlign: TextAlign.center,
                    style: Theme.of(ctx).textTheme.bodySmall
                        ?.copyWith(color: palette.mutedText),
                  ),
                )
              : ListView.separated(
                  itemCount: headings.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 4),
                  itemBuilder: (ctx, i) {
                    final h = headings[i];
                    return ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      contentPadding: EdgeInsets.only(
                        left: 10.0 + (h.level - 1) * 14.0,
                        right: 10,
                      ),
                      leading: Text(
                        'H${h.level}',
                        style: StudioFonts.monoStyle(
                          size: 10.5,
                          color: Theme.of(ctx).colorScheme.primary,
                          weight: FontWeight.w700,
                        ),
                      ),
                      title: Text(
                        h.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        'L${h.lineIndex + 1}',
                        style: StudioFonts.monoStyle(
                          size: 10,
                          color: palette.mutedText,
                        ),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _jumpToChapter(h);
                      },
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '关闭' : 'Close'),
          ),
        ],
      ),
    );
  }

  void _showSnapshotsDialog(BuildContext context, bool zh) {
    _flushPendingEdits(immediatePersist: true);
    showDialog<void>(
      context: context,
      builder: (_) => _StorySnapshotsDialog(
        controller: widget.controller,
        zh: zh,
        hostContext: context,
      ),
    );
  }

  Future<void> _openImportSnippetToLorebookDialog() async {
    final c = widget.controller;
    final storyId = c.activeStory.id;
    final zh = c.strings.zh;
    final roots = c.snippetTree.roots;
    if (roots.isEmpty) {
      showStudioFeedback(
        context,
        zh ? '词库中暂无可用词块' : 'No snippets in Library yet.',
      );
      return;
    }
    var filterQuery = '';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final palette = StudioPalette.of(ctx);
          final q = filterQuery.trim().toLowerCase();
          final matches =
              roots.where((s) {
                if (q.isEmpty) return true;
                return s.name.toLowerCase().contains(q) ||
                    s.category.toLowerCase().contains(q) ||
                    s.content.toLowerCase().contains(q);
              }).toList()..sort((a, b) {
                final aChar = a.target == SnippetTarget.character ? 0 : 1;
                final bChar = b.target == SnippetTarget.character ? 0 : 1;
                if (aChar != bChar) return aChar.compareTo(bChar);
                return Snippet.compareCustomOrder(a, b);
              });
          return AlertDialog(
            title: Text(zh ? '从词库导入角色 / 世界设定' : 'Import Snippet to Lorebook'),
            content: SizedBox(
              width: 480,
              height: 400,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded, size: 15),
                      hintText: zh
                          ? '搜索词库中的角色、服装或世界观词块...'
                          : 'Search snippets...',
                    ),
                    onChanged: (v) => setS(() => filterQuery = v),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.separated(
                      itemCount: matches.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (ctx, i) {
                        final s = matches[i];
                        final branches =
                            c.snippetTree.childrenByParent[s.id]?.length ?? 0;
                        return ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(color: palette.hairline),
                          ),
                          title: Text(
                            s.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${s.category}${branches > 0 ? " · 含 $branches 分支" : ""} · ${s.content}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: FilledButton.tonal(
                            onPressed: () {
                              if (!_isCurrentStory(c, storyId)) {
                                Navigator.pop(ctx);
                                return;
                              }
                              final entry = c.importSnippetToStoryLorebook(s);
                              showStudioFeedback(
                                context,
                                zh
                                    ? '已将词块「${entry.name}」导入设定集'
                                    : 'Imported "${entry.name}" to Lorebook',
                              );
                            },
                            child: Text(zh ? '导入' : 'Import'),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(zh ? '完成' : 'Done'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _extractLorebookFromStory() async {
    if (_extractingLore) return;
    _flushPendingEdits();
    final c = widget.controller;
    final storyId = c.activeStory.id;
    final zh = c.strings.zh;
    setState(() => _extractingLore = true);
    try {
      final proposed = await c.extractStoryLorebook();
      if (!mounted || !_isCurrentStory(c, storyId)) return;
      if (proposed.isEmpty) {
        showStudioFeedback(
          context,
          zh ? '未提取到新的设定词条' : 'No new lorebook entries found.',
        );
        return;
      }
      final selected = List<bool>.filled(proposed.length, true);
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            title: Text(
              zh
                  ? 'AI 提取到 ${proposed.length} 条设定'
                  : 'Extracted ${proposed.length} Lorebook Entries',
            ),
            content: SizedBox(
              width: 480,
              height: 340,
              child: ListView.builder(
                itemCount: proposed.length,
                itemBuilder: (ctx, i) {
                  final e = proposed[i];
                  return CheckboxListTile(
                    value: selected[i],
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    title: Text(e.name),
                    subtitle: Text(
                      '${e.keys.join(" · ")}\n${e.content}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    onChanged: (v) => setS(() => selected[i] = v ?? false),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(zh ? '导入选中词条' : 'Import Selected'),
              ),
            ],
          ),
        ),
      );
      if (ok == true && _isCurrentStory(c, storyId)) {
        var added = 0;
        for (var i = 0; i < proposed.length; i++) {
          if (selected[i]) {
            c.upsertLorebookEntry(proposed[i]);
            added++;
          }
        }
        if (mounted && added > 0) {
          showStudioFeedback(
            context,
            zh ? '已导入 $added 条 AI 提取的设定词条' : 'Added $added lorebook entries',
          );
        }
      }
    } catch (e) {
      if (mounted) {
        showStudioFeedback(context, e.toString());
      }
    } finally {
      if (mounted) setState(() => _extractingLore = false);
    }
  }

  Future<void> _openAttachGalleryImageDialog({LorebookEntry? portrait}) async {
    _flushPendingEdits();
    final c = widget.controller;
    final storyId = c.activeStory.id;
    final scope = c.activeChapterId;
    final text = c.activeStoryText;
    final target = _artAnchor(c.activeStory.book);
    final zh = c.strings.zh;
    if (c.galleryItems.isEmpty) {
      await c.refreshGallery();
    }
    if (!mounted || !_isCurrentStory(c, storyId)) return;
    final items = c.galleryItems;
    if (items.isEmpty) {
      showStudioFeedback(
        context,
        zh ? '本地画廊暂无图片，先去生图台创作一张吧！' : 'Local gallery is empty.',
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          portrait == null
              ? (zh ? '从画廊选择故事插图 / 封面' : 'Pick Story Illustration')
              : (zh
                    ? '为「${portrait.name}」选择立绘'
                    : 'Portrait for ${portrait.name}'),
        ),
        content: SizedBox(
          width: 560,
          height: 380,
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 120,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.8,
            ),
            itemCount: items.length,
            itemBuilder: (ctx, i) {
              final item = items[i];
              return GestureDetector(
                onTap: () {
                  if (portrait != null) {
                    Navigator.pop(ctx);
                    unawaited(
                      _attachPortrait(
                        storyId,
                        portrait,
                        'gallery',
                        path: item.path,
                      ),
                    );
                    return;
                  }
                  if (!_isCurrentStory(c, storyId, originalText: text) ||
                      scope != c.activeChapterId) {
                    Navigator.pop(ctx);
                    return;
                  }
                  c.attachImageToStory(
                    storyId: storyId,
                    imagePath: item.path,
                    caption: item.fileName,
                    chapterId: target.chapterId,
                    offset: target.offset,
                    setAsCover:
                        c.activeStory.coverImagePath.isEmpty &&
                        c.activeStory.coverIllustrationId.isEmpty,
                  );
                  Navigator.pop(ctx);
                  showStudioFeedback(
                    context,
                    zh ? '已添加为故事插图' : 'Added illustration to story',
                    bottomClearance: 56,
                  );
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    File(item.path),
                    fit: BoxFit.cover,
                    cacheWidth: 640,
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '关闭' : 'Close'),
          ),
        ],
      ),
    );
  }

  void _showTypographyDialog(BuildContext context, AppController c, bool zh) {
    final palette = StudioPalette.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: c,
        builder: (ctx, _) {
          final cfg = c.storyConfig;
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 20,
            ),
            title: Text(zh ? '阅读与写作排版设置' : 'Typography Settings'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      zh ? '正文字体' : 'Story Font',
                      style: Theme.of(ctx).textTheme.labelMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    for (final preset in StoryFontPreset.values)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: GestureDetector(
                          onTap: () => c.updateStoryConfig(
                            cfg.copyWith(fontPreset: preset),
                          ),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: cfg.fontPreset == preset
                                    ? palette.accentSoft
                                    : palette.elevatedBg,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: cfg.fontPreset == preset
                                      ? Theme.of(ctx).colorScheme.primary
                                      : palette.hairline,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          preset.label(zh),
                                          style: Theme.of(ctx)
                                              .textTheme
                                              .labelLarge,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          zh ? '「晚霞铺满天台，橘子汽水冒出细密气泡。」123 ABC' : '"Sunset filled the rooftop with warm light." 123',
                                          style: StudioFonts.storyStyle(
                                            preset: preset,
                                            size: 13.5,
                                            height: 1.5,
                                            color: palette.mutedText,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (cfg.fontPreset == preset)
                                    Icon(
                                      Icons.check_circle_rounded,
                                      size: 18,
                                      color: Theme.of(ctx).colorScheme.primary,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    _ParamSliderRow(
                      label: zh ? '正文字号' : 'Font Size',
                      valueLabel: '${cfg.editorFontSize.round()} px',
                      value: cfg.editorFontSize.clamp(14.0, 22.0),
                      min: 14.0,
                      max: 22.0,
                      divisions: 8,
                      onChanged: (v) =>
                          c.updateStoryConfig(cfg.copyWith(editorFontSize: v)),
                    ),
                    _ParamSliderRow(
                      label: zh ? '行间距' : 'Line Height',
                      valueLabel: cfg.editorLineHeight.toStringAsFixed(2),
                      value: cfg.editorLineHeight.clamp(1.5, 2.2),
                      min: 1.5,
                      max: 2.2,
                      divisions: 14,
                      onChanged: (v) => c.updateStoryConfig(
                        cfg.copyWith(editorLineHeight: v),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => c.updateStoryConfig(
                  cfg.copyWith(
                    fontPreset: StoryFontPreset.systemSans,
                    editorFontSize: 16.0,
                    editorLineHeight: 1.85,
                  ),
                ),
                child: Text(zh ? '恢复默认' : 'Reset'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(zh ? '完成' : 'Done'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _speak() {
    final text = _contentCtrl.text;
    final selection = _contentCtrl.selection;
    final preview = widget.controller.storyConfig.viewMode != StoryViewMode.edit
        ? _selectedPreviewText.trim()
        : '';
    final source = preview.isNotEmpty
        ? preview
        : selection.isValid &&
              !selection.isCollapsed &&
              selection.end <= text.length
        ? selection.textInside(text)
        : text;
    showDialog<void>(
      context: context,
      builder: (_) =>
          StorySpeechDialog(controller: widget.controller, source: source),
    );
  }

  void _showContextPreviewDialog(BuildContext context, bool zh) {
    _flushPendingEdits();
    final c = widget.controller;
    final assembled = _resolveAssembled(c, c.activeStory);
    final config = _previewConfig;
    final palette = StudioPalette.of(context);
    final fg = Theme.of(context).colorScheme.onSurface;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        scrollable: true,
        title: Text(zh ? '发给 AI 的完整上下文预览' : 'Assembled Context Preview'),
        content: SizedBox(
          width: 640,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (assembled.trimmedPrefix &&
                  config.compressContext &&
                  c.activeAiProfile != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    c.strings.t(
                      '这是本地预览。续写时会尝试用外置 AI 精简放不下的早期正文，再加入上下文。',
                      'Local preview. When you continue, custom AI may summarize omitted prose for the final prompt.',
                    ),
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ),
              if (config.backend == StoryEngineBackend.novelAi) ...[
                StoryContextMeter(
                  key: const ValueKey('story-context-preview-meter'),
                  controller: c,
                  assembled: assembled,
                  config: config,
                  preview: true,
                ),
                const SizedBox(height: 8),
                Text(
                  c.strings.t(
                    '触发 ${assembled.triggeredLorebook.length} 条设定',
                    '${assembled.triggeredLorebook.length} lore entries active',
                  ),
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ] else
                Text(
                  zh
                      ? '约 ${assembled.estimatedTokens} tokens · 已自动触发 ${assembled.triggeredLorebook.length} 条设定集词条${assembled.trimmedPrefix ? "（已自动裁剪较早段落以适配上下文窗口）" : ""}'
                      : '~${assembled.estimatedTokens} tokens · ${assembled.triggeredLorebook.length} Lorebook entries active',
                  style: Theme.of(ctx).textTheme.bodySmall
                      ?.copyWith(color: palette.mutedText),
                ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: palette.elevatedBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: palette.hairline),
                ),
                child: SelectableText(
                  assembled.promptText,
                  style: StudioFonts.monoStyle(
                    size: 12.5,
                    height: 1.55,
                    color: fg,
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
    _flushPendingEdits();
    final c = widget.controller;
    final storyId = c.activeStory.id;
    final zh = c.strings.zh;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final keysCtrl = TextEditingController(
      text: existing?.keys.join(', ') ?? '',
    );
    final contentCtrl = TextEditingController(text: existing?.content ?? '');
    var alwaysActive = existing?.alwaysActive ?? false;

    final saved = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final hasKeys = keysCtrl.text
              .split(RegExp(r'[,，\n]'))
              .any((e) => e.trim().isNotEmpty);
          final missingKeys = !alwaysActive && !hasKeys;
          return AlertDialog(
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
                      onChanged: (_) => setS(() {}),
                      decoration: InputDecoration(
                        labelText: zh ? '词条名称（人物 / 地点 / 道具）' : 'Entry Name',
                        hintText: zh ? '例如：艾莉丝（银发少女）' : 'e.g. Iris',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: keysCtrl,
                      onChanged: (_) => setS(() {}),
                      decoration: InputDecoration(
                        labelText: zh
                            ? '触发关键词（逗号分隔）'
                            : 'Trigger Keywords (comma-separated)',
                        hintText: zh ? '艾莉丝, 银发少女, 占星师' : 'Iris, silver hair',
                        helperText:
                            missingKeys && nameCtrl.text.trim().isNotEmpty
                            ? (zh
                                  ? '未填触发词：需开启常驻或稍后补充关键词才会自动触发'
                                  : 'No keywords yet: enable Always active or add keywords later to trigger')
                            : null,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: contentCtrl,
                      onChanged: (_) => setS(() {}),
                      maxLines: 5,
                      decoration: InputDecoration(
                        labelText: zh ? '设定内容' : 'Lore Content',
                        hintText: zh ? '简洁描述外貌、性格、关系或物品作用（建议 1~3 句话）' : 'Concise description of character, place, or item',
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
                onPressed:
                    nameCtrl.text.trim().isEmpty ||
                        contentCtrl.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: Text(zh ? '保存词条' : 'Save'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true && mounted && _isCurrentStory(c, storyId)) {
      final current = c.activeStory.lorebook
          .where((e) => e.id == existing?.id)
          .firstOrNull;
      if (existing != null &&
          !identical(current, existing) &&
          jsonEncode(current?.toJson()) != jsonEncode(existing.toJson())) {
        showStudioFeedback(
          context,
          zh
              ? '该词条已变更或删除，未覆盖原内容。'
              : 'This entry changed or was deleted. No changes were saved.',
        );
      } else {
        final keys = keysCtrl.text
            .split(RegExp(r'[,，\n]'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        c.upsertLorebookEntry(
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
    final keys = ShortcutBindings(c.workflow.shortcuts);
    final doc = c.activeStory;
    final assembled = _resolveAssembled(c, doc);

    return CallbackShortcuts(
      bindings: {
        if (c.destination == AppDestination.studio &&
            c.studioMode == StudioWorkspaceMode.story)
          keys.activator(ShortcutAction.submit): submitShortcut,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final shelfW = _shelfWidth.clamp(200.0, 380.0);
          final inspectorW = _inspectorWidth.clamp(260.0, 480.0);
          final editorWidth =
              constraints.maxWidth -
              (c.showStoryShelfPane ? shelfW + 7 : 0) -
              (c.showStoryInspectorPane ? inspectorW + 7 : 0);
          final isCompact = constraints.maxWidth < 760 || editorWidth < 460;
          if (isCompact) {
            return _buildEditorColumn(
              context,
              c,
              doc,
              assembled,
              zh,
              palette,
              compact: true,
            );
          }
          return Row(
            children: [
              if (c.showStoryShelfPane) ...[
                SizedBox(
                  width: shelfW,
                  child: _buildShelfColumn(context, c, zh, palette),
                ),
                ResizableSplitHandle(
                  onDragDelta: (dx) => setState(
                    () => _shelfWidth = (_shelfWidth + dx).clamp(200.0, 380.0),
                  ),
                  onDoubleTap: () => setState(() => _shelfWidth = 256),
                ),
              ],
              Expanded(
                child: _buildEditorColumn(
                  context,
                  c,
                  doc,
                  assembled,
                  zh,
                  palette,
                  compact: false,
                  // Reserve space for an editable title beside the view switch.
                  collapseActions: editorWidth < 680,
                ),
              ),
              if (c.showStoryInspectorPane) ...[
                ResizableSplitHandle(
                  onDragDelta: (dx) => setState(
                    () => _inspectorWidth = (_inspectorWidth - dx).clamp(
                      260.0,
                      480.0,
                    ),
                  ),
                  onDoubleTap: () => setState(() => _inspectorWidth = 324),
                ),
                SizedBox(
                  width: inspectorW,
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
          );
        },
      ),
    );
  }

  void _openMobileShelfSheet(BuildContext context) {
    _flushPendingEdits();
    final c = widget.controller;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: StudioPalette.of(context).panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.82,
        child: StatefulBuilder(
          builder: (ctx, setSheetState) => ListenableBuilder(
            listenable: c,
            builder: (ctx, _) => _buildShelfColumn(
              ctx,
              c,
              c.strings.zh,
              StudioPalette.of(ctx),
              setSheetState: setSheetState,
            ),
          ),
        ),
      ),
    );
  }

  void _openMobileInspectorSheet(BuildContext context) {
    _flushPendingEdits();
    final c = widget.controller;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: StudioPalette.of(context).panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.84,
        child: StatefulBuilder(
          builder: (ctx, setSheetState) => ListenableBuilder(
            listenable: c,
            builder: (ctx, _) {
              final doc = c.activeStory;
              final assembled = _resolveAssembled(c, doc);
              return _buildInspectorColumn(
                ctx,
                c,
                doc,
                assembled,
                c.strings.zh,
                StudioPalette.of(ctx),
                onTabChangeOverride: (v) {
                  _flushPendingEdits();
                  setState(() => _inspectorTab = v);
                  setSheetState(() {});
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildStories(
    BuildContext context,
    AppController c,
    bool zh,
    StudioPalette palette, {
    StateSetter? setSheetState,
  }) {
    final closeSheetOnPick = setSheetState != null;
    final updateShelf = setSheetState ?? setState;
    final query = _searchCtrl.text.trim().toLowerCase();
    final storyCategories =
        c.stories
            .map((s) => s.category.trim())
            .where((cat) => cat.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final filtered =
        c.stories.where((s) {
          if (_shelfCategoryFilter == '__pinned__' && !s.pinned) return false;
          if (_shelfCategoryFilter.isNotEmpty &&
              _shelfCategoryFilter != '__pinned__' &&
              s.category.trim() != _shelfCategoryFilter) {
            return false;
          }
          if (query.isEmpty) return true;
          return s.title.toLowerCase().contains(query) ||
              s.content.toLowerCase().contains(query) ||
              s.category.toLowerCase().contains(query);
        }).toList()..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return b.updatedAtMs.compareTo(a.updatedAtMs);
        });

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
                const SizedBox(width: 6),
                Text(
                  '${c.stories.length}',
                  style: StudioFonts.monoStyle(
                    size: 11,
                    color: palette.mutedText,
                  ),
                ),
                const Spacer(),
                Tooltip(
                  message: zh
                      ? '导入 .epub / .md / .txt / .story / .scenario / .lorebook'
                      : 'Import .epub / .md / .txt / .story / .scenario / .lorebook',
                  child: IconButton(
                    icon: const Icon(Icons.file_upload_outlined, size: 17),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    onPressed: _importStoryFromFile,
                  ),
                ),
                Tooltip(
                  message: zh ? '粘贴文本导入故事' : 'Paste Text to Import',
                  child: IconButton(
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    onPressed: () {
                      if (closeSheetOnPick && Navigator.canPop(context)) {
                        Navigator.pop(context);
                      }
                      unawaited(_importStoryFromPaste());
                    },
                  ),
                ),
                const SizedBox(width: 2),
                FilledButton.tonalIcon(
                  onPressed: () {
                    _flushPendingEdits();
                    c.createBlankStory(
                      category:
                          _shelfCategoryFilter.isNotEmpty &&
                              _shelfCategoryFilter != '__pinned__'
                          ? _shelfCategoryFilter
                          : '',
                    );
                    if (closeSheetOnPick && Navigator.canPop(context)) {
                      Navigator.pop(context);
                    }
                  },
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
              onChanged: (_) => updateShelf(() {}),
              style: Theme.of(context).textTheme.bodyMedium,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 16),
                suffixIcon: _searchCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: zh ? '清空搜索' : 'Clear search',
                        icon: const Icon(Icons.close_rounded, size: 15),
                        onPressed: () {
                          _searchCtrl.clear();
                          updateShelf(() {});
                        },
                      ),
                hintText: zh ? '搜索故事标题、分类或内容...' : 'Search stories...',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
            ),
          ),
          if (storyCategories.isNotEmpty || c.stories.any((s) => s.pinned)) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  _ShelfFilterChip(
                    label: zh ? '全部' : 'All',
                    selected: _shelfCategoryFilter.isEmpty,
                    onTap: () => updateShelf(() => _shelfCategoryFilter = ''),
                  ),
                  if (c.stories.any((s) => s.pinned))
                    _ShelfFilterChip(
                      label: zh ? '★ 星标' : '★ Starred',
                      selected: _shelfCategoryFilter == '__pinned__',
                      onTap: () => updateShelf(
                        () => _shelfCategoryFilter =
                            _shelfCategoryFilter == '__pinned__'
                            ? ''
                            : '__pinned__',
                      ),
                    ),
                  for (final cat in storyCategories)
                    _ShelfFilterChip(
                      label: cat,
                      selected: _shelfCategoryFilter == cat,
                      onTap: () => updateShelf(
                        () => _shelfCategoryFilter = _shelfCategoryFilter == cat
                            ? ''
                            : cat,
                      ),
                    ),
                ],
              ),
            ),
          ],
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
              children: [
                for (final story in filtered)
                  _StoryShelfTile(
                    key: ValueKey(story.id),
                    story: story,
                    selected: story.id == c.activeStory.id,
                    zh: zh,
                    alwaysShowMenu:
                        closeSheetOnPick || DesktopPlatform.isMobile,
                    onTap: () {
                      _flushPendingEdits();
                      c.selectStory(story.id);
                      if (closeSheetOnPick && Navigator.canPop(context)) {
                        Navigator.pop(context);
                      }
                    },
                    onTogglePin: () => c.toggleStoryPin(story.id),
                    onDuplicate: () {
                      _flushPendingEdits();
                      c.duplicateStory(story.id);
                    },
                    onDelete: () => _deleteStoryWithUndo(story),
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
                      _flushPendingEdits();
                      c.createStoryFromTemplate(tpl);
                      if (closeSheetOnPick && Navigator.canPop(context)) {
                        Navigator.pop(context);
                      }
                      showStudioFeedback(
                        context,
                        zh
                            ? '已创建模板故事「${tpl.title}」，直接点下方「续写故事」试试吧！'
                            : 'Created "${tpl.title}". Click Continue Story to begin!',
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

  void _openIllustration(
    AppController c,
    StoryDocument doc,
    StoryIllustration image,
  ) {
    showStoryArtwork(
      context,
      image: image,
      zh: c.strings.zh,
      isCover: doc.isCover(image),
      loadCloud: c.loadCloudImageBytesById,
      onAction: (action) => _runIllustrationAction(c, doc.id, image.id, action),
    );
  }

  void _runIllustrationAction(
    AppController c,
    String storyId,
    String imageId,
    String action,
  ) {
    if (!_isCurrentStory(c, storyId)) return;
    final image = c.activeStory.illustrations
        .where((item) => item.id == imageId)
        .firstOrNull;
    if (image == null) return;
    switch (action) {
      case 'reference':
        if (!image.isPortrait) return;
        unawaited(
          chooseStudioImageUse(
            context,
            c,
            () => c.readPortrait(storyId, image.id),
          ),
        );
      case 'edit':
        unawaited(_editArt(image));
      case 'move':
        _moveArtToCaret(image.id);
      case 'copy':
        copyImageToClipboard(context, c, () async {
          if (image.isLocal) {
            final file = File(image.imagePath);
            if (await file.exists()) {
              return storyClipboardPng(await file.readAsBytes());
            }
          }
          if (image.isCloud && image.assetHash.isEmpty) {
            final data = await c.loadCloudImageBytesById(image.cloudFileId);
            if (data != null) return storyClipboardPng(data);
          }
          return null;
        });
      case 'cover':
        c.setStoryCoverIllustration(storyId, image.id);
        showStudioFeedback(context, c.strings.zh ? '已设为故事封面' : 'Set as cover');
      case 'unlink':
        c.removeStoryIllustration(storyId, image.id);
    }
  }

  Widget _buildEditorColumn(
    BuildContext context,
    AppController c,
    StoryDocument doc,
    AssembledStoryContext assembled,
    bool zh,
    StudioPalette palette, {
    bool compact = false,
    bool collapseActions = false,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    final fg = Theme.of(context).colorScheme.onSurface;
    final submit = ShortcutBindings(c.workflow.shortcuts)
        .label(ShortcutAction.submit, compact: true);
    final cfg = c.storyConfig;
    final effectiveViewMode = compact && cfg.viewMode == StoryViewMode.split
        ? StoryViewMode.preview
        : cfg.viewMode;
    final showBeginnerGuide = _showBeginnerGuideOverride ?? !compact;
    final metrics = StoryTextMetrics.analyze(c.activeStoryText);
    final selectedChapter = doc.book.chapter(c.activeChapterId);
    final target = selectedChapter?.targetChars ?? cfg.chapterTarget;
    final hasGoal = target > 0 && selectedChapter != null && !doc.adventureMode;
    final goalReached = hasGoal && metrics.effectiveChars >= target;
    final progress = hasGoal
        ? '${metrics.effectiveChars} / $target'
        : '${metrics.effectiveChars}';
    final tok = cfg.backend == StoryEngineBackend.novelAi
        ? '${tokenCount(assembled.estimatedTokens)} / ${tokenCount(c.storyContextBudget(_previewConfig).inputLimit)}'
        : '${assembled.estimatedTokens}';
    final images = storyStripImages(doc, c.activeChapterId);

    return Container(
      color: palette.canvasBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top editorial header
          Container(
            padding: EdgeInsets.fromLTRB(
              compact ? 10 : 18,
              8,
              compact ? 8 : 12,
              8,
            ),
            decoration: BoxDecoration(
              color: palette.panelBg,
              border: Border(bottom: BorderSide(color: palette.hairline)),
            ),
            child: Row(
              children: [
                if (compact) ...[
                  IconButton(
                    icon: const Icon(Icons.menu_book_outlined, size: 19),
                    tooltip: zh ? '故事书架' : 'Stories',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _openMobileShelfSheet(context),
                  ),
                ],
                Expanded(
                  child: TextField(
                    controller: _titleCtrl,
                    onChanged: (_) => _scheduleStoryCommit(_titleCtrl),
                    style: StudioFonts.storyStyle(
                      preset: cfg.fontPreset,
                      size: compact ? 15 : 16,
                      height: 1.3,
                      weight: FontWeight.w700,
                      color: fg,
                    ),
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
                const SizedBox(width: 6),
                // Write / (Split on desktop) / Read Markdown mode switcher
                SizedBox(
                  width: compact ? 106 : 174,
                  child: StudioSegment<StoryViewMode>(
                    compact: compact,
                    items:
                        (compact
                                ? const [
                                    StoryViewMode.edit,
                                    StoryViewMode.preview,
                                  ]
                                : StoryViewMode.values)
                            .map(
                              (m) => (value: m, icon: null, label: m.label(zh)),
                            )
                            .toList(),
                    selected: effectiveViewMode,
                    onChanged: (mode) {
                      _flushPendingEdits();
                      _selectedPreviewText = '';
                      _rememberPosition();
                      final saved =
                          c.storyProgress.positions[c.activeChapterId];
                      c.updateStoryConfig(cfg.copyWith(viewMode: mode));
                      _restorePosition(saved);
                    },
                  ),
                ),
                const SizedBox(width: 6),
                if (compact) ...[
                  IconButton(
                    icon: const Icon(Icons.tune_rounded, size: 19),
                    tooltip: zh ? '记忆、设定集与模型' : 'Context & Model',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _openMobileInspectorSheet(context),
                  ),
                ],
                if (compact || collapseActions) ...[
                  if (!compact) ...[
                    Tooltip(
                      message: zh
                          ? '版本快照 (${doc.snapshots.length})'
                          : 'Snapshots',
                      child: IconButton(
                        icon: const Icon(Icons.history_rounded, size: 17),
                        onPressed: () => _showSnapshotsDialog(context, zh),
                      ),
                    ),
                    Tooltip(
                      message: zh ? '字体、字号与行距排版设置' : 'Typography Settings',
                      child: OutlinedButton(
                        onPressed: () => _showTypographyDialog(context, c, zh),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: const Size(0, 28),
                        ),
                        child: Text(
                          'Aa',
                          style: StudioFonts.storyStyle(
                            preset: cfg.fontPreset,
                            size: 12.5,
                            height: 1.1,
                            weight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                    ),
                    Tooltip(
                      message: zh ? '查看发给 AI 的完整上下文' : 'Preview Context',
                      child: IconButton(
                        icon: const Icon(Icons.visibility_outlined, size: 17),
                        onPressed: () => _showContextPreviewDialog(context, zh),
                      ),
                    ),
                    Tooltip(
                      message: zh
                          ? '导入导出图书 / 与官网交换故事文件'
                          : 'Import or export books / NovelAI story files',
                      child: IconButton(
                        icon: const Icon(Icons.download_outlined, size: 17),
                        onPressed: _openStoryFiles,
                      ),
                    ),
                  ],
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert_rounded, size: 19),
                    padding: EdgeInsets.zero,
                    onSelected: (v) {
                      switch (v) {
                        case 'scripts':
                          unawaited(showStoryScripts(context, c));
                        case 'outline':
                          _showOutlineDialog(context, zh);
                        case 'snapshots':
                          _showSnapshotsDialog(context, zh);
                        case 'rewrite':
                          unawaited(_openRewriteDialog());
                        case 'gallery':
                          unawaited(_openAttachGalleryImageDialog());
                        case 'local_art':
                          unawaited(_pickArt());
                        case 'paste_art':
                          unawaited(_pasteArt());
                        case 'aa':
                          _showTypographyDialog(context, c, zh);
                        case 'copy':
                          unawaited(_copyStoryText());
                        case 'ctx':
                          _showContextPreviewDialog(context, zh);
                        case 'speech':
                          _speak();
                        case 'export':
                          unawaited(_exportStory());
                        case 'story_files':
                          unawaited(_openStoryFiles());
                        case 'paste_import':
                          unawaited(_importStoryFromPaste());
                        case 'guide':
                          setState(
                            () =>
                                _showBeginnerGuideOverride = !showBeginnerGuide,
                          );
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'scripts',
                        child: Text(zh ? '写作脚本' : 'Story scripts'),
                      ),
                      PopupMenuItem(
                        value: 'outline',
                        child: Text(zh ? '文内标题与跳转' : 'Headings'),
                      ),
                      if (compact) ...[
                        PopupMenuItem(
                          value: 'snapshots',
                          child: Text(
                            zh
                                ? '版本快照 (${doc.snapshots.length})'
                                : 'Snapshots (${doc.snapshots.length})',
                          ),
                        ),
                        PopupMenuItem(
                          value: 'rewrite',
                          enabled: !c.isGeneratingStory,
                          child: Text(
                            zh ? 'AI 润色 / 改写段落' : 'AI Rewrite Excerpt',
                          ),
                        ),
                        PopupMenuItem(
                          value: 'local_art',
                          enabled: !c.isGeneratingStory,
                          child: Text(zh ? '从本地插入图片' : 'Insert local images'),
                        ),
                        PopupMenuItem(
                          value: 'paste_art',
                          enabled: !c.isGeneratingStory,
                          child: Text(zh ? '粘贴图片' : 'Paste image'),
                        ),
                        PopupMenuItem(
                          value: 'gallery',
                          child: Text(zh ? '从画廊关联插图' : 'Attach Gallery Image'),
                        ),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          value: 'aa',
                          child: Text(zh ? 'Aa 字体与排版' : 'Typography'),
                        ),
                      ],
                      PopupMenuItem(
                        value: 'copy',
                        child: Text(zh ? '复制全文 Markdown' : 'Copy Story'),
                      ),
                      if (compact)
                        PopupMenuItem(
                          value: 'ctx',
                          child: Text(zh ? '查看上下文预览' : 'Preview Context'),
                        ),
                      PopupMenuItem(
                        value: 'speech',
                        child: Text(zh ? '语音朗读' : 'Text to speech'),
                      ),
                      if (compact) ...[
                        PopupMenuItem(
                          value: 'paste_import',
                          child: Text(zh ? '粘贴文本导入新故事' : 'Paste Text Import'),
                        ),
                        PopupMenuItem(
                          value: 'export',
                          child: Text(
                            c.activeChapterId.isNotEmpty
                                ? (zh ? '导出整本或单章' : 'Export book or chapter')
                                : (zh ? '导出 Markdown' : 'Export'),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'story_files',
                          child: Text(zh ? '与官网交换故事文件' : 'NovelAI story files'),
                        ),
                      ],
                      PopupMenuItem(
                        value: 'guide',
                        child: Text(zh ? '切换新手提示' : 'Toggle Tips'),
                      ),
                    ],
                  ),
                ] else ...[
                  Tooltip(
                    message: zh ? '文内标题与跳转' : 'Headings',
                    child: IconButton(
                      icon: const Icon(
                        Icons.format_list_bulleted_rounded,
                        size: 17,
                      ),
                      onPressed: () => _showOutlineDialog(context, zh),
                    ),
                  ),
                  Tooltip(
                    message: zh
                        ? '版本快照 (${doc.snapshots.length})'
                        : 'Snapshots',
                    child: IconButton(
                      icon: const Icon(Icons.history_rounded, size: 17),
                      onPressed: () => _showSnapshotsDialog(context, zh),
                    ),
                  ),
                  Tooltip(
                    message: zh ? '字体、字号与行距排版设置' : 'Typography Settings',
                    child: OutlinedButton(
                      onPressed: () => _showTypographyDialog(context, c, zh),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 28),
                      ),
                      child: Text(
                        'Aa',
                        style: StudioFonts.storyStyle(
                          preset: cfg.fontPreset,
                          size: 12.5,
                          height: 1.1,
                          weight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: zh ? '写作脚本' : 'Story scripts',
                    icon: const Icon(Icons.code_rounded, size: 17),
                    onPressed: () => showStoryScripts(context, c),
                  ),
                  Tooltip(
                    message: zh ? '复制全文 Markdown' : 'Copy Story',
                    child: IconButton(
                      icon: const Icon(Icons.copy_all_outlined, size: 17),
                      onPressed: _copyStoryText,
                    ),
                  ),
                  Tooltip(
                    message: zh ? '语音朗读' : 'Text to speech',
                    child: IconButton(
                      icon: const Icon(Icons.volume_up_outlined, size: 17),
                      onPressed: _speak,
                    ),
                  ),
                  Tooltip(
                    message: zh ? '查看发给 AI 的完整上下文' : 'Preview Context',
                    child: IconButton(
                      icon: const Icon(Icons.visibility_outlined, size: 17),
                      onPressed: () => _showContextPreviewDialog(context, zh),
                    ),
                  ),
                  Tooltip(
                    message: zh
                        ? '导入导出图书 / 与官网交换故事文件'
                        : 'Import or export books / NovelAI story files',
                    child: IconButton(
                      icon: const Icon(Icons.download_outlined, size: 17),
                      onPressed: _openStoryFiles,
                    ),
                  ),
                  Tooltip(
                    message: zh ? '显示/隐藏新手上手提示' : 'Toggle Beginner Tips',
                    child: IconButton(
                      icon: Icon(
                        showBeginnerGuide
                            ? Icons.lightbulb_rounded
                            : Icons.lightbulb_outline_rounded,
                        size: 17,
                        color: showBeginnerGuide ? primary : null,
                      ),
                      onPressed: () => setState(
                        () => _showBeginnerGuideOverride = !showBeginnerGuide,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          if (MediaQuery.sizeOf(context).height -
                  MediaQuery.viewInsetsOf(context).bottom >=
              435)
            _bookBar(context, c, zh, palette, compact),
          // Compact Markdown formatting bar & live metrics strip
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 18,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              color: palette.sidebarBg,
              border: Border(bottom: BorderSide(color: palette.hairline)),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (effectiveViewMode != StoryViewMode.preview)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MdToolbarButton(
                        label: 'H2',
                        tooltip: zh ? '插入章节标题 (## 标题)' : 'Chapter Heading',
                        onTap: () => _applyMarkdownFormat(
                          prefix: '## ',
                          lineStart: true,
                          placeholder: zh ? '章节标题' : 'Chapter Title',
                        ),
                      ),
                      _MdToolbarButton(
                        label: 'B',
                        bold: true,
                        tooltip: zh ? '加粗 (**文本**)' : 'Bold',
                        onTap: () => _applyMarkdownFormat(
                          prefix: '**',
                          suffix: '**',
                          placeholder: zh ? '强调文本' : 'bold',
                        ),
                      ),
                      _MdToolbarButton(
                        label: 'I',
                        italic: true,
                        tooltip: zh ? '斜体 / 内心独白 (*文本*)' : 'Italic',
                        onTap: () => _applyMarkdownFormat(
                          prefix: '*',
                          suffix: '*',
                          placeholder: zh ? '心理描写' : 'italic',
                        ),
                      ),
                      _MdToolbarButton(
                        label: '❝',
                        tooltip: zh ? '引用 / 行动 (> 文本)' : 'Blockquote',
                        onTap: () => _applyMarkdownFormat(
                          prefix: '> ',
                          lineStart: true,
                          placeholder: zh ? '引用或行动' : 'quote',
                        ),
                      ),
                      _MdToolbarButton(
                        label: '—',
                        tooltip: zh ? '插入场景分隔线 (---)' : 'Scene Divider',
                        onTap: () => _applyMarkdownFormat(
                          prefix: '\n---\n\n',
                          lineStart: true,
                        ),
                      ),
                      _artInsertMenu(c, zh),
                    ],
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.menu_book_rounded, size: 13.5, color: primary),
                      const SizedBox(width: 6),
                      Text(
                        zh ? 'Markdown 沉浸阅读' : 'Markdown Reader',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: palette.mutedText),
                      ),
                      _artInsertMenu(c, zh),
                    ],
                  ),
                Text(
                  zh
                      ? '$progress 字 · ${metrics.paragraphs} 段 · 约 $tok tok · 触发 ${assembled.triggeredLorebook.length} 设定'
                      : '$progress chars · ${metrics.paragraphs} paras · ~$tok tok · ${assembled.triggeredLorebook.length} lore',
                  style: StudioFonts.monoStyle(
                    size: 10.8,
                    color: palette.mutedText,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),

          // Dismissible Beginner Guide Banner
          if (showBeginnerGuide)
            Container(
              margin: EdgeInsets.fromLTRB(
                compact ? 10 : 18,
                10,
                compact ? 10 : 18,
                0,
              ),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: palette.accentSoft,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: primary.withValues(alpha: 0.28)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 16, color: primary),
                  const SizedBox(width: 9),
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
                        const SizedBox(height: 2),
                        Text(
                          compact
                              ? (zh
                                    ? '1. 点左上角书架可切换故事与模板，写几句开头后点底部「续写故事」；2. 点顶栏「写作 / 阅读」切换排版，右上角「⋮」可润色、大纲、快照与导出；3. 点右上角调参图标可管理核心记忆、设定集与自定义 AI。'
                                    : '1. Tap top-left shelf for stories & templates, then tap Continue below; 2. Switch Write/Read at top and use ⋮ for rewrite, outline & export; 3. Tap top-right sliders for Memory, Lorebook & Custom AI.')
                              : (zh
                                    ? '1. 写几句开头（或点左侧一键模板）→ 点下方「续写故事」；2. 支持 Markdown（点右上「双栏 / 阅读」即时排版，点「Aa」切换黑体/宋体/字号）；3. 右侧可填核心记忆、作者注、设定集，也支持切换自定义 AI 流式续写。'
                                    : '1. Write an opening or pick a template and click Continue; 2. Full Markdown Write/Split/Read modes + Aa typography; 3. Use Memory, Author\'s Note, Lorebook, or switch to streaming Custom AI on the right.'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(height: 1.45),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 15),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    onPressed: () =>
                        setState(() => _showBeginnerGuideOverride = false),
                  ),
                ],
              ),
            ),

          if (!c.isGeneratingStory &&
              !_dismissedRecapNotice &&
              c.storyGenerationNote == null &&
              cfg.compressContext &&
              c.activeAiProfile != null &&
              c.activeAiProfile!.baseUrl.trim().isNotEmpty &&
              c.activeAiProfile!.model.trim().isNotEmpty &&
              (cfg.backend != StoryEngineBackend.novelAi || c.isLoggedIn) &&
              (assembled.trimmedPrefix ||
                  (cfg.backend == StoryEngineBackend.novelAi &&
                      cfg.model.usesOpenAiEndpoint &&
                      c
                          .storyContextBudget(_previewConfig)
                          .needsTokenCheck(assembled.estimatedTokens))))
            Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 18),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      c.strings.t(
                        '续写时，超出窗口的早期正文可能发给「${c.activeAiProfile!.name}」精简，可能产生费用。',
                        'Continuing may send omitted passages to ${c.activeAiProfile!.name} for a recap. Charges may apply.',
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: palette.mutedText),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('disable-story-recap'),
                    onPressed: () => c.updateStoryConfig(
                      cfg.copyWith(compressContext: false),
                    ),
                    child: Text(zh ? '关闭精简' : 'Disable recaps'),
                  ),
                  IconButton(
                    tooltip: zh ? '本次隐藏提示' : 'Dismiss',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 15,
                      color: palette.mutedText,
                    ),
                    onPressed: () =>
                        setState(() => _dismissedRecapNotice = true),
                  ),
                ],
              ),
            ),
          if (c.storyGenerationNote case final String note)
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 10 : 18,
                8,
                compact ? 10 : 18,
                0,
              ),
              child: Text(
                note,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: palette.mutedText),
              ),
            ),

          // Error / Subscription hint banner
          if (c.storyError != null)
            Container(
              margin: EdgeInsets.fromLTRB(
                compact ? 10 : 18,
                8,
                compact ? 10 : 18,
                0,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0x22EF4444),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0x66EF4444)),
              ),
              child: ResponsivePair(
                minRowWidth: 420,
                spacing: 8,
                first: Row(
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
                  ],
                ),
                second: c.storyNeedsSubscriptionHint
                    ? Align(
                        alignment: Alignment.centerRight,
                        child: c.aiProfiles.isNotEmpty
                            ? FilledButton.tonal(
                                onPressed: () {
                                  c.updateStoryConfig(
                                    c.storyConfig.copyWith(
                                      backend: StoryEngineBackend.customAi,
                                    ),
                                  );
                                },
                                child: Text(
                                  zh ? '改用自定义 AI 写文' : 'Use Custom AI',
                                ),
                              )
                            : FilledButton.tonal(
                                onPressed: () => c.openSettingsTab(2),
                                child: Text(
                                  zh ? '去配自定义 AI' : 'Add AI Provider',
                                ),
                              ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),

          // Story Illustrations Strip (integrated with Image Studio & Gallery)
          if (images.isNotEmpty)
            Container(
              margin: EdgeInsets.fromLTRB(
                compact ? 10 : 18,
                8,
                compact ? 10 : 18,
                0,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: palette.panelBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.photo_library_outlined,
                        size: 14,
                        color: primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          zh
                              ? '故事插图 (${images.length})'
                              : 'Illustrations (${images.length})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (compact)
                        IconButton(
                          tooltip: zh ? '关联画廊图' : 'Add from Gallery',
                          icon: const Icon(
                            Icons.add_photo_alternate_outlined,
                            size: 16,
                          ),
                          onPressed: _openAttachGalleryImageDialog,
                          visualDensity: VisualDensity.compact,
                        )
                      else
                        TextButton.icon(
                          onPressed: _openAttachGalleryImageDialog,
                          icon: const Icon(
                            Icons.add_photo_alternate_outlined,
                            size: 14,
                          ),
                          label: Text(zh ? '关联画廊图' : 'Add from Gallery'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      IconButton(
                        icon: Icon(
                          _showIllustrationsStrip
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 16,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 24,
                          minHeight: 24,
                        ),
                        onPressed: () => setState(
                          () => _showIllustrationsStrip =
                              !_showIllustrationsStrip,
                        ),
                      ),
                    ],
                  ),
                  if (_showIllustrationsStrip) ...[
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 64,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: images.length,
                        findItemIndexCallback: listIndexById(
                          images.map((item) => item.id),
                        ),
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (ctx, i) {
                          final ill = images[i];
                          final isCover = doc.isCover(ill);
                          void act(String action) =>
                              _runIllustrationAction(c, doc.id, ill.id, action);
                          return _draggableThumbnail(
                            doc,
                            ill,
                            _StoryMenuTarget(
                              menu: PopupMenuButton<String>(
                                onSelected: act,
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'edit',
                                    enabled: !c.isGeneratingStory,
                                    child: Text(
                                      zh ? '位置与大小' : 'Position and size',
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'move',
                                    enabled: !c.isGeneratingStory,
                                    child: Text(zh ? '移到光标处' : 'Move to caret'),
                                  ),
                                  PopupMenuItem(
                                    value: 'copy',
                                    child: Text(zh ? '复制图片' : 'Copy image'),
                                  ),
                                  if (!isCover)
                                    PopupMenuItem(
                                      value: 'cover',
                                      child: Text(zh ? '设为封面' : 'Set Cover'),
                                    ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem(
                                    value: 'unlink',
                                    child: Text(
                                      zh ? '移除关联' : 'Remove',
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              onTap: () => _openIllustration(c, doc, ill),
                              child: Stack(
                                children: [
                                  Container(
                                    width: 64,
                                    height: 64,
                                    decoration: BoxDecoration(
                                      color: palette.elevatedBg,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: isCover
                                            ? primary
                                            : palette.hairline,
                                        width: isCover ? 1.8 : 1,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: StoryArtImage(
                                      image: ill,
                                      zh: zh,
                                      cacheWidth: 640,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  if (isCover)
                                    Positioned(
                                      left: 3,
                                      bottom: 3,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: primary,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          zh ? '封面' : 'Cover',
                                          style: TextStyle(
                                            fontSize: 8.5,
                                            fontWeight: FontWeight.w700,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),

          // Main Story Canvas (Write / Split / Read)
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 10 : 18,
                compact ? 8 : 12,
                compact ? 10 : 18,
                8,
              ),
              child: _withDropHint(
                _buildStoryCanvas(
                  context,
                  c,
                  doc,
                  cfg.copyWith(viewMode: effectiveViewMode),
                  zh,
                  palette,
                ),
                zh,
              ),
            ),
          ),

          // Bottom Action & Guidance Dock
          Container(
            padding: EdgeInsets.fromLTRB(
              compact ? 10 : 18,
              8,
              compact ? 10 : 18,
              11,
            ),
            decoration: BoxDecoration(
              color: palette.panelBg,
              border: Border(top: BorderSide(color: palette.hairline)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!doc.adventureMode && !c.isGeneratingStory) ...[
                  SizedBox(
                    height: 26,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount:
                          kStoryQuickSteeringChips.length +
                          (goalReached ? 1 : 0),
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (ctx, i) {
                        if (goalReached && i == 0) {
                          final last =
                              doc.book.chapters.last.id == c.activeChapterId;
                          return TextButton.icon(
                            key: const ValueKey('chapter-target-next'),
                            onPressed: _nextChapter,
                            icon: Icon(
                              last
                                  ? Icons.post_add_rounded
                                  : Icons.navigate_next_rounded,
                              size: 14,
                            ),
                            label: Text(
                              last && doc.book.chapters.last.closesVolume
                                  ? c.strings.t(
                                      '已达目标 · 开下一卷',
                                      'Goal reached · New volume',
                                    )
                                  : last
                                  ? c.strings.t(
                                      '已达目标 · 开新章',
                                      'Goal reached · New chapter',
                                    )
                                  : c.strings.t(
                                      '已达目标 · 前往下一章',
                                      'Goal reached · Next chapter',
                                    ),
                              style: const TextStyle(fontSize: 11),
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                          );
                        }
                        final chip =
                            kStoryQuickSteeringChips[i - (goalReached ? 1 : 0)];
                        return GestureDetector(
                          onTap: () {
                            _guidanceCtrl.text = chip.guidance;
                            _guidanceCtrl.selection = TextSelection.collapsed(
                              offset: _guidanceCtrl.text.length,
                            );
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: palette.inputBg,
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(color: palette.hairline),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.bolt_rounded,
                                  size: 12,
                                  color: primary,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  zh ? chip.zh : chip.en,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: palette.mutedText,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                TextField(
                  controller: _guidanceCtrl,
                  enabled: !c.isGeneratingStory,
                  onSubmitted: (_) => unawaited(_triggerContinue()),
                  style: StudioFonts.storyStyle(
                    preset: StoryFontPreset.systemSans,
                    size: 13,
                    height: 1.45,
                    color: fg,
                  ),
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
                              ? '可选：用大白话引导下一段剧情（留空则直接自由续写），或点上方快捷指令芯片…'
                              : 'Optional plot guidance (leave blank to continue freely)...'),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        OutlinedButton.icon(
                          onPressed: c.isGeneratingStory || !c.canUndoStory
                              ? null
                              : () {
                                  _flushPendingEdits();
                                  c.undoLastStoryContinuation();
                                  showStudioFeedback(
                                    context,
                                    zh ? '已撤回上一步改动' : 'Undone',
                                  );
                                },
                          icon: const Icon(Icons.undo_rounded, size: 15),
                          label: Text(zh ? '撤回' : 'Undo'),
                        ),
                        if (c.canRedoStory)
                          OutlinedButton.icon(
                            onPressed: c.isGeneratingStory
                                ? null
                                : () {
                                    _flushPendingEdits();
                                    c.redoLastStoryChange();
                                  },
                            icon: const Icon(Icons.redo_rounded, size: 15),
                            label: Text(zh ? '重做' : 'Redo'),
                          ),
                        OutlinedButton.icon(
                          onPressed: c.isGeneratingStory || !c.canRetryStory
                              ? null
                              : () => unawaited(c.retryLastStoryContinuation()),
                          icon: const Icon(Icons.refresh_rounded, size: 15),
                          label: Text(zh ? '重写上段' : 'Retry'),
                        ),
                        if (!compact)
                          OutlinedButton.icon(
                            onPressed: c.isGeneratingStory
                                ? null
                                : () => unawaited(_openRewriteDialog()),
                            icon: const Icon(
                              Icons.auto_fix_high_rounded,
                              size: 15,
                            ),
                            label: Text(zh ? '润色改写' : 'Rewrite'),
                          ),
                        OutlinedButton.icon(
                          onPressed: c.isGeneratingStory
                              ? null
                              : () => _illustrateCurrentScene(),
                          icon: const Icon(Icons.palette_outlined, size: 15),
                          label: Text(zh ? '为本段配图' : 'Illustrate'),
                        ),
                      ],
                    ),
                    if (c.isGeneratingStory)
                      FilledButton.icon(
                        onPressed: c.stopStoryGeneration,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFDC2626),
                          foregroundColor: Colors.white,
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
                          c.canResumeXialong
                              ? (zh ? '接着写' : 'Resume')
                              : compact
                              ? (doc.adventureMode
                                    ? (zh ? '执行行动' : 'Act')
                                    : (zh ? '续写故事' : 'Continue'))
                              : (doc.adventureMode
                                    ? (zh ? '执行行动 ($submit)' : 'Act ($submit)')
                                    : (zh
                                          ? '续写故事 ($submit)'
                                          : 'Continue ($submit)')),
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

  Widget _buildStoryCanvas(
    BuildContext context,
    AppController c,
    StoryDocument doc,
    StoryGenerationConfig cfg,
    bool zh,
    StudioPalette palette,
  ) {
    final fg = Theme.of(context).colorScheme.onSurface;
    final proseStyle = StudioFonts.storyStyle(
      preset: cfg.fontPreset,
      size: cfg.editorFontSize,
      height: cfg.editorLineHeight,
      color: fg,
    );
    final strut = StudioFonts.storyStrut(
      preset: cfg.fontPreset,
      size: cfg.editorFontSize,
      height: cfg.editorLineHeight,
    );

    Widget buildWritePane({required bool centered}) {
      return Container(
        decoration: BoxDecoration(
          color: palette.panelBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (ctx, box) {
            // Compute responsive centered margins directly on TextField so:
            // 1. Clicking/scrolling in side margins still works smoothly,
            // 2. MaterialScrollBehavior draws strictly ONE desktop scrollbar at
            //    the outer right edge instead of double nested scrollbars.
            final hPad = centered
                ? math.max(22.0, (box.maxWidth - 740.0) / 2.0)
                : 20.0;
            return _artWriteTarget(
              doc,
              TextField(
                key: _proseField,
                controller: _contentCtrl,
                contextMenuBuilder: _storyContextMenu,
                scrollController: _editorScrollCtrl,
                onChanged: (_) {
                  _selectedPreviewText = '';
                  _scheduleStoryCommit(_contentCtrl);
                },
                expands: true,
                maxLines: null,
                minLines: null,
                textAlignVertical: TextAlignVertical.top,
                readOnly: c.isGeneratingStory,
                style: proseStyle,
                strutStyle: strut,
                scrollPadding: const EdgeInsets.symmetric(vertical: 40),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: hPad,
                    vertical: 22,
                  ),
                  hintText: zh
                      ? '在这里开始写你的故事（支持 Markdown：# 标题、**加粗**、*斜体*、> 引用、--- 分隔线）…\n\n小提示：点上方「双栏 / 阅读」可即时预览排版效果，选中段落点「为本段配图」可直接生成插图提示词！'
                      : 'Begin writing your story (Markdown supported: # Heading, **bold**, *italic*, > quote, --- divider)…',
                  hintStyle: proseStyle.copyWith(color: palette.mutedText),
                ),
              ),
            );
          },
        ),
      );
    }

    Widget buildMarkdownPane() {
      final positions = storyArtPositions(doc, c.activeChapterId);
      return Container(
        decoration: BoxDecoration(
          color: palette.panelBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _contentCtrl,
          builder: (ctx, val, _) => StoryMarkdownView(
            key: _markdownView,
            storyId: doc.id,
            onDropIllustration: c.isGeneratingStory
                ? null
                : (id, offset) => _moveArtToOffset(id, offset),
            content: val.text,
            illustrations: positions,
            illustrationBuilder: (position) => StoryInlineArt(
              storyId: doc.id,
              onEdit: c.isGeneratingStory
                  ? null
                  : () => _editArt(position.image),
              onMove: c.isGeneratingStory
                  ? null
                  : () => _moveArtToCaret(position.image.id),
              onResize: c.isGeneratingStory
                  ? null
                  : (width) => _resizeArt(position.image.id, width),
              position: position,
              zh: zh,
              loadCloud: c.loadCloudImageBytesById,
              onTap: () => _openIllustration(c, doc, position.image),
            ),
            fontPreset: cfg.fontPreset,
            fontSize: cfg.editorFontSize,
            lineHeight: cfg.editorLineHeight,
            adventureMode: doc.adventureMode,
            zh: zh,
            scrollController: _previewScrollCtrl,
            isStreaming: c.isGeneratingStory,
            onSelectionChanged: (text) => _selectedPreviewText = text,
          ),
        ),
      );
    }

    return switch (cfg.viewMode) {
      StoryViewMode.edit => buildWritePane(centered: true),
      StoryViewMode.preview => buildMarkdownPane(),
      StoryViewMode.split => Row(
        children: [
          Expanded(child: buildWritePane(centered: false)),
          const SizedBox(width: 10),
          Expanded(child: buildMarkdownPane()),
        ],
      ),
    };
  }

  Widget _buildInspectorColumn(
    BuildContext context,
    AppController c,
    StoryDocument doc,
    AssembledStoryContext assembled,
    bool zh,
    StudioPalette palette, {
    ValueChanged<int>? onTabChangeOverride,
  }) {
    final triggeredIds = assembled.triggeredLorebook.map((e) => e.id).toSet();

    return Material(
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
              onChanged:
                  onTabChangeOverride ??
                  (v) {
                    _flushPendingEdits();
                    setState(() => _inspectorTab = v);
                  },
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
              _ => _buildModelParamsTab(context, c, assembled, zh, palette),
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
    final fg = Theme.of(context).colorScheme.onSurface;
    final chapter =
        doc.book.chapter(c.activeChapterId) ?? doc.book.chapters.last;
    final scoped =
        c.activeChapterId.isNotEmpty ||
        doc.book.chapters.length > 1 ||
        chapter.memory != null ||
        chapter.authorsNote != null;
    final fieldStyle = StudioFonts.storyStyle(
      preset: StoryFontPreset.systemSans,
      size: 13,
      height: 1.55,
      color: fg,
    );
    final fieldStrut = StudioFonts.storyStrut(
      preset: StoryFontPreset.systemSans,
      size: 13,
      height: 1.55,
    );

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        StudioSwitchRow(
          label: zh ? '互动文字冒险模式 (RPG)' : 'Text Adventure Mode',
          subtitle: zh
              ? '开启后底部变为「行动输入」，AI 自动扮演主持人演绎结果'
              : 'Turns guidance bar into player actions (> Action)',
          value: doc.adventureMode,
          onChanged: (v) {
            _flushPendingEdits();
            c.updateActiveStory(
              c.activeStory.copyWith(adventureMode: v),
              immediatePersist: true,
            );
          },
        ),
        const SizedBox(height: 10),
        Text(
          zh ? '故事分类标签' : 'Story Category',
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final cat
                in (zh
                    ? const ['轻小说', '奇幻', '日常', '科幻', '悬疑', '互动 RPG']
                    : const [
                        'Light Novel',
                        'Fantasy',
                        'Slice of Life',
                        'Sci-Fi',
                        'Mystery',
                        'Text RPG',
                      ]))
              ChoiceChip(
                label: Text(cat),
                selected: doc.category == cat,
                onSelected: (sel) =>
                    c.updateStoryCategory(doc.id, sel ? cat : ''),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: c.isGeneratingStory ? null : _pickArt,
                icon: const Icon(Icons.folder_open_outlined, size: 15),
                label: Text(zh ? '从本地选择' : 'Local files'),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: c.isGeneratingStory ? null : _pasteArt,
                icon: const Icon(Icons.content_paste_rounded, size: 15),
                label: Text(zh ? '粘贴图片' : 'Paste image'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _openAttachGalleryImageDialog,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 15),
                label: Text(zh ? '关联画廊插图' : 'Attach Art'),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _illustrateCurrentScene(setAsCover: true),
                icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                label: Text(zh ? 'AI 生成封面' : 'Gen Cover'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (scoped) ...[
          OutlinedButton.icon(
            onPressed: c.isGeneratingStory
                ? null
                : () => _bookSettings(chapter.id),
            icon: const Icon(Icons.edit_note_rounded, size: 16),
            label: Text(
              c.activeChapterId.isEmpty
                  ? (zh ? '末章摘要与设置' : 'Final chapter settings')
                  : (zh ? '编辑本章摘要与设置' : 'Edit chapter settings'),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Text(
          scoped
              ? (zh ? '全书核心记忆' : 'Book memory')
              : (zh ? '核心记忆 (Memory)' : 'Memory'),
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (chapter.memory != null)
          Text(
            zh
                ? '续写时将使用章节独立记忆。'
                : 'Chapter memory overrides this for continuations.',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: Theme.of(context).colorScheme.primary),
          ),
        const SizedBox(height: 4),
        Text(
          zh ? '放在上下文最顶部，写故事背景、主角身份、当前主线目标——防止 AI 写着写着忘掉设定。' : 'Pinned at the top of context: world, protagonist, and current goal.',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: palette.mutedText, height: 1.4),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _memoryCtrl,
          onChanged: (_) => _scheduleStoryCommit(_memoryCtrl),
          onTapOutside: (_) => _flushPendingEdits(),
          minLines: 4,
          maxLines: 8,
          style: fieldStyle,
          strutStyle: fieldStrut,
          decoration: InputDecoration(
            hintText: zh
                ? '[ 题材: 奇幻轻小说; 主角: ...; 背景: ... ]'
                : '[ Genre: Fantasy; Protagonist: ... ]',
          ),
        ),
        const SizedBox(height: 16),
        Text(
          scoped
              ? (zh ? '全书作者注 / 文风控制' : 'Book author’s note')
              : (zh ? '作者注 / 文风控制 (Author\'s Note)' : 'Author\'s Note'),
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (chapter.authorsNote != null)
          Text(
            zh
                ? '续写时将使用章节独立作者注。'
                : 'The chapter note overrides this for continuations.',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: Theme.of(context).colorScheme.primary),
          ),
        const SizedBox(height: 4),
        Text(
          zh ? '紧贴最新剧情插入，最适合控制当下的氛围、语气和节奏。点下方标签即可一键套用：' : 'Injected near the bottom of your story to strongly steer tone & pacing:',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: palette.mutedText, height: 1.4),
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
                  style: Theme.of(context).textTheme.labelSmall,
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
          onChanged: (_) => _scheduleStoryCommit(_authorsNoteCtrl),
          onTapOutside: (_) => _flushPendingEdits(),
          minLines: 3,
          maxLines: 6,
          style: fieldStyle,
          strutStyle: fieldStrut,
          decoration: InputDecoration(
            hintText: zh
                ? '[ 文风: 画面感强、对话自然生动、氛围温馨 ]'
                : '[ Style: vivid imagery, natural dialogue ]',
          ),
        ),
      ],
    );
  }

  void _runLoreAction(
    BuildContext inspector,
    AppController c,
    String storyId,
    String entryId,
    String action,
  ) {
    // A duplicate story can contain the same entry IDs as its source.
    if (!_isCurrentStory(c, storyId)) return;
    final entry = c.activeStory.lorebook
        .where((e) => e.id == entryId)
        .firstOrNull;
    if (entry == null) return;
    final zh = c.strings.zh;
    switch (action) {
      case 'up':
      case 'down':
        final from = c.activeStory.lorebook.indexOf(entry);
        c.moveLorebookEntry(
          storyId,
          entry.id,
          from + (action == 'up' ? -1 : 1),
        );
      case 'edit':
        _openLorebookEditor(existing: entry);
      case 'delete':
        final savedEntry = entry;
        final savedIndex = c.activeStory.lorebook.indexOf(entry);
        final savedPortraits = c.activeStory.portraitsFor(entry.id).toList();
        c.deleteLorebookEntry(entry.id);
        showDeleteUndo(
          context,
          name: savedEntry.name,
          zh: zh,
          onUndo: () {
            if (!mounted || !_isCurrentStory(c, storyId)) return;
            final cur = c.activeStory;
            final nextLore = List<LorebookEntry>.from(cur.lorebook);
            if (!nextLore.any((e) => e.id == savedEntry.id)) {
              nextLore.insert(savedIndex.clamp(0, nextLore.length), savedEntry);
            }
            final nextDeleted = Map<String, int>.from(cur.deletedIllustrations);
            final restoredPortraits = <StoryIllustration>[];
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            for (final p in savedPortraits) {
              final tombstone = nextDeleted.remove(p.id) ?? 0;
              if (!cur.illustrations.any((i) => i.id == p.id)) {
                restoredPortraits.add(
                  p.copyWith(
                    updatedAtMs: math.max(
                      nowMs,
                      math.max(p.updatedAtMs, tombstone) + 1,
                    ),
                  ),
                );
              }
            }
            c.updateActiveStory(
              cur.copyWith(
                lorebook: nextLore,
                illustrations: restoredPortraits.isEmpty
                    ? null
                    : [...cur.illustrations, ...restoredPortraits],
                deletedIllustrations: nextDeleted,
                updatedAtMs: math.max(nowMs, cur.updatedAtMs + 1),
              ),
              immediatePersist: true,
            );
          },
        );
      case 'illustrate':
        _flushPendingEdits();
        final route = ModalRoute.of(inspector);
        if (route is ModalBottomSheetRoute && route.isCurrent) {
          Navigator.of(inspector).pop();
        }
        c.sendLorebookEntryToImageStudio(entry);
        showStudioFeedback(
          context,
          zh
              ? '已将设定「${entry.name}」送入生图台 AI 转换'
              : 'Sent "${entry.name}" to Image Studio',
        );
      case 'snippet':
        c.saveLorebookEntryToSnippets(entry);
        showStudioFeedback(
          context,
          zh ? '已将「${entry.name}」存入词块库' : 'Saved "${entry.name}" to Snippets',
        );
    }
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
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => _openLorebookEditor(),
                    icon: const Icon(Icons.add_rounded, size: 15),
                    label: Text(zh ? '新增词条' : 'New Lore'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openImportSnippetToLorebookDialog,
                    icon: const Icon(Icons.widgets_outlined, size: 14),
                    label: Text(zh ? '从词库导入' : 'From Library'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _openStoryFiles(loreOnly: true),
                    icon: const Icon(Icons.import_export_rounded, size: 14),
                    label: Text(zh ? '设定集文件' : 'Lorebook files'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _extractingLore
                        ? null
                        : _extractLorebookFromStory,
                    icon: _extractingLore
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_fix_high_rounded, size: 14),
                    label: Text(zh ? 'AI 提取设定' : 'AI Extract'),
                  ),
                  if (doc.lorebook.length > 1)
                    PopupMenuButton<String>(
                      key: const ValueKey('lore-sort'),
                      tooltip: zh ? '排序' : 'Sort',
                      icon: const Icon(Icons.sort_rounded, size: 18),
                      onSelected: (value) => c.sortLorebook(
                        doc.id,
                        alwaysFirst: value == 'always',
                        descending: value == 'desc',
                      ),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'asc',
                          child: Text(zh ? '名称升序' : 'Name ascending'),
                        ),
                        PopupMenuItem(
                          value: 'desc',
                          child: Text(zh ? '名称降序' : 'Name descending'),
                        ),
                        PopupMenuItem(
                          value: 'always',
                          child: Text(zh ? '常驻词条优先' : 'Always active first'),
                        ),
                      ],
                    ),
                ],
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
              : ReorderableListView.builder(
                  key: ValueKey('lore-list-${doc.id}'),
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  buildDefaultDragHandles: false,
                  itemCount: doc.lorebook.length,
                  onReorderItem: (from, to) =>
                      c.moveLorebookEntry(doc.id, doc.lorebook[from].id, to),
                  proxyDecorator: (child, index, animation) =>
                      Material(type: MaterialType.transparency, child: child),
                  itemBuilder: (ctx, i) {
                    final entry = doc.lorebook[i];
                    final portraits = doc.portraitsFor(entry.id).toList();
                    final active = triggeredIds.contains(entry.id);
                    void act(String action) =>
                        _runLoreAction(context, c, doc.id, entry.id, action);
                    final card = Container(
                      margin: const EdgeInsets.only(bottom: 8),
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
                              if (doc.lorebook.length > 1)
                                ReorderableDragStartListener(
                                  key: ValueKey('lore-drag-${entry.id}'),
                                  index: i,
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.grab,
                                    child: Tooltip(
                                      message: zh ? '拖动排序' : 'Drag to reorder',
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          0,
                                          6,
                                          6,
                                          6,
                                        ),
                                        child: Icon(
                                          Icons.drag_indicator_rounded,
                                          size: 17,
                                          color: palette.mutedText,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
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
                                      fontFamily: StudioFonts.ui,
                                      fontFamilyFallback:
                                          StudioFonts.cjkFallback,
                                      fontSize: 10.5,
                                      color: Color(0xFF4ADE80),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              Tooltip(
                                message: entry.enabled
                                    ? (zh
                                          ? '已启用（点击停用）'
                                          : 'Enabled (tap to disable)')
                                    : (zh
                                          ? '已停用（点击启用）'
                                          : 'Disabled (tap to enable)'),
                                child: Transform.scale(
                                  scale: 0.72,
                                  child: Switch(
                                    value: entry.enabled,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    onChanged: (v) => c.upsertLorebookEntry(
                                      entry.copyWith(enabled: v),
                                    ),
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
                                onPressed: () => act('edit'),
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
                                onPressed: () => act('delete'),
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
                                ?.copyWith(height: 1.45),
                          ),
                          if (portraits.isNotEmpty)
                            _portraitStrip(c, doc, entry, portraits),
                          const SizedBox(height: 7),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                avatar: const Icon(
                                  Icons.palette_outlined,
                                  size: 13,
                                ),
                                label: Text(
                                  zh ? '去生图画立绘' : 'Illustrate',
                                  style: const TextStyle(fontSize: 10.5),
                                ),
                                onPressed: () => act('illustrate'),
                              ),
                              _portraitMenu(c, doc.id, entry),
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                avatar: const Icon(
                                  Icons.widgets_outlined,
                                  size: 13,
                                ),
                                label: Text(
                                  zh ? '存为词块' : 'Save Snippet',
                                  style: const TextStyle(fontSize: 10.5),
                                ),
                                onPressed: () => act('snippet'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                    return _StoryMenuTarget(
                      key: ValueKey(entry.id),
                      menu: PopupMenuButton<String>(
                        onSelected: act,
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text(zh ? '编辑词条' : 'Edit Entry'),
                          ),
                          if (i > 0)
                            PopupMenuItem(
                              value: 'up',
                              child: Text(zh ? '上移' : 'Move up'),
                            ),
                          if (i + 1 < doc.lorebook.length)
                            PopupMenuItem(
                              value: 'down',
                              child: Text(zh ? '下移' : 'Move down'),
                            ),
                          PopupMenuItem(
                            value: 'illustrate',
                            child: Text(zh ? '去生图画立绘' : 'Illustrate'),
                          ),
                          PopupMenuItem(
                            value: 'snippet',
                            child: Text(zh ? '存为词块' : 'Save Snippet'),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(
                              zh ? '删除词条' : 'Delete Entry',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                      child: card,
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
    AssembledStoryContext assembled,
    bool zh,
    StudioPalette palette,
  ) {
    final cfg = c.storyConfig;
    final primary = Theme.of(context).colorScheme.primary;
    final activeProfile = c.activeAiProfile;
    final isModelUnlocked = c.canUseStoryModel;
    final chapter = c.activeStory.book.chapter(c.activeChapterId);
    final override = chapter?.targetChars;
    final activeTarget = override ?? cfg.chapterTarget;
    final targetApplies = chapter != null && !c.activeStory.adventureMode;
    final chosen = cfg.maxLength <= 100
        ? 80
        : (cfg.maxLength >= 240 ? 280 : 160);
    int displayLength(int preset) => chosen == preset ? cfg.maxLength : preset;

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
          StoryContextMeter(
            key: const ValueKey('story-context-meter'),
            controller: c,
            assembled: assembled,
            config: _previewConfig,
          ),
          const SizedBox(height: 8),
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
                                color: isModelUnlocked(model)
                                    ? const Color(0x224ADE80)
                                    : palette.panelBg,
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: isModelUnlocked(model)
                                      ? const Color(0x884ADE80)
                                      : palette.hairline,
                                ),
                              ),
                              child: Text(
                                isModelUnlocked(model)
                                    ? (zh ? '✓ 可用' : '✓ Ready')
                                    : model.tierHint,
                                style: StudioFonts.monoStyle(
                                  size: 10,
                                  color: isModelUnlocked(model)
                                      ? const Color(0xFF4ADE80)
                                      : palette.mutedText,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${model.desc(zh)}\n${zh ? "模型上限" : "Model limit"} ${tokenCount(model.maxContextTokens)} tokens',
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
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Text(
                            zh ? '当前接口（支持流式输出）' : 'Active Provider (Streaming)',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: palette.mutedText),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () =>
                                c.selectDestination(AppDestination.settings),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(zh ? '管理' : 'Manage'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (c.aiProfiles.length > 1)
                        DropdownButtonFormField<String>(
                          initialValue: activeProfile.id,
                          isExpanded: true,
                          decoration: const InputDecoration(isDense: true),
                          items: [
                            for (final p in c.aiProfiles)
                              DropdownMenuItem(
                                value: p.id,
                                child: Text(
                                  '${p.name} · ${p.model}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (id) {
                            if (id != null) c.selectAiProfile(id);
                          },
                        )
                      else ...[
                        Text(
                          activeProfile.name,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${activeProfile.model} · ${activeProfile.protocol.name.toUpperCase()}',
                          style: StudioFonts.monoStyle(
                            size: 11,
                            color: palette.mutedText,
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        zh
                            ? '已自动过滤思考型模型（Gemini / DeepSeek R1 / Claude）的内心推理内容，仅向正文写入纯故事文本。'
                            : 'Reasoning/thinking blocks are automatically stripped so only story prose enters your document.',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: palette.mutedText, height: 1.35),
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
            for (final preset in [80, 160, 280])
              (
                value: preset,
                icon: null,
                label:
                    '${switch (preset) {
                      80 => zh ? '短' : 'Short',
                      160 => zh ? '中' : 'Med',
                      _ => zh ? '长' : 'Long',
                    }} (${displayLength(preset)})',
              ),
          ],
          selected: chosen,
          onChanged: (v) => c.updateStoryConfig(cfg.copyWith(maxLength: v)),
        ),
        const SizedBox(height: 16),
        ChapterTargetField(
          key: const ValueKey('chapter-target-default'),
          app: c,
          value: cfg.chapterTarget,
          onChanged: (n) =>
              c.updateStoryConfig(c.storyConfig.copyWith(chapterTarget: n)),
        ),
        if (!targetApplies && cfg.chapterTarget > 0)
          Text(
            c.strings.t(
              '当前模式不使用字数目标。切换到「分章节」并关闭冒险模式后生效。',
              'To use chapter targets, switch to Chapter mode with adventure mode off.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          )
        else if (targetApplies && override != null)
          Text(
            c.strings.t(
              override == 0 ? '本章单独设置为不限制字数。' : '本章单独设置为约 $override 字，优先于默认值。',
              override == 0
                  ? 'This chapter has no target.'
                  : 'This chapter overrides the default with a target of $override characters.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (targetApplies &&
            activeTarget > 0 &&
            _previewConfig.maxLength < c.storyContextBudget(cfg).reservedOutput)
          Text(
            c.strings.t(
              '已按本章剩余字数缩短本次续写，预留 ${_previewConfig.maxLength} tokens。',
              'Shorter turn near the chapter target. Prose budget of ${_previewConfig.maxLength} tokens.',
            ),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: primary),
          ),
        const SizedBox(height: 12),
        StudioSwitchRow(
          label: zh ? '按续写标题分章' : 'Split at generated headings',
          subtitle: zh ? '分章节续写后，按独立成行的「第二章」「Chapter 2」或「## 章名」自动分章，普通换行留在本章。' : 'In chapter mode, start a new chapter at a standalone heading such as “Chapter 2” or “## Title”.',
          value: cfg.splitGeneratedHeadings,
          onChanged: (v) =>
              c.updateStoryConfig(cfg.copyWith(splitGeneratedHeadings: v)),
        ),
        if (activeProfile != null) ...[
          const SizedBox(height: 12),
          StudioSwitchRow(
            key: const ValueKey('compress-story-context'),
            label: zh ? '用外置 AI 精简前文' : 'Summarize with custom AI',
            subtitle: zh
                ? '续写时把超出窗口的早期正文发给「${activeProfile.name}」生成摘要，可能产生费用。仅本次会话缓存，原稿不变。'
                : 'When continuing, send omitted passages to ${activeProfile.name} for a recap. Charges may apply. Cached for this session only. The manuscript stays intact.',
            value: cfg.compressContext,
            onChanged: (v) =>
                c.updateStoryConfig(cfg.copyWith(compressContext: v)),
          ),
        ],
        if (cfg.backend == StoryEngineBackend.novelAi) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('advanced-story-settings'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => StoryAdvancedSettings(controller: c),
            ),
            icon: const Icon(Icons.tune_rounded, size: 16),
            label: Text(
              cfg.model.usesOpenAiEndpoint
                  ? (zh ? '上下文、系统提示与词元偏置' : 'Context, system prompt and bias')
                  : (zh ? '上下文、短语偏置与禁词' : 'Context, phrase bias and bans'),
            ),
          ),
        ],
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
            if (cfg.backend == StoryEngineBackend.novelAi) ...[
              _ParamSliderRow(
                label: 'Top-K',
                valueLabel: '${cfg.topK}',
                value: cfg.topK.toDouble().clamp(0, 200),
                min: 0,
                max: 200,
                divisions: 200,
                onChanged: (v) =>
                    c.updateStoryConfig(cfg.copyWith(topK: v.round())),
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
              if (!cfg.model.usesOpenAiEndpoint) ...[
                _ParamSliderRow(
                  label: 'Tail Free Sampling',
                  valueLabel: cfg.tailFreeSampling.toStringAsFixed(2),
                  value: cfg.tailFreeSampling.clamp(0, 1),
                  min: 0,
                  max: 1,
                  divisions: 100,
                  onChanged: (v) =>
                      c.updateStoryConfig(cfg.copyWith(tailFreeSampling: v)),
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
                  onChanged: (v) => c.updateStoryConfig(
                    cfg.copyWith(generateUntilSentence: v),
                  ),
                ),
              ],
            ],
          ],
        ),
      ],
    );
  }
}

class _MdToolbarButton extends StatefulWidget {
  const _MdToolbarButton({
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.bold = false,
    this.italic = false,
  });

  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final bool bold;
  final bool italic;

  @override
  State<_MdToolbarButton> createState() => _MdToolbarButtonState();
}

class _MdToolbarButtonState extends State<_MdToolbarButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final fg = Theme.of(context).colorScheme.onSurface;
    return Tooltip(
      message: widget.tooltip,
      child: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: Container(
              height: 24,
              constraints: const BoxConstraints(minWidth: 26),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _hovered
                    ? palette.hoverBg
                    : palette.hoverBg.withValues(alpha: 0.0),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                widget.label,
                style: TextStyle(
                  fontFamily: StudioFonts.ui,
                  fontFamilyFallback: StudioFonts.cjkFallback,
                  fontSize: 11.5,
                  fontWeight: widget.bold ? FontWeight.w800 : FontWeight.w600,
                  fontStyle: widget.italic
                      ? FontStyle.italic
                      : FontStyle.normal,
                  color: _hovered ? fg : palette.mutedText,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShelfFilterChip extends StatelessWidget {
  const _ShelfFilterChip({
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
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? palette.accentSoft : palette.inputBg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: selected ? primary : palette.hairline),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? primary : palette.mutedText,
          ),
        ),
      ),
    );
  }
}

/// Only wrap individual cards, leaving text selection and scrolling intact.
class _StoryMenuTarget extends StatelessWidget {
  const _StoryMenuTarget({
    super.key,
    required this.menu,
    required this.child,
    this.onTap,
  });

  final PopupMenuButton<String> menu;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    void open(Offset point) => showButtonMenuAt(context, point, menu);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onSecondaryTapUp: (details) => open(details.globalPosition),
      onLongPressStart: (details) => open(details.globalPosition),
      child: child,
    );
  }
}

class _StoryShelfTile extends StatefulWidget {
  const _StoryShelfTile({
    super.key,
    required this.story,
    required this.selected,
    required this.zh,
    required this.onTap,
    required this.onTogglePin,
    required this.onDuplicate,
    required this.onDelete,
    this.alwaysShowMenu = false,
  });

  final StoryDocument story;
  final bool selected;
  final bool zh;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final bool alwaysShowMenu;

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
    final count = StoryTextMetrics.analyze(widget.story.content).effectiveChars;
    final artCount = widget.story.bookImages.length;
    final cover = widget.story.coverIllustration;
    final coverPath = cover != null && cover.isLocal
        ? cover.imagePath
        : widget.story.coverImagePath;
    final menu = PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      iconSize: 17,
      icon: Icon(Icons.more_vert_rounded, size: 17, color: palette.mutedText),
      onSelected: (v) {
        if (v == 'pin') widget.onTogglePin();
        if (v == 'dup') widget.onDuplicate();
        if (v == 'del') widget.onDelete();
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'pin',
          child: Text(
            widget.story.pinned
                ? (widget.zh ? '取消星标' : 'Unstar')
                : (widget.zh ? '星标置顶' : 'Star'),
          ),
        ),
        PopupMenuItem(
          value: 'dup',
          child: Text(widget.zh ? '复制故事' : 'Duplicate'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'del',
          child: Text(
            widget.zh ? '删除故事' : 'Delete',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: _StoryMenuTarget(
          menu: menu,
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
                if (coverPath.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: Image.file(
                      File(coverPath),
                      key: ValueKey('shelf-cover-${widget.story.id}'),
                      width: 28,
                      height: 36,
                      fit: BoxFit.cover,
                      cacheWidth: 128,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (widget.story.pinned) ...[
                            Icon(Icons.star_rounded, size: 12, color: primary),
                            const SizedBox(width: 3),
                          ],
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
                                  fontFamily: StudioFonts.ui,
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
                        '${widget.story.category.isNotEmpty ? "${widget.story.category} · " : ""}$count ${widget.zh ? "字" : "chars"} · ${widget.story.lorebook.length} ${widget.zh ? "设定" : "lore"}${artCount > 0 ? " · $artCount${widget.zh ? "图" : " art"}" : ""}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: palette.mutedText, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                if (widget.alwaysShowMenu)
                  menu
                else if (_hovered || widget.selected) ...[
                  IconButton(
                    icon: Icon(
                      widget.story.pinned
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      size: 14,
                      color: widget.story.pinned ? primary : null,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    tooltip: widget.zh ? '星标置顶' : 'Star',
                    onPressed: widget.onTogglePin,
                  ),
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
              style: StudioFonts.monoStyle(
                size: 11,
                color: Theme.of(context).colorScheme.onSurface,
                height: 1.2,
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

class _StorySnapshotsDialog extends StatefulWidget {
  const _StorySnapshotsDialog({
    required this.controller,
    required this.zh,
    required this.hostContext,
  });

  final AppController controller;
  final bool zh;
  final BuildContext hostContext;

  @override
  State<_StorySnapshotsDialog> createState() => _StorySnapshotsDialogState();
}

class _StorySnapshotsDialogState extends State<_StorySnapshotsDialog> {
  final TextEditingController _labelCtrl = TextEditingController();

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = widget.zh;
    return ListenableBuilder(
      listenable: c,
      builder: (ctx, _) {
        final doc = c.activeStory;
        final palette = StudioPalette.of(ctx);
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          title: Text(zh ? '版本快照与历史回溯' : 'Story Snapshots'),
          content: SizedBox(
            width: 480,
            height: 360,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ResponsivePair(
                  minRowWidth: 320,
                  spacing: 8,
                  first: TextField(
                    controller: _labelCtrl,
                    decoration: InputDecoration(
                      hintText: zh
                          ? '快照备注（可选，如：第一章初稿）'
                          : 'Snapshot label (optional)',
                    ),
                  ),
                  second: FilledButton.icon(
                    onPressed: () {
                      c.createStorySnapshot(label: _labelCtrl.text);
                      _labelCtrl.clear();
                      if (widget.hostContext.mounted) {
                        showStudioFeedback(
                          widget.hostContext,
                          zh ? '已保存当前故事快照' : 'Snapshot saved',
                        );
                      }
                    },
                    icon: const Icon(Icons.bookmark_add_outlined, size: 15),
                    label: Text(zh ? '保存快照' : 'Save'),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: doc.snapshots.isEmpty
                      ? Center(
                          child: Text(
                            zh ? '还没有历史快照。重大剧情分支前点上方「保存快照」，随时可一键回滚。' : 'No snapshots yet. Save one before major plot branches.',
                            textAlign: TextAlign.center,
                            style: Theme.of(ctx).textTheme.bodySmall
                                ?.copyWith(color: palette.mutedText),
                          ),
                        )
                      : ListView.separated(
                          itemCount: doc.snapshots.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (ctx, i) {
                            final snap = doc.snapshots[i];
                            final chars = StoryTextMetrics.analyze(snap.content)
                                .effectiveChars;
                            return Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: palette.elevatedBg,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: palette.hairline),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          snap.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(ctx)
                                              .textTheme
                                              .labelLarge
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '$chars ${zh ? "字" : "chars"}',
                                          style: Theme.of(ctx)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                color: palette.mutedText,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  OutlinedButton(
                                    onPressed: () {
                                      c.restoreStorySnapshot(snap.id);
                                      Navigator.pop(ctx);
                                      if (widget.hostContext.mounted) {
                                        showStudioFeedback(
                                          widget.hostContext,
                                          zh
                                              ? '已恢复快照「${snap.label}」（可点撤回还原）'
                                              : 'Restored "${snap.label}"',
                                        );
                                      }
                                    },
                                    child: Text(zh ? '恢复' : 'Restore'),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 16,
                                    ),
                                    onPressed: () =>
                                        c.deleteStorySnapshot(snap.id),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '关闭' : 'Close'),
            ),
          ],
        );
      },
    );
  }
}
