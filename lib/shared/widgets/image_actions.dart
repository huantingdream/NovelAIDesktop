import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/image_clipboard.dart';
import '../../core/theme/app_theme.dart';
import '../../features/studio/image_tools_dialog.dart';
import 'action_menu_region.dart';
import 'studio_controls.dart';
import 'studio_image_picker.dart';

/// Feedback for a full-screen image belongs above its modal barrier.
class ImagePreviewFrame extends StatelessWidget {
  const ImagePreviewFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ScaffoldMessenger(
    child: Scaffold(backgroundColor: Colors.transparent, body: child),
  );
}

Future<void> copyImageToClipboard(
  BuildContext context,
  AppController controller,
  Future<Uint8List?> Function() readBytes,
) async {
  final s = controller.strings;
  try {
    final bytes = await readBytes();
    if (bytes == null) throw const FormatException();
    await ImageClipboard.copyPng(bytes);
    if (context.mounted) {
      showStudioFeedback(context, s.t('图片已复制', 'Image copied'));
    }
  } catch (_) {
    if (context.mounted) {
      showStudioFeedback(
        context,
        s.t(
          '复制失败，请检查原图是否可用',
          'Could not copy the image. Check that the original is available.',
        ),
      );
    }
  }
}

Future<void> showImageActions(
  BuildContext context, {
  required AppController controller,
  Offset? position,
  required Future<Uint8List?> Function() readBytes,
  required bool isFavorite,
  required VoidCallback onFavorite,
  required VoidCallback onCategorize,
  required VoidCallback onDelete,
  VoidCallback? onSelect,
  VoidCallback? onDownload,
}) async {
  final s = controller.strings;
  final actions = <(IconData, String, VoidCallback)>[
    (
      Icons.copy_rounded,
      s.t('复制图片', 'Copy image'),
      () => copyImageToClipboard(context, controller, readBytes),
    ),
    (
      Icons.layers_outlined,
      s.t('用于生图…', 'Use for generation…'),
      () => chooseStudioImageUse(context, controller, readBytes),
    ),
    (
      Icons.auto_fix_high_outlined,
      s.t('图片工具…', 'Image tools…'),
      () => showStudioImageTools(context, controller, readBytes: readBytes),
    ),
    (Icons.folder_outlined, s.t('加入分类', 'Add to collection'), onCategorize),
    (
      isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      isFavorite
          ? s.t('取消收藏', 'Remove from favorites')
          : s.t('加入收藏', 'Add to favorites'),
      onFavorite,
    ),
    if (onDownload != null)
      (Icons.download_rounded, s.t('下载到本地', 'Download to device'), onDownload),
    if (onSelect != null)
      (Icons.check_box_outlined, s.t('多选', 'Select multiple'), onSelect),
    (Icons.delete_outline_rounded, s.t('删除图片', 'Delete image'), onDelete),
  ];

  final palette = StudioPalette.of(context);
  final error = Theme.of(context).colorScheme.error;
  Color? color(int i) => i == actions.length - 1 ? error : null;
  final choice = DesktopPlatform.isMobile
      ? await showModalBottomSheet<int>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          backgroundColor: palette.panelBg,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
          ),
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.hairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                    itemCount: actions.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (_, i) => ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      dense: true,
                      leading: Icon(
                        actions[i].$1,
                        size: 20,
                        color: color(i) ?? palette.mutedText,
                      ),
                      title: Text(
                        actions[i].$2,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: color(i),
                        ),
                      ),
                      onTap: () => Navigator.of(ctx).pop(i),
                    ),
                  ),
                ),
              ],
            ),
          ),
        )
      : await showMenu<int>(
          context: context,
          position: actionMenuPosition(context, position),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: StudioPalette.of(context).hairline),
          ),
          color: StudioPalette.of(context).panelBg,
          constraints: const BoxConstraints(minWidth: 154, maxWidth: 280),
          items: [
            for (var i = 0; i < actions.length; i++)
              PopupMenuItem<int>(
                value: i,
                height: 40,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(actions[i].$1, size: 18, color: color(i)),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        actions[i].$2,
                        style: TextStyle(color: color(i)),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
  if (choice != null && context.mounted) actions[choice].$3();
}
