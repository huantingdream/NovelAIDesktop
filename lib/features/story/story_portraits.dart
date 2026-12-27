part of 'story_studio_page.dart';

extension _StoryPortraits on StoryStudioPageState {
  Widget _portraitMenu(AppController c, String storyId, LorebookEntry entry) {
    final t = c.strings.t;
    final title = t('关联立绘', 'Add portrait');
    return PopupMenuButton<String>(
      key: ValueKey('portrait-add-${entry.id}'),
      tooltip: title,
      onSelected: (source) {
        if (!_isCurrentStory(c, storyId)) return;
        _flushPendingEdits();
        if (source == 'gallery') {
          unawaited(_openAttachGalleryImageDialog(portrait: entry));
        } else {
          unawaited(_attachPortrait(storyId, entry, source));
        }
      },
      itemBuilder: (_) => [
        for (final (key, icon, label) in [
          (
            'gallery',
            Icons.collections_outlined,
            t('从画廊选择', 'Choose from gallery'),
          ),
          (
            'local',
            Icons.folder_open_rounded,
            t('从本地选择', 'Choose local files'),
          ),
          ('paste', Icons.content_paste_rounded, t('粘贴图片', 'Paste image')),
        ])
          PopupMenuItem(
            value: key,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16),
                const SizedBox(width: 10),
                Text(label),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: StudioPalette.of(context).inputBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioPalette.of(context).hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.add_photo_alternate_outlined, size: 13),
            const SizedBox(width: 5),
            Text(title, style: const TextStyle(fontSize: 10.5)),
            const Icon(Icons.arrow_drop_down_rounded, size: 14),
          ],
        ),
      ),
    );
  }

  Future<void> _attachPortrait(
    String storyId,
    LorebookEntry entry,
    String source, {
    String path = '',
  }) async {
    final c = widget.controller;
    final t = c.strings.t;
    void notice(String text) {
      if (mounted) showStudioFeedback(context, text, bottomClearance: 56);
    }

    try {
      final List<Uint8List?> images;
      if (source == 'gallery') {
        images = [null];
      } else if (source == 'paste') {
        images = await ImageClipboard.readImages();
        if (images.isEmpty) {
          notice(t('剪贴板里没有可用的图片。', 'No usable image on the clipboard.'));
          return;
        }
      } else {
        final files = await openFiles(
          acceptedTypeGroups: const [_illustrationFiles],
        );
        if (files.isEmpty) return;
        images = await _readArtFiles(files);
      }
      for (final bytes in images) {
        if (!mounted || !_isCurrentStory(c, storyId)) return;
        final added = await c.attachLorePortrait(
          storyId: storyId,
          entryId: entry.id,
          bytes: bytes,
          imagePath: path,
        );
        if (added == null) {
          notice(
            t('设定词条已变更，请重新选择。', 'The lore entry changed. Select it again.'),
          );
          return;
        }
      }
      notice(
        t(
          '已关联到「${entry.name}」的立绘。',
          'Linked to ${entry.name} in the lorebook.',
        ),
      );
    } on Exception {
      notice(
        t(
          '无法保存立绘。请检查图片格式、大小和文件权限。',
          'Could not save the portrait. Check image format, size and file permissions.',
        ),
      );
    }
  }

  Widget _portraitStrip(
    AppController c,
    StoryDocument doc,
    LorebookEntry entry,
    List<StoryIllustration> portraits,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SizedBox(
        height: 90,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: portraits.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (ctx, i) {
            final image = portraits[i];
            return Tooltip(
              message: c.strings.t(
                '查看立绘 · ${entry.name}',
                'View portrait · ${entry.name}',
              ),
              child: Material(
                color: StudioPalette.of(ctx).canvasBg,
                borderRadius: BorderRadius.circular(8),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('portrait-${image.id}'),
                  onTap: () => _openIllustration(
                    c,
                    doc,
                    image.copyWith(caption: entry.name),
                  ),
                  child: Container(
                    width: 68,
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: StudioPalette.of(ctx).hairline),
                    ),
                    child: StoryArtImage(
                      image: image,
                      zh: c.strings.zh,
                      cacheWidth: 640,
                      fit: BoxFit.cover,
                      loadCloud: c.loadCloudImageBytesById,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
