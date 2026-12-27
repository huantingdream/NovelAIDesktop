import 'package:flutter/foundation.dart' show mapEquals;
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/story_models.dart';
import '../../core/services/story_book_actions.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/action_menu_region.dart';
import '../../shared/widgets/studio_controls.dart';

part 'story_book_dialogs.dart';
part 'story_book_drag.dart';

class StoryBookPanel extends StatefulWidget {
  const StoryBookPanel({
    super.key,
    required this.story,
    required this.zh,
    required this.busy,
    required this.chapterId,
    required this.onSelect,
    required this.onChange,
    required this.onSplit,
    required this.onSettings,
  });

  final StoryDocument story;
  final bool zh;
  final bool busy;
  final String chapterId;
  final ValueChanged<String> onSelect;
  final void Function(StoryBook book, String selectedId) onChange;
  final VoidCallback onSplit;
  final ValueChanged<String> onSettings;

  @override
  State<StoryBookPanel> createState() => _BookPanelState();
}

class _BookPanelState extends State<StoryBookPanel> {
  final _scroll = ScrollController();
  final _collapsed = <String>{};
  final _counts = <String, ({String text, int count})>{};
  EdgeDraggingAutoScroller? _auto;
  late StoryBook _book = widget.story.book;
  bool _reveal = true;
  StoryBookActions get _actions => StoryBookActions(_book);
  String t(String zh, String en) => widget.zh ? zh : en;
  String get _loose => t('未分卷', 'Ungrouped');

  String _name(StoryChapter chapter, int index) {
    if (chapter.title.trim().isNotEmpty) return chapter.title;
    if (index == 0 && _book.chapters.length > 1 && chapter.volumeId.isEmpty) {
      return t('前言', 'Preface');
    }
    return t('第 ${index + 1} 章', 'Chapter ${index + 1}');
  }

  String _total(int n, int chars) =>
      t('$n 章 · $chars 字', '$n ch. · $chars chars');

