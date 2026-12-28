part of 'story_studio_page.dart';

const _illustrationFiles = XTypeGroup(
  label: 'PNG / JPEG / GIF / WebP',
  extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp'],
  mimeTypes: ['image/png', 'image/jpeg', 'image/gif', 'image/webp'],
  uniformTypeIdentifiers: [
    'public.png',
    'public.jpeg',
    'com.compuserve.gif',
    'org.webmproject.webp',
  ],
);

Future<List<Uint8List>> _pickArtFiles() => FileTransferService.withPickedFiles(
  acceptedTypeGroups: const [_illustrationFiles],
  maxFiles: 16,
  maxBytes: StoryBookFiles.maxPictureBytes,
  maxTotalBytes: StoryBookFiles.maxEpubBytes,
  read: _readArtFiles,
);

Future<List<Uint8List>> _readArtFiles(List<XFile> files) async {
  if (files.length > 16) throw const FormatException();
  var total = 0;
  final images = <Uint8List>[];
  for (final file in files) {
    final bookmark = file is DropItem && DesktopPlatform.isMacOS
        ? file.extraAppleBookmark
        : null;
    final scoped =
        bookmark != null &&
        bookmark.isNotEmpty &&
        await DesktopDrop.instance.startAccessingSecurityScopedResource(
          bookmark: bookmark,
        );
    try {
      final size = await file.length();
      if (size <= 0 ||
          size > StoryBookFiles.maxPictureBytes ||
          total + size > StoryBookFiles.maxEpubBytes) {
        throw const FormatException();
      }
      final bytes = await file.readAsBytes();
      if (bytes.length != size) throw const FormatException();
      total += bytes.length;
      images.add(bytes);
    } finally {
      if (scoped) {
        await DesktopDrop.instance.stopAccessingSecurityScopedResource(
          bookmark: bookmark,
        );
      }
    }
  }
  return images;
}

