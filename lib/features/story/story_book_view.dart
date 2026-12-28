part of 'story_studio_page.dart';

extension _BookView on StoryStudioPageState {
  void _rememberPosition() {
    if (_restoringPosition || _syncingControllers || _boundStoryId.isEmpty) {
      return;
    }
    final c = widget.controller;
    if (c.activeStory.id != _boundStoryId ||
        c.activeChapterId != _boundChapterId) {
      return;
    }
    final previous = c.storyProgress.positions[_boundChapterId];
    double position(ScrollController scroll, double? fallback) {
      if (scroll.positions.length != 1 ||
          !scroll.position.hasContentDimensions) {
        return fallback ?? 0;
      }
      final extent = scroll.position.maxScrollExtent;
      if (extent <= 0) return 0;
      return (scroll.offset / extent).clamp(0.0, 1.0);
    }

    final cursor = _contentCtrl.selection.extentOffset;
    c.saveStoryPosition(_boundStoryId, _boundChapterId, (
      cursor: cursor < 0 ? previous?.cursor ?? 0 : cursor,
      edit: position(_editorScrollCtrl, previous?.edit),
      read: position(_previewScrollCtrl, previous?.read),
    ));
  }

  void _restorePosition(StoryPosition? saved) {
    final epoch = ++_positionEpoch;
    _restoringPosition = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _positionEpoch != epoch) return;
      void jump(ScrollController ctrl, double ratio) {
        if (ctrl.positions.length != 1 || !ctrl.position.hasContentDimensions) {
          return;
        }
        ctrl.jumpTo(ctrl.position.maxScrollExtent * ratio);
      }

