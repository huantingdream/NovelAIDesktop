import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/generation_models.dart';
import '../../core/services/google_drive_service.dart';
import '../../shared/widgets/image_actions.dart';
import '../../shared/widgets/studio_controls.dart';
import '../gallery/gallery_collections.dart';

Future<void> showGeneratedImageActions(
  BuildContext context,
  AppController controller,
  GeneratedImageResult target, {
  Offset? position,
  bool inZoom = false,
}) {
  // A manual save replaces the immutable result. A zoom dialog can still
  // hold its original reference. Never look up the current selection by index.
  final image = controller.currentGeneratedImage(target);
  return showImageActions(
    context,
    controller: controller,
    position: position,
    readBytes: () async => image.bytes,
    isFavorite:
        image.savedPath != null && controller.isFavoriteImage(image.savedPath!),
    onFavorite: () => _organize(context, controller, image, favorite: true),
    onCategorize: () => _organize(context, controller, image, favorite: false),
    onDelete: () => _confirmDeletion(context, controller, image, inZoom),
  );
}

Future<void> _organize(
  BuildContext context,
  AppController controller,
  GeneratedImageResult image, {
  required bool favorite,
}) async {
  final s = controller.strings;
  if (image.savedPath == null) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('保存到本地画廊？', 'Save to local gallery?')),
        content: Text(
          favorite
              ? s.t(
                  '保存这张原图后加入收藏。',
                  'Save this original image to add it to favorites.',
                )
              : s.t(
                  '保存这张原图后选择分类。',
                  'Save this original image to choose a collection.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.t('保存', 'Save')),
          ),
        ],
      ),
    );
    if (!context.mounted || confirmed != true) return;
  }
  try {
    final path = await controller.ensureGeneratedImageSaved(image);
    if (!context.mounted) return;
    if (favorite) {
      controller.toggleFavoriteImage(path);
      showStudioFeedback(
        context,
        controller.isFavoriteImage(path)
            ? s.t('已加入收藏', 'Added to favorites')
            : s.t('已取消收藏', 'Removed from favorites'),
      );
    } else {
      await showImageCollections(
        context,
        controller,
        imageKeys: [controller.galleryKeyForLocalPath(path)],
        title: 'Seed ${image.seed}',
      );
    }
  } on GoogleDriveException catch (e) {
    if (context.mounted) showStudioFeedback(context, e.message);
  }
}

Future<void> _confirmDeletion(
  BuildContext context,
  AppController controller,
  GeneratedImageResult image,
  bool inZoom,
) async {
  final s = controller.strings;
  final unconfirmed = controller.isGeneratedUploadUnconfirmed(image);
  final cloud = controller.hasGeneratedCloudCopy(image);
  final details = [
    if (unconfirmed)
      s.t(
        '未收到 Drive 上传回执，无法确认云端原图。请到画廊核实。仅移出本次创作会保留所有文件。',
        'Drive did not confirm the upload. Check the gallery. Removing from this session keeps all files.',
      )
    else ...[
      if (image.savedPath != null)
        s.t('本地原图将被永久删除。', 'The local original will be permanently deleted.'),
      if (cloud)
        s.t(
          'Google Drive 原图将移入回收站。',
          'The corresponding Google Drive image will move to trash.',
        ),
      if (image.savedPath == null && !cloud)
        s.t('这张图片尚未保存，删除后无法恢复。', 'This unsaved image cannot be recovered.'),
    ],
  ].join('\n');
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(s.t('删除图片？', 'Delete image?')),
      content: Text('Seed ${image.seed}\n\n$details'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(s.t('取消', 'Cancel')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(
            unconfirmed
                ? s.t('仅移出本次创作', 'Remove from session only')
                : s.t('删除', 'Delete'),
          ),
        ),
      ],
    ),
  );
  if (!context.mounted || confirmed != true) return;
  try {
    if (unconfirmed) {
      controller.dismissGeneratedImage(image);
    } else {
      await controller.deleteGeneratedImage(image);
    }
    if (!context.mounted) return;
    if (inZoom && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    } else {
      showStudioFeedback(
        context,
        unconfirmed
            ? s.t('已移出本次创作', 'Removed from session')
            : s.t('图片已删除', 'Image deleted'),
      );
    }
  } on GoogleDriveException catch (e) {
    if (context.mounted) showStudioFeedback(context, e.message);
  }
}