extension _StoryArtTools on StoryStudioPageState {
  Widget _artInsertMenu(AppController c, bool zh) => PopupMenuButton<String>(
    key: const ValueKey('story-insert-art'),
    enabled: !c.isGeneratingStory,
    tooltip: zh ? '插入图片' : 'Insert image',
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 180),
    onSelected: (source) {
      switch (source) {
        case 'local':
          unawaited(_pickArt());
        case 'paste':
          unawaited(_pasteArt());
        case 'gallery':
          unawaited(_openAttachGalleryImageDialog());
      }
    },
    itemBuilder: (context) => [
      for (final row in [
        (
          'local',
          Icons.folder_open_outlined,
          zh ? '从本地选择' : 'Choose local files',
        ),
        ('paste', Icons.content_paste_rounded, zh ? '粘贴图片' : 'Paste image'),
        (
          'gallery',
          Icons.collections_outlined,
          zh ? '关联画廊图' : 'Add from gallery',
        ),
      ])
        PopupMenuItem(
          value: row.$1,
          child: Row(
            children: [
              Icon(row.$2, size: 16),
              const SizedBox(width: 10),
              Expanded(child: Text(row.$3)),
              if (row.$1 == 'paste' && !DesktopPlatform.isMobile)
                Text(
                  '  ${DesktopPlatform.primaryModifierLabel}+V',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
            ],
          ),
        ),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.add_photo_alternate_outlined,
            size: 16,
            color: Theme.of(context).colorScheme.primary,
          ),
          const Icon(Icons.arrow_drop_down_rounded, size: 14),
        ],
      ),
    ),
  );

  Future<void> _pickArt() => _insertArt(_pickArtFiles);

  Future<void> _pasteArt({SelectionChangedCause? fallback}) => _insertArt(
    ImageClipboard.readImages,
    paste: true,
    textFallback: fallback,
  );

  Future<void> _insertArt(
    Future<List<Uint8List>> Function() read, {
    int? at,
    bool paste = false,
    SelectionChangedCause? textFallback,
  }) async {
    final c = widget.controller;
    final t = c.strings.t;
    if (c.isGeneratingStory ||
        !_contentCtrl.value.composing.isCollapsed &&
            _contentCtrl.value.composing.isValid) {
      showStudioFeedback(
        context,
        t(
          '请先完成当前输入或续写。',
          'Finish typing or generating before inserting images.',
        ),
      );
      return;
    }
    _flushPendingEdits();
    final doc = c.activeStory;
    final scope = c.activeChapterId;
    final text = c.activeStoryText;
    final anchor = at == null
        ? _artAnchor(doc.book)
        : storyArtAnchor(doc.book, scope, TextSelection.collapsed(offset: at));
    try {
      final images = await read();
      if (!mounted) return;
      if (scope != c.activeChapterId || doc.id != c.activeStory.id) return;
      if (images.isEmpty) {
        if (textFallback != null) {
          // Delegate ordinary text paste to Flutter so selection, text input
          // formatting, native undo and IME behavior are preserved.
          final field = _editable;
          if (field != null && field.widget.focusNode.hasFocus) {
            await field.pasteText(textFallback);
          }
        } else if (paste) {
          showStudioFeedback(
            context,
            t('剪贴板里没有可用的图片。', 'No usable image on the clipboard.'),
          );
        }
        return;
      }
      if (!_isCurrentStory(c, doc.id, originalText: text)) return;
      final inserted = await c.insertStoryImages(
        target: doc,
        chapterId: anchor.chapterId,
        offset: anchor.offset,
        images: images,
      );
      if (!mounted) return;
      if (!inserted) {
        showStudioFeedback(
          context,
          t('正文或章节已变化，请重新插入。', 'The text or chapter changed. Insert again.'),
        );
        return;
      }
      final count = images.length;
      showStudioFeedback(
        context,
        t(
          '已插入 $count 张图片，可在阅读或双栏中调整。',
          'Inserted $count image(s). Adjust in Read or Split.',
        ),
        bottomClearance: 56,
      );
    } on Exception {
      if (mounted) {
        showStudioFeedback(
          context,
          t(
            '无法插入图片。支持 PNG、JPEG、GIF 和 WebP，每次最多 16 张，单张 32 MiB、合计 96 MiB 以内。',
            'Cannot insert images. Use PNG, JPEG, GIF or WebP, up to 16 at once, 32 MiB each and 96 MiB total.',
          ),
        );
      }
    }
  }

  Widget _storyContextMenu(BuildContext ctx, EditableTextState state) {
    final c = widget.controller;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: [
        ...state.contextMenuButtonItems,
        if (!c.isGeneratingStory)
          ContextMenuButtonItem(
            label: c.strings.zh ? '粘贴图片' : 'Paste image',
            onPressed: () {
              state.hideToolbar();
              unawaited(_pasteArt());
            },
          ),
      ],
    );
  }

  // Ask the actual EditableText for coordinates instead of re-laying out
  // prose. This accounts for text scaling, scroll, wrapping and strut height.
  EditableTextState? get _editable {
    EditableTextState? found;
    void visit(Element child) {
      if (found != null) return;
      if (child is StatefulElement && child.state is EditableTextState) {
        found = child.state as EditableTextState;
      } else {
        child.visitChildElements(visit);
      }
    }

    _proseField.currentContext?.visitChildElements(visit);
    return found;
  }

  int? _writeOffset(Offset point, {bool mark = false}) {
    final box = _proseStack.currentContext?.findRenderObject() as RenderBox?;
    final edit = _editable?.renderEditable;
    if (box == null ||
        !box.attached ||
        edit == null ||
        !edit.attached ||
        !(Offset.zero & box.size).contains(box.globalToLocal(point))) {
      if (mark) _dropCaret.value = null;
      return null;
    }
    final position = edit.getPositionForPoint(point);
    if (mark) {
      final caret = edit.getLocalRectForCaret(position);
      final local = box.globalToLocal(edit.localToGlobal(caret.topLeft));
      _dropCaret.value = local & Size(3, caret.height);
    }
    return position.offset;
  }

  void _previewDrop(Offset? point) {
    if (!mounted) return;
    if (point != null &&
        (ModalRoute.of(context)?.isCurrent == false ||
            widget.controller.isGeneratingStory)) {
      return;
    }
    _droppingFiles.value = point != null;
    if (point == null) {
      _dropCaret.value = null;
    } else {
      _writeOffset(point, mark: true);
    }
    _markdownView.currentState?.showExternalDrop(point);
  }

  Future<void> _dropFiles(List<XFile> files, Offset global) async {
    _previewDrop(null);
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent == false ||
        files.isEmpty) {
      return;
    }
    final at =
        _writeOffset(global) ??
        _markdownView.currentState?.offsetForGlobalPoint(global);
    await _insertArt(() => _readArtFiles(files), at: at);
  }

  Widget _withDropHint(Widget child, bool zh) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      ValueListenableBuilder<bool>(
        valueListenable: _droppingFiles,
        builder: (ctx, active, _) => !active
            ? const SizedBox.shrink()
            : IgnorePointer(
                child: Container(
                  alignment: Alignment.bottomCenter,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Theme.of(ctx).colorScheme.primary,
                      width: 2,
                    ),
                  ),
                  child: Material(
                    color: Theme.of(ctx).colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      child: Text(
                        zh ? '松手插入故事图片' : 'Drop to insert in the story',
                        style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                          color: Theme.of(ctx).colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    ],
  );

  Widget _artWriteTarget(StoryDocument doc, Widget child) =>
      DragTarget<StoryArtDrag>(
        onWillAcceptWithDetails: (d) =>
            d.data.storyId == doc.id && !widget.controller.isGeneratingStory,
        onMove: (d) {
          if (d.data.storyId == doc.id) _writeOffset(d.offset, mark: true);
        },
        onLeave: (_) => _dropCaret.value = null,
        onAcceptWithDetails: (d) {
          _dropCaret.value = null;
          final at = _writeOffset(d.offset);
          if (at != null &&
              widget.controller.activeStory.id == d.data.storyId) {
            _moveArtToOffset(d.data.illustrationId, at);
          }
        },
        builder: (ctx, _, _) => Stack(
          key: _proseStack,
          fit: StackFit.expand,
          children: [
            Actions(
              actions: {
                PasteTextIntent: CallbackAction<PasteTextIntent>(
                  onInvoke: (intent) {
                    unawaited(_pasteArt(fallback: intent.cause));
                    return null;
                  },
                ),
              },
              child: child,
            ),
            ValueListenableBuilder<Rect?>(
              valueListenable: _dropCaret,
              builder: (context, rect, _) => IgnorePointer(
                child: Stack(
                  children: [
                    if (rect != null)
                      Positioned.fromRect(
                        rect: rect,
                        child: ColoredBox(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );

  Widget _draggableThumbnail(
    StoryDocument doc,
    StoryIllustration image,
    Widget child,
  ) {
    final key = ValueKey(image.id);
    if (DesktopPlatform.isMobile || widget.controller.isGeneratingStory) {
      return KeyedSubtree(key: key, child: child);
    }
    return Draggable<StoryArtDrag>(
      key: key,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      affinity: Axis.vertical,
      data: StoryArtDrag(storyId: doc.id, illustrationId: image.id),
      feedback: Material(
        elevation: 5,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(9),
        child: SizedBox.square(
          dimension: 72,
          child: StoryArtImage(
            image: image,
            zh: widget.controller.strings.zh,
            cacheWidth: 256,
            fit: BoxFit.cover,
            loadCloud: widget.controller.loadCloudImageBytesById,
          ),
        ),
      ),
      child: child,
    );
  }

  void _resizeArt(String id, int width) {
    _flushPendingEdits();
    final c = widget.controller;
    c.updateStoryIllustration(c.activeStory.id, id, widthPercent: width);
  }

  void _moveArtToCaret(String id) {
    _flushPendingEdits();
    _placeArt(id, _artAnchor(widget.controller.activeStory.book));
  }

  void _moveArtToOffset(String id, int offset) {
    _flushPendingEdits();
    final c = widget.controller;
    _placeArt(
      id,
      storyArtAnchor(
        c.activeStory.book,
        c.activeChapterId,
        TextSelection.collapsed(offset: offset),
      ),
    );
  }

  void _placeArt(String id, StoryArtAnchor anchor) {
    final c = widget.controller;
    if (c.updateStoryIllustration(
      c.activeStory.id,
      id,
      chapterId: anchor.chapterId,
      offset: anchor.offset,
    )) {
      showStudioFeedback(
        context,
        c.strings.t('已移动插图，可撤销。', 'Image moved. You can undo this change.'),
        bottomClearance: 56,
      );
    }
  }

  Future<void> _editArt(StoryIllustration image) async {
    _flushPendingEdits();
    final c = widget.controller;
    final doc = c.activeStory;
    final current = doc.illustrations
        .where((e) => e.id == image.id)
        .firstOrNull;
    if (current == null || c.isGeneratingStory) return;
    final result = await showDialog<_ArtLayout>(
      context: context,
      builder: (ctx) => _StoryArtLayoutDialog(
        book: doc.book,
        image: current,
        anchor: _artAnchor(doc.book),
        controller: c,
      ),
    );
    if (!mounted || result == null) return;
    if (c.activeStory.id != doc.id ||
        c.activeStory.content != doc.content ||
        c.activeStory.illustrations
                .where((e) => e.id == current.id)
                .firstOrNull
                ?.updatedAtMs !=
            current.updatedAtMs ||
        !c.updateStoryIllustration(
          doc.id,
          current.id,
          widthPercent: result.width,
          alignment: result.alignment,
          chapterId: result.anchor?.chapterId,
          offset: result.anchor?.offset,
          caption: result.caption,
        )) {
      showStudioFeedback(
        context,
        c.strings.t(
          '故事或插图已变更，请重新调整。',
          'The story or image changed. Reopen to adjust it.',
        ),
      );
    }
  }
}