      jump(_editorScrollCtrl, saved?.edit ?? 0);
      jump(_previewScrollCtrl, saved?.read ?? 0);
      _restoringPosition = false;
    });
  }

  void _chooseChapter(String id) {
    _flushPendingEdits(immediatePersist: true);
    final c = widget.controller;
    if (c.isGeneratingStory || c.activeChapterId == id) return;
    _rememberPosition();
    final doc = c.activeStory;
    final book = doc.book;
    final local = c.storyProgress.positions[c.activeChapterId];
    if (id.isEmpty && local != null) {
      final start = book.startOf(c.activeChapterId);
      final count = book.chapter(c.activeChapterId)?.text.length ?? 0;
      final length = math.max(1, doc.content.length);
      c.saveStoryPosition(doc.id, '', (
        cursor: start + local.cursor,
        edit: (start + local.edit * count) / length,
        read: (start + local.read * count) / length,
      ));
    } else if (c.activeChapterId.isEmpty &&
        local != null &&
        book.atOffset(local.cursor).id == id &&
        !c.storyProgress.positions.containsKey(id)) {
      final delta = local.cursor - book.startOf(id);
      final ratio = (delta / math.max(1, book.chapter(id)!.text.length)).clamp(
        0.0,
        1.0,
      );
      c.saveStoryPosition(doc.id, id, (
        cursor: delta,
        edit: ratio,
        read: ratio,
      ));
    }
    c.selectChapter(id);
  }

  void _nextChapter() {
    _flushPendingEdits();
    final c = widget.controller;
    final book = c.activeStory.book;
    final index = book.chapters.indexWhere(
      (chapter) => chapter.id == c.activeChapterId,
    );
    if (c.isGeneratingStory || index < 0) return;
    if (index + 1 < book.chapters.length) {
      _chooseChapter(book.chapters[index + 1].id);
      return;
    }
    _rememberPosition();
    final id = const Uuid().v4();
    final number = index + 2;
    final title = c.strings.t('第 $number 章', 'Chapter $number');
    var draft = book;
    var volumeId = book.chapters.last.volumeId;
    if (book.chapters.last.closesVolume) {
      final nextVolume = book.volumes.indexWhere((v) => v.id == volumeId) + 1;
      if (nextVolume < book.volumes.length) {
        // Use an existing empty volume before creating another one.
        volumeId = book.volumes[nextVolume].id;
      } else {
        volumeId = const Uuid().v4();
        final n = book.volumes.length + 1;
        draft = StoryBookActions(book)
            .addVolume(volumeId, c.strings.t('第 $n 卷', 'Volume $n'));
      }
    }
    final next = StoryBookActions(draft)
        .addChapter(id, title, volumeId: volumeId);
    c.changeBook(next, id);
  }

  void _splitChapter() {
    _flushPendingEdits();
    final c = widget.controller;
    if (c.isGeneratingStory) return;
    final book = c.activeStory.book;
    final cursor = _contentCtrl.selection.extentOffset;
    final selected = book.chapter(c.activeChapterId) ?? book.atOffset(cursor);
    final offset =
        cursor - (c.activeChapterId.isEmpty ? book.startOf(selected.id) : 0);
    final edited = book.split(
      selected.id,
      offset,
      DateTime.now().millisecondsSinceEpoch,
    );
    if (edited == book || c.storyConfig.viewMode == StoryViewMode.preview) {
      showStudioFeedback(
        context,
        c.strings.t(
          '请在写作模式把光标放到本章中间的拆分位置。',
          'In Write mode, place the cursor inside the chapter to split it.',
        ),
      );
      return;
    }
    c.changeBook(
      edited,
      edited.chapters[book.chapters.indexOf(selected) + 1].id,
    );
  }

  Future<void> _bookSettings(String id) async {
    _flushPendingEdits();
    final c = widget.controller;
    final doc = c.activeStory;
    if (c.isGeneratingStory) return;
    final changed = await showStoryBookSettings(context, c, doc, id);
    if (!mounted || changed == null) return;
    if (doc.id != c.activeStory.id ||
        c.activeStory.updatedAtMs != doc.updatedAtMs ||
        c.isGeneratingStory) {
      showStudioFeedback(
        context,
        c.strings.t(
          '故事已变更，请重新打开设置。',
          'The story changed. Reopen the settings.',
        ),
      );
      return;
    }
    c.changeBook(changed, c.activeChapterId);
  }

  Widget _buildShelfColumn(
    BuildContext context,
    AppController c,
    bool zh,
    StudioPalette palette, {
    StateSetter? setSheetState,
  }) {
    final doc = c.activeStory;
    final sheet = setSheetState != null;
    void close() {
      if (sheet && context.mounted) Navigator.pop(context);
    }

    return ColoredBox(
      color: palette.panelBg,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 2),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: StudioSegment<bool>(
                      compact: true,
                      selected: _showDirectory,
                      items: [
                        (
                          value: false,
                          icon: Icons.library_books_outlined,
                          label: zh ? '书架' : 'Shelf',
                        ),
                        (
                          value: true,
                          icon: Icons.format_list_numbered_rounded,
                          label: zh ? '目录' : 'Chapters',
                        ),
                      ],
                      onChanged: (v) {
                        _toggleDirectory(v);
                        setSheetState?.call(() {});
                      },
                    ),
                  ),
                ),
                IconButton(
                  tooltip: zh ? '全书大纲' : 'Book outline',
                  icon: const Icon(Icons.account_tree_outlined, size: 16),
                  onPressed: c.isGeneratingStory
                      ? null
                      : () => _bookSettings(''),
                ),
              ],
            ),
          ),
          Expanded(
            child: _showDirectory
                ? StoryBookPanel(
                    key: ValueKey(doc.id),
                    story: doc,
                    zh: zh,
                    busy: c.isGeneratingStory,
                    chapterId: c.activeChapterId,
                    onSelect: (id) {
                      _chooseChapter(id);
                      close();
                    },
                    onSettings: _bookSettings,
                    onSplit: () {
                      close();
                      _splitChapter();
                    },
                    onChange: (next, selected) {
                      _flushPendingEdits();
                      if (c.activeStory.id != doc.id ||
                          c.activeStory.content != doc.content ||
                          c.activeStory.updatedAtMs != doc.updatedAtMs) {
                        showStudioFeedback(
                          context,
                          c.strings.t(
                            '正文已更新，请重试。',
                            'The story has changed. Please try again.',
                          ),
                        );
                        return;
                      }
                      c.changeBook(next, selected);
                    },
                  )
                : _buildStories(
                    context,
                    c,
                    zh,
                    palette,
                    setSheetState: setSheetState,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _bookBar(
    BuildContext context,
    AppController c,
    bool zh,
    StudioPalette palette,
    bool compact,
  ) {
    final doc = c.activeStory;
    final book = doc.book;
    final chapter = book.chapter(c.activeChapterId);
    final index = chapter == null ? -1 : book.chapters.indexOf(chapter);
    final count = book.chapters.length;
    final busy = c.isGeneratingStory;
    final label = chapter == null
        ? (zh
              ? '共 $count 章'
              : count == 1
              ? '1 chapter'
              : '$count chapters')
        : chapter.title.isEmpty
        ? (zh ? '第 ${index + 1} 章' : 'Chapter ${index + 1}')
        : chapter.title;
    Widget icon(IconData icon, String tip, VoidCallback? onTap) => IconButton(
      tooltip: tip,
      icon: Icon(icon, size: 16),
      onPressed: onTap,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 29, height: 30),
      visualDensity: VisualDensity.compact,
    );
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 16, vertical: 3),
      decoration: BoxDecoration(
        color: palette.panelBg,
        border: Border(bottom: BorderSide(color: palette.hairline)),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            SizedBox(
              width: zh ? 112 : 144,
              child: StudioSegment<bool>(
                compact: true,
                selected: chapter != null,
                items: [
                  (value: false, label: zh ? '整本' : 'Book', icon: null),
                  (value: true, label: zh ? '分章节' : 'Chapter', icon: null),
                ],
                onChanged: (single) {
                  if (busy || single == (chapter != null)) return;
                  _flushPendingEdits();
                  final current = c.activeStory.book;
                  final cursor = _contentCtrl.selection.extentOffset;
                  final last = current.chapter(c.storyProgress.lastChapterId);
                  final target =
                      cursor >= 0 && cursor < _contentCtrl.text.length
                      ? current.atOffset(cursor)
                      : last ?? current.chapters.first;
                  _chooseChapter(single ? target.id : '');
                  if (single && !compact) _toggleDirectory(true);
                },
              ),
            ),
            if (chapter != null && box.maxWidth >= 330)
              icon(
                Icons.chevron_left_rounded,
                zh ? '上一章' : 'Previous chapter',
                busy || index == 0
                    ? null
                    : () => _chooseChapter(book.chapters[index - 1].id),
              ),
            Expanded(
              child: TextButton(
                key: const ValueKey('book-open-directory'),
                onPressed: () {
                  _toggleDirectory(true);
                  if (compact) {
                    _openMobileShelfSheet(context);
                  } else if (!c.showStoryShelfPane) {
                    c.toggleStoryShelfPane();
                  }
                },
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Row(
                  children: [
                    if (box.maxWidth > 470)
                      const Padding(
                        padding: EdgeInsets.only(right: 5),
                        child: Icon(
                          Icons.format_list_numbered_rounded,
                          size: 15,
                        ),
                      ),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Icon(Icons.expand_more_rounded, size: 14),
                  ],
                ),
              ),
            ),
            if (chapter != null && box.maxWidth >= 330)
              icon(
                Icons.chevron_right_rounded,
                zh ? '下一章' : 'Next chapter',
                busy || index + 1 >= count
                    ? null
                    : () => _chooseChapter(book.chapters[index + 1].id),
              ),
            if (box.maxWidth >= 540)
              icon(
                Icons.content_cut_rounded,
                zh ? '在光标处拆分' : 'Split at cursor',
                busy ? null : _splitChapter,
              ),
            icon(
              Icons.edit_note_rounded,
              chapter == null
                  ? (zh ? '编辑全书大纲' : 'Edit book outline')
                  : (zh ? '章节摘要与设置' : 'Chapter summary and settings'),
              busy ? null : () => _bookSettings(c.activeChapterId),
            ),
            icon(
              Icons.ios_share_rounded,
              zh ? '导出整本或单章' : 'Export book or chapter',
              () {
                _flushPendingEdits();
                showBookExport(context, c, chapterId: chapter?.id);
              },
            ),
          ],
        ),
      ),
    );
  }
}
