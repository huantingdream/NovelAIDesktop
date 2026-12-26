import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/gallery_models.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

const List<Color> _kCollectionColors = [
  Color(0xFF7C8CFF),
  Color(0xFF56C9A8),
  Color(0xFFF5B041),
  Color(0xFFE77CA8),
  Color(0xFF5BB7F5),
  Color(0xFFB794F4),
  Color(0xFFFF6B7A),
  Color(0xFF34D399),
];

Color galleryCollectionColor(int index) =>
    _kCollectionColors[index.abs() % _kCollectionColors.length];

IconData galleryCollectionIcon(String key) {
  return switch (key) {
    'star' => Icons.star_rounded,
    'person' => Icons.person_outline_rounded,
    'palette' => Icons.palette_outlined,
    'landscape' => Icons.landscape_outlined,
    'book' => Icons.auto_stories_outlined,
    'sparkles' => Icons.auto_awesome_outlined,
    'favorite' => Icons.favorite_outline_rounded,
    _ => Icons.folder_outlined,
  };
}

Future<void> showCollectionEditor(
  BuildContext context,
  AppController c, {
  ValueChanged<String>? onCreated,
  GalleryCollection? existing,
}) async {
  final zh = c.strings.zh;
  var name = existing?.name ?? '';
  var colorIndex =
      existing?.colorIndex ??
      (c.galleryCollections.length % _kCollectionColors.length);
  var iconKey = existing?.iconKey ?? 'folder';

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final palette = StudioPalette.of(ctx);
        return AlertDialog(
          title: Text(
            existing == null
                ? (zh ? '新建画廊分类' : 'New Gallery Album')
                : (zh ? '编辑画廊分类' : 'Edit Gallery Album'),
          ),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    initialValue: existing?.name ?? '',
                    onChanged: (value) => setS(() => name = value),
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: zh ? '分类名称' : 'Album Name',
                      hintText: zh
                          ? '例如：精选角色 / 赛博场景 / 故事插图 / 待修图'
                          : 'e.g. Portraits / Wallpapers / Story Art',
                    ),
                    onFieldSubmitted: (_) {
                      if (name.trim().isNotEmpty) {
                        Navigator.pop(ctx, true);
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  Text(
                    zh ? '标签颜色' : 'Color',
                    style: Theme.of(ctx).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < _kCollectionColors.length; i++)
                        GestureDetector(
                          onTap: () => setS(() => colorIndex = i),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: _kCollectionColors[i],
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colorIndex == i
                                    ? Colors.white
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                            child: colorIndex == i
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    zh ? '分类图标' : 'Icon',
                    style: Theme.of(ctx).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final key in GalleryCollection.iconKeys)
                        GestureDetector(
                          onTap: () => setS(() => iconKey = key),
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: iconKey == key
                                  ? galleryCollectionColor(colorIndex)
                                        .withValues(alpha: 0.2)
                                  : palette.inputBg,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: iconKey == key
                                    ? galleryCollectionColor(colorIndex)
                                    : palette.hairline,
                              ),
                            ),
                            child: Icon(
                              galleryCollectionIcon(key),
                              size: 18,
                              color: iconKey == key
                                  ? galleryCollectionColor(colorIndex)
                                  : palette.mutedText,
                            ),
                          ),
                        ),
                    ],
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
              onPressed: name.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(zh ? '保存' : 'Save'),
            ),
          ],
        );
      },
    ),
  );

  if (ok == true && context.mounted && name.trim().isNotEmpty) {
    if (existing != null &&
        !c.galleryCollections.any((col) => col.id == existing.id)) {
      showStudioFeedback(
        context,
        zh ? '该分类已删除，未保存修改' : 'This album was deleted. Changes were not saved.',
      );
      return;
    }
    final saved = c.upsertGalleryCollection(
      (existing ?? const GalleryCollection(id: '', name: '')).copyWith(
        name: name.trim(),
        colorIndex: colorIndex,
        iconKey: iconKey,
      ),
    );
    if (context.mounted) {
      if (existing == null) {
        onCreated?.call(saved.id);
      }
      showStudioFeedback(
        context,
        existing == null
            ? (zh ? '已创建分类「${saved.name}」' : 'Created album "${saved.name}"')
            : (zh ? '已更新分类「${saved.name}」' : 'Updated album "${saved.name}"'),
      );
    }
  }
}

Future<void> showImageCollections(
  BuildContext context,
  AppController c, {
  ValueChanged<String>? onCreated,
  required List<String> imageKeys,
  String? title,
}) async {
  if (imageKeys.isEmpty) return;
  final zh = c.strings.zh;
  final isSingle = imageKeys.length == 1;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: StudioPalette.of(context).panelBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => ListenableBuilder(
      listenable: c,
      builder: (ctx, _) {
        final palette = StudioPalette.of(ctx);
        final cols = c.galleryCollections;
        final singleAssigned = isSingle
            ? c.collectionIdsForImageKey(imageKeys.first).toSet()
            : <String>{};
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title ??
                            (isSingle
                                ? (zh ? '设置图片分类' : 'Assign Albums')
                                : (zh
                                      ? '为 ${imageKeys.length} 张图片归类'
                                      : 'Categorize ${imageKeys.length} Images')),
                        style: Theme.of(ctx).textTheme.titleSmall,
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        await showCollectionEditor(
                          ctx,
                          c,
                          onCreated: onCreated,
                        );
                      },
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: Text(zh ? '新建分类' : 'New Album'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (cols.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      zh
                          ? '还没有画廊分类，点右上角「新建分类」创建吧！'
                          : 'No albums yet. Tap New Album above to create one.',
                      textAlign: TextAlign.center,
                      style: Theme.of(ctx).textTheme.bodySmall
                          ?.copyWith(color: palette.mutedText),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(ctx).height * 0.48,
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: cols.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (ctx, i) {
                        final col = cols[i];
                        final color = galleryCollectionColor(col.colorIndex);
                        final allHave = isSingle
                            ? singleAssigned.contains(col.id)
                            : imageKeys.every(
                                (k) => c
                                    .collectionIdsForImageKey(k)
                                    .contains(col.id),
                              );
                        return InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            if (isSingle) {
                              c.toggleImageCollection(imageKeys.first, col.id);
                              showStudioFeedback(
                                context,
                                allHave
                                    ? (zh
                                          ? '已移出分类「${col.name}」'
                                          : 'Removed from "${col.name}"')
                                    : (zh
                                          ? '已加入分类「${col.name}」'
                                          : 'Added to "${col.name}"'),
                              );
                            } else {
                              if (allHave) {
                                c.removeImagesFromCollection(imageKeys, col.id);
                                showStudioFeedback(
                                  context,
                                  zh
                                      ? '已将 ${imageKeys.length} 张图片移出「${col.name}」'
                                      : 'Removed ${imageKeys.length} from "${col.name}"',
                                );
                              } else {
                                c.assignImagesToCollection(imageKeys, col.id);
                                showStudioFeedback(
                                  context,
                                  zh
                                      ? '已将 ${imageKeys.length} 张图片加入「${col.name}」'
                                      : 'Added ${imageKeys.length} to "${col.name}"',
                                );
                              }
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: allHave
                                  ? color.withValues(alpha: 0.14)
                                  : palette.elevatedBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: allHave ? color : palette.hairline,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  galleryCollectionIcon(col.iconKey),
                                  size: 18,
                                  color: color,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    col.name,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Icon(
                                  allHave
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 20,
                                  color: allHave ? color : palette.mutedText,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(zh ? '完成' : 'Done'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
