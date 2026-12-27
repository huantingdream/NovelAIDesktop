import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../../core/models/story_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/story_book_files.dart';
import '../../core/theme/app_theme.dart';

part 'story_art_controls.dart';

/// Both the reading surface and the editor accept this local drag payload.
/// The receiver resolves the ID against its current book at drop time.
class StoryArtDrag {
  const StoryArtDrag({required this.storyId, required this.illustrationId});

  final String storyId;
  final String illustrationId;
}

typedef StoryArtAnchor = ({String chapterId, int offset});
typedef StoryArtPosition = ({StoryIllustration image, int offset, bool cover});
typedef StoryArtLoader = Future<Uint8List?> Function(String id);

/// The native clipboard accepts PNG. Only convert the copy, leaving the
/// embedded original (including animation frames) untouched for EPUB / Drive.
Future<Uint8List> storyClipboardPng(Uint8List original) async {
  if (BookPicture.validate(original) == 'png') return original;
  final codec = await ui.instantiateImageCodec(original);
  try {
    final frame = await codec.getNextFrame();
    try {
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const FormatException();
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

String storyParagraphAt(String text, int offset) {
  var start = 0;
  var previous = 0;
  for (final gap in RegExp(r'\r?\n(?:[ \t]*\r?\n)+').allMatches(text)) {
    if (gap.end > offset) {
      final paragraph = text.substring(start, gap.start).trim();
      if (paragraph.isNotEmpty) return paragraph;
    }
    previous = start;
    start = gap.end;
  }
  final tail = text.substring(start).trim();
  if (tail.isNotEmpty) return tail;
  return text.substring(previous).trim();
}

/// Flutter text selection and the stored chapter slices both use UTF-16.
int safeStoryOffset(String text, int offset) {
  final n = offset.clamp(0, text.length);
  if (n == 0 || n == text.length) return n;
  final unit = text.codeUnitAt(n);
  final low = unit >= 0xdc00 && unit <= 0xdfff;
  return low || (unit == 10 && text.codeUnitAt(n - 1) == 13) ? n + 1 : n;
}

StoryArtAnchor storyArtAnchor(
  StoryBook book,
  String chapterId,
  TextSelection selection, {
  String previewText = '',
}) {
  final chapter = book.chapter(chapterId);
  final text = chapter?.text ?? book.content;
  var end = selection.isValid
      ? selection.end.clamp(0, text.length)
      : text.length;
  var range = selection.isValid && !selection.isCollapsed;
  if (previewText.isNotEmpty) {
    final match = text.indexOf(previewText);
    if (match >= 0) {
      end = match + previewText.length;
      range = true;
    }
  }
  if (book.chapters.isEmpty) return (chapterId: '', offset: -1);
  // A selection up to the next heading belongs to the selected chapter.
  final target = chapter ?? book.atOffset(range && end > 0 ? end - 1 : end);
  return (
    chapterId: target.id,
    offset: safeStoryOffset(
      target.text,
      end - (chapter == null ? book.startOf(target.id) : 0),
    ),
  );
}

List<StoryIllustration> storyStripImages(StoryDocument doc, String chapterId) =>
    [
      for (final image in doc.bookImages)
        if (chapterId.isEmpty ||
            image.chapterId.isEmpty ||
            image.chapterId == chapterId)
          image,
    ];

/// Convert chapter anchors to offsets in the current view in a single pass.
/// Story-level legacy images have no chapter. Show them once in the full book
/// and keep them available in the strip when navigating individual chapters.
List<StoryArtPosition> storyArtPositions(StoryDocument doc, String chapterId) {
  if (doc.illustrations.isEmpty && doc.coverImagePath.isEmpty) return const [];
  final whole = chapterId.isEmpty;
  final starts = <String, ({int base, String text})>{};
  var length = 0;
  final book = doc.book;
  for (final chapter in book.chapters) {
    if (!whole && chapter.id != chapterId) continue;
    final text = whole ? chapter.text : book.editorText(chapterId)!;
    starts[chapter.id] = (base: length, text: text);
    length += text.length;
    if (!whole) break;
  }
  final entries = <StoryArtPosition>[];
  // A cover at the first position can double as the first inline image.
  // Different presentations of a shared file are independent placements.
  final seen = <(int, String, int, String, String)>{};
  void add(StoryIllustration image, int offset, {bool cover = false}) {
    final keys = [
      if (image.id.isNotEmpty) 'id:${image.id}',
      if (image.imagePath.isNotEmpty) 'file:${image.imagePath}',
      if (image.cloudFileId.isNotEmpty) 'cloud:${image.cloudFileId}',
      if (image.assetHash.isNotEmpty) 'asset:${image.assetHash}',
    ];
    (int, String, int, String, String) placement(String key) =>
        (offset, key, image.widthPercent, image.alignment, image.caption);
    if (keys.any((key) => seen.contains(placement(key)))) return;
    for (final key in keys) {
      seen.add(placement(key));
    }
    entries.add((offset: offset, image: image, cover: cover));
  }

  if (whole) {
    final cover = doc.coverIllustration;
    if (cover != null) {
      add(cover, 0, cover: true);
    } else if (doc.coverImagePath.isNotEmpty) {
      add(
        StoryIllustration(
          id: '',
          imagePath: doc.coverImagePath,
          caption: doc.title,
          coverOnly: true,
        ),
        0,
        cover: true,
      );
    }
  }
  for (final image in doc.bookImages) {
    if (image.coverOnly) continue;
    final chapter = starts[image.chapterId];
    if (chapter != null) {
      final local = image.offset < 0
          ? chapter.text.length
          : safeStoryOffset(chapter.text, image.offset);
      add(image, chapter.base + local);
    } else if (whole && image.chapterId.isEmpty) {
      add(image, image.offset < 0 ? length : image.offset.clamp(0, length));
    }
  }
  final sorted = entries.indexed.toList()
    ..sort((a, b) {
      final order = a.$2.offset.compareTo(b.$2.offset);
      return order == 0 ? a.$1.compareTo(b.$1) : order;
    });
  return sorted.map((e) => e.$2).toList(growable: false);
}

class StoryArtImage extends StatelessWidget {
  const StoryArtImage({
    super.key,
    required this.image,
    required this.zh,
    this.loadCloud,
    this.fit = BoxFit.contain,
    this.cacheWidth,
  });

  final StoryIllustration image;
  final bool zh;
  final StoryArtLoader? loadCloud;
  final BoxFit fit;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final needsSync = image.assetHash.isNotEmpty;
    final missing = needsSync
        ? (zh ? '图片暂不可用，请重新同步' : 'Image unavailable. Sync again.')
        : (zh ? '图片暂不可用' : 'Image unavailable');
    Widget unavailable() => Tooltip(
      message: missing,
      // Leave long press to the surrounding illustration action menu.
      triggerMode: TooltipTriggerMode.manual,
      child: LayoutBuilder(
        builder: (context, box) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                image.isCloud && !needsSync
                    ? Icons.cloud_outlined
                    : Icons.broken_image_outlined,
                size: math.min(box.maxHeight, 22.0),
                color: StudioPalette.of(context).mutedText,
              ),
              if (box.maxWidth >= 170 && box.maxHeight >= 90) ...[
                const SizedBox(height: 8),
                Text(
                  missing,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    Widget cloud() {
      // Synced assets must pass the story asset store's verification. Only
      // legacy Drive links can fall back to the original gallery download.
      if (needsSync || loadCloud == null || !image.isCloud) {
        return unavailable();
      }
      return _CloudArt(
        key: ValueKey(image.cloudFileId),
        id: image.cloudFileId,
        load: loadCloud!,
        unavailable: unavailable(),
        fit: fit,
        cacheWidth: cacheWidth,
      );
    }

    if (!image.isLocal) return cloud();
    return Image.file(
      File(image.imagePath),
      fit: fit,
      cacheWidth: cacheWidth,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => cloud(),
    );
  }
}

class _CloudArt extends StatefulWidget {
  const _CloudArt({
    super.key,
    required this.id,
    required this.load,
    required this.unavailable,
    required this.fit,
    required this.cacheWidth,
  });

  final String id;
  final StoryArtLoader load;
  final Widget unavailable;
  final BoxFit fit;
  final int? cacheWidth;

  @override
  State<_CloudArt> createState() => _CloudArtState();
}

class _CloudArtState extends State<_CloudArt> {
  // Loading an uncached image notifies the controller. Defer until after build.
  late final Future<Uint8List?> _bytes = Future.microtask(
    () => mounted ? widget.load(widget.id) : null,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _bytes,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(
          child: SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      }
      final bytes = snapshot.data;
      if (bytes == null) return widget.unavailable;
      return Image.memory(
        bytes,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => widget.unavailable,
      );
    },
  );
}

Future<void> showStoryArtwork(
  BuildContext context, {
  required StoryIllustration image,
  required bool zh,
  required bool isCover,
  required StoryArtLoader loadCloud,
  required ValueChanged<String> onAction,
}) => showDialog<void>(
  context: context,
  builder: (ctx) {
    final size = MediaQuery.sizeOf(ctx);
    final small = size.width < 580 || size.height < 520;
    final palette = StudioPalette.of(ctx);
    void act(String value) {
      Navigator.pop(ctx);
      onAction(value);
    }

    return Dialog(
      insetPadding: EdgeInsets.all(small ? 8 : 28),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 960),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      image.caption.isEmpty
                          ? (zh ? '故事插图' : 'Illustration')
                          : image.caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                  ),
                  if (image.id.isNotEmpty) ...[
                    if (image.isPortrait)
                      IconButton(
                        icon: const Icon(
                          Icons.person_search_outlined,
                          size: 19,
                        ),
                        tooltip: zh ? '用于生图参考' : 'Use for generation',
                        onPressed: () => act('reference'),
                      )
                    else
                      IconButton(
                        key: const ValueKey('story-art-dialog-edit'),
                        icon: const Icon(Icons.tune_rounded, size: 19),
                        tooltip: zh ? '编辑插图' : 'Edit illustration',
                        onPressed: () => act('edit'),
                      ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      tooltip: zh ? '复制图片' : 'Copy image',
                      onPressed: () => act('copy'),
                    ),
                    if (!isCover && !image.isPortrait)
                      IconButton(
                        icon: const Icon(Icons.book_outlined, size: 19),
                        tooltip: zh ? '设为封面' : 'Set Cover',
                        onPressed: () => act('cover'),
                      ),
                    IconButton(
                      icon: const Icon(Icons.link_off_rounded, size: 18),
                      tooltip: zh ? '移除关联' : 'Remove',
                      onPressed: () => act('unlink'),
                    ),
                  ],
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(zh ? '关闭' : 'Close'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ColoredBox(
                color: palette.canvasBg,
                child: InteractiveViewer(
                  key: const ValueKey('story-art-viewer'),
                  maxScale: 6,
                  child: SizedBox.expand(
                    child: StoryArtImage(
                      image: image,
                      zh: zh,
                      loadCloud: loadCloud,
                    ),
                  ),
                ),
              ),
            ),
            if (image.excerpt.isNotEmpty && size.height > 320)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: Text(
                  image.excerpt,
                  maxLines: small ? 2 : 4,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  },
);

class StoryInlineArt extends StatefulWidget {
  const StoryInlineArt({
    super.key,
    required this.position,
    required this.zh,
    required this.loadCloud,
    required this.onTap,
    this.storyId = '',
    this.onEdit,
    this.onMove,
    this.onResize,
  });

  final StoryArtPosition position;
  final bool zh;
  final StoryArtLoader loadCloud;
  final VoidCallback onTap;
  final String storyId;
  final VoidCallback? onEdit;
  final VoidCallback? onMove;
  final ValueChanged<int>? onResize;

  @override
  State<StoryInlineArt> createState() => _StoryInlineArtState();
}