  @override
  void didUpdateWidget(covariant StoryBookPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.story != widget.story) _book = widget.story.book;
    if (oldWidget.story.id != widget.story.id) {
      _collapsed.clear();
      _counts.clear();
      _reveal = true;
    }
    if (widget.chapterId != oldWidget.chapterId) {
      _collapsed.remove(_book.chapter(widget.chapterId)?.volumeId);
      _reveal = true;
    }
  }

  @override
  void dispose() {
    _auto?.stopAutoScroll();
    _scroll.dispose();
    super.dispose();
  }

  void _apply(StoryBook next, {String? selected, bool reveal = false}) {
    if (!mounted || widget.busy || identical(next, _book)) return;
    final id = selected ?? widget.chapterId;
    if (reveal && id.isNotEmpty) {
      _collapsed.remove(next.chapter(id)?.volumeId);
      _reveal = true;
    }
    widget.onChange(next, id);
  }

  int _count(StoryChapter c) {
    final cached = _counts[c.id];
    if (cached != null && cached.text == c.text) return cached.count;
    final n = StoryTextMetrics.analyze(c.text).effectiveChars;
    _counts[c.id] = (text: c.text, count: n);
    return n;
  }

  Future<void> _nameDialog({
    StoryChapter? chapter,
    StoryVolume? volume,
    bool forVolume = false,
    String? group,
  }) async {
    final creating = chapter == null && volume == null;
    final source = widget.story.id;
    final action = forVolume
        ? creating
              ? t('新建卷', 'New volume')
              : t('重命名卷', 'Rename volume')
        : creating
        ? t('新建章节', 'New chapter')
        : t('重命名章节', 'Rename chapter');
    final n = (forVolume ? _book.volumes.length : _book.chapters.length) + 1;
    final label =
        chapter?.title ??
        volume?.title ??
        (forVolume ? t('第 $n 卷', 'Volume $n') : t('第 $n 章', 'Chapter $n'));
    final result = await _editBookName(
      context,
      zh: widget.zh,
      title: action,
      initial: label,
      create: creating,
      volumes: creating && !forVolume ? _book.volumes : const [],
      initialVolume: group ?? _book.chapter(widget.chapterId)?.volumeId ?? '',
    );
    if (!mounted ||
        result == null ||
        widget.busy ||
        source != widget.story.id) {
      return;
    }
    if (chapter != null) {
      if (_book.chapter(chapter.id)?.title != chapter.title) return;
      _apply(_actions.renameChapter(chapter.id, result.name));
    } else if (volume != null) {
      if (!_book.volumes.any(
        (v) => v.id == volume.id && v.title == volume.title,
      )) {
        return;
      }
      _apply(_actions.renameVolume(volume.id, result.name));
    } else {
      final id = const Uuid().v4();
      if (forVolume) {
        _apply(_actions.addVolume(id, result.name));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      } else {
        _apply(
          _actions.addChapter(id, result.name, volumeId: result.group),
          selected: id,
          reveal: true,
        );
      }
    }
  }

  // A syncing device may have modified the book while a confirmation was open.
  Future<bool> _confirm(
    String title,
    String details, {
    bool deleting = true,
  }) async {
    final source = widget.story.id;
    final original = _book;
    final yes = await _confirmBookAction(
      context,
      widget.zh,
      title,
      details,
      deleting,
    );
    if (!mounted || widget.busy || !yes) return false;
    if (source == widget.story.id &&
        original.orderUpdatedAtMs == _book.orderUpdatedAtMs &&
        (identical(original, _book) || _sameDirectory(original, _book))) {
      return true;
    }
    showStudioFeedback(
      context,
      t('目录或正文已变更，请重新操作。', 'The book changed. Please try again.'),
    );
    return false;
  }

  bool _sameDirectory(StoryBook before, StoryBook after) {
    if (before.chapters.length != after.chapters.length ||
        before.volumes.length != after.volumes.length) {
      return false;
    }
    for (final (index, chapter) in before.chapters.indexed) {
      final current = after.chapters[index];
      if (!mapEquals(current.toJson(), chapter.toJson())) {
        return false;
      }
    }
    for (final (index, volume) in before.volumes.indexed) {
      final current = after.volumes[index];
      if (!mapEquals(current.toJson(), volume.toJson())) {
        return false;
      }
    }
    return true;
  }

  Future<void> _chapterAction(String id, String value) async {
    if (widget.busy) return;
    final index = _book.chapters.indexWhere((c) => c.id == id);
    if (index < 0) return;
    final chapter = _book.chapters[index];
    final name = _name(chapter, index);
    switch (value) {
      case 'settings':
        widget.onSettings(id);
      case 'rename':
        await _nameDialog(chapter: chapter);
      case 'up':
      case 'down':
        final siblings = StoryBookActions.groups(_book)[chapter.volumeId];
        if (siblings == null) return;
        final to = siblings.indexOf(chapter) + (value == 'up' ? -1 : 1);
        _apply(
          _actions.moveChapter(id, chapter.volumeId, index: to),
          reveal: true,
        );
      case 'move':
        final source = widget.story.id;
        final volume = await _chooseVolume(
          context,
          widget.zh,
          _book.volumes,
          chapter.volumeId,
        );
        if (!mounted || volume == null || source != widget.story.id) return;
        _collapsed.remove(volume);
        _apply(_actions.moveChapter(id, volume), reveal: true);
      case 'previous':
      case 'next':
        final i = value == 'previous' ? index - 1 : index;
        if (i < 0 || i + 1 >= _book.chapters.length) return;
        final first = _book.chapters[i];
        final second = _book.chapters[i + 1];
        final a = _name(first, i), b = _name(second, i + 1);
        final ok = await _confirm(
          t('合并相邻章节？', 'Merge adjacent chapters?'),
          t(
            '将「$b」并入「$a」，沿用前一章的名称和分卷。保留两章正文、原有标题行、摘要、记忆和作者注。',
            'Append “$b” to “$a” under the first chapter’s name and volume. Both texts, headings, summaries, memory and author’s notes are kept.',
          ),
          deleting: false,
        );
        if (!ok) return;
        _apply(
          _actions.merge(first.id, second.id),
          selected: widget.chapterId == second.id ? first.id : widget.chapterId,
          reveal: true,
        );
      case 'delete':
        if (_book.chapters.length <= 1) return;
        final chars = _count(chapter);
        final ok = await _confirm(
          t('删除章节？', 'Delete chapter?'),
          t(
            '将删除「$name」及其 $chars 字正文、摘要和章节设置。',
            'Delete “$name”, including its $chars characters, summary and chapter settings.',
          ),
        );
        if (!ok) return;
        final next = _actions.removeChapter(id);
        final fallback =
            next.chapters[index.clamp(0, next.chapters.length - 1)].id;
        _apply(
          next,
          selected: widget.chapterId == id ? fallback : widget.chapterId,
          reveal: true,
        );
    }
  }

  Future<void> _volumeAction(String id, String value) async {
    if (widget.busy) return;
    if (value == 'add') return _nameDialog(group: id);
    final index = _book.volumes.indexWhere((v) => v.id == id);
    if (index < 0) return;
    final volume = _book.volumes[index];
    switch (value) {
      case 'rename':
        await _nameDialog(volume: volume, forVolume: true);
      case 'up':
      case 'down':
        _apply(_actions.moveVolume(id, index + (value == 'up' ? -1 : 1)));
      case 'delete':
        final n = _book.chapters.where((c) => c.volumeId == id).length;
        final title = volume.title;
        if (await _confirm(
          t('删除卷？', 'Delete volume?'),
          t(
            '仅删除分卷「$title」。本卷的 $n 章将移至「未分卷」末尾，保留全部正文，阅读顺序可能变化。',
            'Remove the volume “$title”. Its $n chapters move to the end of Ungrouped. All text is kept, but the reading order may change.',
          ),
        )) {
          _collapsed.remove('');
          _apply(_actions.removeVolume(id), reveal: true);
        }
    }
  }

  void _drop(_BookDrag data, String group, String? anchor, bool after) {
    if (widget.busy || data.storyId != widget.story.id) return;
    if (data.volume) {
      final rest = _book.volumes.where((v) => v.id != data.id).toList();
      final index = rest.indexWhere((v) => v.id == group);
      if (index >= 0) {
        _apply(_actions.moveVolume(data.id, index + (after ? 1 : 0)));
      }
    } else {
      int? index;
      if (anchor != null) {
        final rest = _book.chapters
            .where((c) => c.volumeId == group && c.id != data.id)
            .toList();
        final i = rest.indexWhere((c) => c.id == anchor);
        if (i < 0) return;
        index = i + (after ? 1 : 0);
      }
      _collapsed.remove(group);
      _apply(_actions.moveChapter(data.id, group, index: index));
    }
  }

  PopupMenuEntry<String> _item(String value, String title) => PopupMenuItem(
    value: value,
    child: Text(
      title,
      style: value == 'delete'
          ? TextStyle(color: Theme.of(context).colorScheme.error)
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final chapters = _book.chapters;
    final volumes = _book.volumes;
    final groups = StoryBookActions.groups(_book);
    final indices = {for (final (i, c) in chapters.indexed) c.id: i};
    _counts.removeWhere((id, _) => !indices.containsKey(id));
    final sizes = <String, int>{
      for (final entry in groups.entries)
        entry.key: entry.value.fold<int>(0, (n, c) => n + _count(c)),
    };
    final total = sizes.values.fold<int>(0, (n, v) => n + v);
    final rows = [
      for (final (i, section) in groups.entries.indexed)
        if (!(volumes.isNotEmpty && i == 0 && section.value.isEmpty)) ...[
          if (volumes.isNotEmpty)
            (key: 'volume-${section.key}', volume: i - 1, chapter: -1),
          if (volumes.isEmpty || !_collapsed.contains(section.key))
            for (final (j, c) in section.value.indexed)
              (key: 'chapter-${c.id}', volume: i - 1, chapter: j),
        ],
    ];
    final extent = 20 + MediaQuery.textScalerOf(context).scale(14) * 2.5;
    if (_reveal) {
      _reveal = false;
      final index = rows.indexWhere(
        (r) => r.key == 'chapter-${widget.chapterId}',
      );
      if (index >= 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          final pos = _scroll.position;
          final start = index * extent;
          if (start < pos.pixels ||
              start + extent > pos.pixels + pos.viewportDimension) {
            _scroll.jumpTo(
              (start - pos.viewportDimension / 3).clamp(
                0.0,
                pos.maxScrollExtent,
              ),
            );
          }
        });
      }
    }
    final allClosed = groups.keys.every(_collapsed.contains);
    final canEdit = !widget.busy;
    return ColoredBox(
      color: palette.panelBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('book-new-chapter'),
                    onPressed: canEdit ? _nameDialog : null,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    label: Text(
                      t('新建章节', 'New chapter'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('book-new-volume'),
                  tooltip: t('新建卷', 'New volume'),
                  onPressed: canEdit
                      ? () => _nameDialog(forVolume: true)
                      : null,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 19),
                ),
                IconButton(
                  key: const ValueKey('book-split'),
                  tooltip: t('从光标处拆分章节', 'Split chapter at cursor'),
                  onPressed: canEdit ? widget.onSplit : null,
                  icon: const Icon(Icons.content_cut_rounded, size: 17),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t('全书 · ', 'Book · ') + _total(chapters.length, total),
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: palette.mutedText),
                  ),
                ),
                if (volumes.isNotEmpty)
                  IconButton(
                    tooltip: allClosed
                        ? t('展开全部卷', 'Expand all volumes')
                        : t('折叠全部卷', 'Collapse all volumes'),
                    onPressed: () => setState(() {
                      _collapsed.clear();
                      if (!allClosed) _collapsed.addAll(groups.keys);
                    }),
                    icon: Icon(
                      allClosed
                          ? Icons.unfold_more_rounded
                          : Icons.unfold_less_rounded,
                      size: 17,
                    ),
                  )
                else
                  const SizedBox(height: 34),
              ],
            ),
          ),
          Divider(height: 1, color: palette.hairline),
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(7, 4, 7, 12),
              itemExtent: extent,
              itemCount: rows.length,
              findChildIndexCallback: listIndexById(rows.map((r) => r.key)),
              itemBuilder: (ctx, i) {
                final row = rows[i];
                final volume = row.volume >= 0 ? volumes[row.volume] : null;
                final group = volume?.id ?? '';
                final siblings = groups[group]!;
                final chapter = row.chapter >= 0 ? siblings[row.chapter] : null;
                final index = chapter == null ? -1 : indices[chapter.id]!;
                final chars = chapter == null
                    ? sizes[group]!
                    : _counts[chapter.id]!.count;
                final label = chapter == null
                    ? volume?.title ?? _loose
                    : _name(chapter, index);
                return _row(
                  ctx,
                  rowKey: row.key,
                  volumeIndex: row.volume,
                  position: row.chapter,
                  siblingCount: siblings.length,
                  index: index,
                  chapter: chapter,
                  group: group,
                  chars: chars,
                  label: label,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<PopupMenuEntry<String>> _volumeMenu(int index) => [
    _item('add', t('在此新建章节', 'Add chapter here')),
    if (index >= 0) ...[
      _item('rename', t('重命名卷', 'Rename volume')),
      if (index > 0) _item('up', t('上移卷', 'Move volume up')),
      if (index + 1 < _book.volumes.length)
        _item('down', t('下移卷', 'Move volume down')),
      const PopupMenuDivider(),
      _item('delete', t('删除卷', 'Delete volume')),
    ],
  ];

  List<PopupMenuEntry<String>> _chapterMenu(
    int index,
    int position,
    int siblingCount,
  ) => [
    _item('settings', t('章节设置', 'Chapter settings')),
    _item('rename', t('重命名章节', 'Rename chapter')),
    if (position > 0) _item('up', t('上移章节', 'Move up')),
    if (position + 1 < siblingCount) _item('down', t('下移章节', 'Move down')),
    if (_book.volumes.isNotEmpty) _item('move', t('移至其他卷…', 'Move to volume…')),
    if (index > 0) _item('previous', t('与上一章合并', 'Merge with previous')),
    if (index + 1 < _book.chapters.length)
      _item('next', t('与下一章合并', 'Merge with next')),
    if (_book.chapters.length > 1) ...[
      const PopupMenuDivider(),
      _item('delete', t('删除章节', 'Delete chapter')),
    ],
  ];

  Widget _row(
    BuildContext ctx, {
    required String rowKey,
    required int volumeIndex,
    required int position,
    required int siblingCount,
    required int index,
    required StoryChapter? chapter,
    required String group,
    required int chars,
    required String label,
  }) {
    final palette = StudioPalette.of(context);
    final canEdit = !widget.busy;
    final selected = chapter != null && chapter.id == widget.chapterId;
    final collapsed = _collapsed.contains(group);
    final marked =
        chapter != null &&
        (chapter.summary.isNotEmpty ||
            chapter.targetChars != null ||
            chapter.memory != null ||
            chapter.authorsNote != null);
    final caption = chapter == null
        ? _total(siblingCount, chars)
        : t('$chars 字', '$chars chars') +
              (chapter.closesVolume
                  ? t(' · 卷末', ' · Volume finale')
                  : marked
                  ? t(' · 有章节设置', ' · Customized')
                  : '');
    final handle = (
      storyId: widget.story.id,
      volume: chapter == null,
      id: chapter?.id ?? group,
    );
    final primary = Theme.of(context).colorScheme.primary;
    final titleStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: selected ? primary : null,
      fontWeight: chapter == null || selected
          ? FontWeight.w600
          : FontWeight.w400,
    );
    return _DropRow(
      key: ValueKey(rowKey),
      handle: handle,
      group: group,
      enabled: canEdit,
      onDrop: (drag, after) => _drop(drag, group, chapter?.id, after),
      child: ActionMenuRegion(
        builder: (menuKey) => Material(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          color: selected ? palette.accentSoft : palette.panelBg,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            hoverColor: palette.hoverBg,
            onTap: chapter == null
                ? () => setState(() {
                    if (!_collapsed.remove(group)) {
                      _collapsed.add(group);
                    }
                  })
                : canEdit
                ? () => widget.onSelect(chapter.id)
                : null,
            child: Row(
              children: [
                if (chapter != null && _book.volumes.isNotEmpty)
                  Container(
                    width: 16,
                    margin: const EdgeInsets.only(left: 18),
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: palette.hairline)),
                    ),
                  ),
                if (handle.id.isNotEmpty)
                  _handle(ctx, handle, label)
                else
                  const SizedBox(width: 28),
                if (chapter == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Icon(
                      collapsed
                          ? Icons.chevron_right_rounded
                          : Icons.expand_more_rounded,
                      size: 17,
                      color: primary,
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Tooltip(
                        message: label,
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: titleStyle,
                        ),
                      ),
                      Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: palette.mutedText),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  key: menuKey,
                  enabled: canEdit,
                  tooltip: chapter == null
                      ? t('分卷操作', 'Volume actions')
                      : t('章节操作', 'Chapter actions'),
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    key: ValueKey('book-menu-$rowKey'),
                    size: 18,
                    color: palette.mutedText,
                  ),
                  padding: EdgeInsets.zero,
                  onSelected: (value) => chapter == null
                      ? _volumeAction(group, value)
                      : _chapterAction(chapter.id, value),
                  itemBuilder: (_) => chapter == null
                      ? _volumeMenu(volumeIndex)
                      : _chapterMenu(index, position, siblingCount),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _handle(BuildContext context, _BookDrag data, String label) {
    final icon = Icon(
      Icons.drag_indicator_rounded,
      color: StudioPalette.of(context).mutedText,
      size: 15,
    );
    return Draggable<_BookDrag>(
      key: ValueKey(
        'book-drag-${data.volume ? 'volume' : 'chapter'}-${data.id}',
      ),
      data: data,
      maxSimultaneousDrags: widget.busy ? 0 : 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () {
        _auto?.stopAutoScroll();
        final list = Scrollable.of(context);
        _auto = list.position.viewportDimension < 40
            ? null
            : EdgeDraggingAutoScroller(list, velocityScalar: 12);
      },
      onDragUpdate: (d) => _auto?.startAutoScrollIfNecessary(
        Rect.fromCenter(center: d.globalPosition, width: 2, height: 40),
      ),
      onDragCompleted: () => _auto?.stopAutoScroll(),
      onDraggableCanceled: (_, _) => _auto?.stopAutoScroll(),
      feedback: FractionalTranslation(
        translation: const Offset(-0.1, -1.2),
        child: Material(
          color: StudioPalette.of(context).elevatedBg,
          elevation: 4,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 200),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ),
      child: MouseRegion(
        cursor: widget.busy
            ? SystemMouseCursors.basic
            : SystemMouseCursors.grab,
        child: Tooltip(
          message: data.volume
              ? t('拖动排序分卷', 'Drag to reorder volumes')
              : t('拖动排序或移入其他卷', 'Drag to reorder or move to another volume'),
          child: SizedBox(width: 28, height: 44, child: icon),
        ),
      ),
    );
  }
}
