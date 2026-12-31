import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/drive_models.dart';
import '../../core/models/gallery_models.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/story_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/png_metadata.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/action_menu_region.dart';
import '../../shared/widgets/image_actions.dart';
import '../../shared/widgets/preset_categories.dart';
import '../../shared/widgets/split_image_compare.dart';
import '../../shared/widgets/studio_controls.dart';
import 'gallery_collections.dart';
import 'gallery_sweep.dart';

Future<void> _saveCloudImage(
  BuildContext context,
  AppController c,
  DriveCloudImage item,
) async {
  try {
    final saved = await c.downloadCloudImageToLocal(item);
    if (!context.mounted) return;
    showStudioFeedback(
      context,
      c.strings.zh ? '已保存至本地：$saved' : 'Saved locally: $saved',
    );
  } catch (e) {
    if (context.mounted) showStudioFeedback(context, e.toString());
  }
}

typedef _PreviewMenu<T> = void Function(
  BuildContext context,
  T item,
  Offset position,
  VoidCallback onDelete,
);

class GalleryPage extends StatefulWidget {
  const GalleryPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  static const String _kFavoritesFilter = '__favorites__';
  static const String _kUncategorizedFilter = '__uncategorized__';

  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  int _sourceTab = 0; // 0: Local, 1: Google Drive Cloud
  String _selectedCollectionId =
      ''; // '', _kFavoritesFilter, _kUncategorizedFilter, or collection.id
  String _selectedFolder = '';
  GallerySortMode _sortMode = GallerySortMode.newest;
  GalleryGroupMode _groupMode = GalleryGroupMode.flat;
  int _gridDensity = 1; // 0: compact, 1: standard, 2: large
  bool _showSidebar = true;
  bool _foldersExpanded = false;
  bool _batchMode = false;
  bool _trashingCloud = false;
  final _batchBarKey = GlobalKey();
  final Set<String> _batchSelectedIds = {};

  String? _selectedPath;
  String? _selectedCloudId;
  String? _attemptedLocalMetaPath;
  String? _attemptedInspectorCloudId;
  int _visibleCount = 60;
  Timer? _cloudAutoCheckTimer;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
  }

  void _syncCloudAutoCheckTimer() {
    _cloudAutoCheckTimer?.cancel();
    _cloudAutoCheckTimer = null;
    if (_sourceTab == 1 && widget.controller.drive.isConnected) {
      _cloudAutoCheckTimer = Timer.periodic(const Duration(seconds: 35), (_) {
        if (!mounted ||
            _sourceTab != 1 ||
            widget.controller.destination != AppDestination.gallery ||
            widget.controller.isAppBackgrounded) {
          return;
        }
        if (widget.controller.drive.isConnected) {
          unawaited(widget.controller.checkCloudImagesForUpdates(silent: true));
        }
      });
    }
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 360) {
      final total = _sourceTab == 0
          ? widget.controller.galleryItems.length
          : widget.controller.cloudImages.length;
      if (_visibleCount < total) {
        setState(() => _visibleCount += 60);
      }
    }
  }

  @override
  void dispose() {
    _cloudAutoCheckTimer?.cancel();
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _selectLocalItem(GalleryItem item) {
    setState(() => _selectedPath = item.path);
    unawaited(widget.controller.ensureGalleryMetaLoaded(item.path));
  }

  void _selectCloudItem(DriveCloudImage item) {
    setState(() => _selectedCloudId = item.id);
    unawaited(widget.controller.loadCloudImageBytes(item));
  }

  void _toggleBatchSelection(String id) {
    setState(() {
      if (_batchSelectedIds.contains(id)) {
        _batchSelectedIds.remove(id);
      } else {
        _batchSelectedIds.add(id);
      }
    });
  }

  Widget _sweepGrid(Widget grid, {required bool isCloud}) {
    return GallerySweep(
      key: ValueKey(isCloud ? 'cloud-sweep' : 'local-sweep'),
      controller: _scrollCtrl,
      enabled: _batchMode,
      selected: _batchSelectedIds,
      onChange: (ids, select) {
        if (!_batchMode || isCloud != (_sourceTab == 1)) return;
        setState(() {
          if (select) {
            _batchSelectedIds.addAll(ids);
          } else {
            _batchSelectedIds.removeAll(ids);
          }
        });
      },
      child: grid,
    );
  }

  void _enterBatchModeWith(
    String id, {
    required bool isCloud,
    BuildContext? preview,
  }) {
    if (!mounted || isCloud != (_sourceTab == 1)) return;
    if (preview != null) {
      if (!preview.mounted || ModalRoute.of(preview)?.isCurrent != true) return;
      Navigator.of(preview).pop();
    }
    if (DesktopPlatform.isMobile) {
      unawaited(HapticFeedback.mediumImpact());
    }
    setState(() {
      _batchMode = true;
      _batchSelectedIds.add(id);
    });
  }

  void _showLocalMenu(
    BuildContext ctx,
    GalleryItem item,
    Offset position, [
    VoidCallback? previewDelete,
  ]) {
    final c = widget.controller;
    final isFavorite =
        c.galleryItems
            .where((i) => i.path == item.path)
            .firstOrNull
            ?.isFavorite ??
        item.isFavorite;
    unawaited(
      showImageActions(
        ctx,
        controller: c,
        position: position,
        readBytes: () => File(item.path).readAsBytes(),
        isFavorite: isFavorite,
        onFavorite: () => c.toggleFavoriteImage(item.path),
        onCategorize: () => _assignLocal(item),
        onDelete: previewDelete ?? () => _confirmDelete(item),
        onSelect: () => _enterBatchModeWith(
          item.path,
          isCloud: false,
          preview: previewDelete == null ? null : ctx,
        ),
      ),
    );
  }

  void _showCloudMenu(
    BuildContext ctx,
    DriveCloudImage item,
    Offset position, [
    VoidCallback? previewDelete,
  ]) {
    final c = widget.controller;
    unawaited(
      showImageActions(
        ctx,
        controller: c,
        position: position,
        readBytes: () => c.loadCloudImageBytes(item),
        isFavorite: c.isCloudFavorite(item),
        onFavorite: () => c.toggleCloudFavorite(item),
        onCategorize: () => _assignCloud(item),
        onDownload: () => _saveCloudImage(ctx, c, item),
        onDelete: previewDelete ?? () => _confirmDeleteCloud(item),
        onSelect: () => _enterBatchModeWith(
          item.id,
          isCloud: true,
          preview: previewDelete == null ? null : ctx,
        ),
      ),
    );
  }

  Future<void> _assignLocal(GalleryItem item) => _openAssignCollectionsModal(
    imageKeys: [widget.controller.galleryKeyForLocalPath(item.path)],
    title: item.fileName,
  );

  Future<void> _assignCloud(DriveCloudImage item) =>
      _openAssignCollectionsModal(
        imageKeys: [widget.controller.galleryKeyForCloudImage(item)],
        title: item.name,
      );

  void _selectCreatedCollection(String id) {
    if (mounted) setState(() => _selectedCollectionId = id);
  }

  Future<void> _openCollectionEditor({GalleryCollection? existing}) =>
      showCollectionEditor(
        context,
        widget.controller,
        existing: existing,
        onCreated: _selectCreatedCollection,
      );

  Future<void> _confirmDeleteCollection(GalleryCollection col) async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          zh ? '删除画廊分类「${col.name}」？' : 'Delete Album "${col.name}"?',
        ),
        content: Text(
          zh ? '仅删除该分类标签，不会删除任何本地或云端原图文件。' : 'This only removes the album label. Your image files will NOT be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '删除分类' : 'Delete Album'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      c.deleteGalleryCollection(col.id);
      if (_selectedCollectionId == col.id && mounted) {
        setState(() => _selectedCollectionId = '');
      }
      if (mounted) {
        showStudioFeedback(
          context,
          zh ? '已删除分类「${col.name}」' : 'Deleted album "${col.name}"',
        );
      }
    }
  }

  Future<void> _openAssignCollectionsModal({
    required List<String> imageKeys,
    String? title,
  }) => showImageCollections(
    context,
    widget.controller,
    imageKeys: imageKeys,
    title: title,
    onCreated: _selectCreatedCollection,
  );

  Future<void> _openAttachToStoryDialog({
    String imagePath = '',
    String cloudFileId = '',
    required String caption,
    BuildContext? preview,
  }) async {
    final c = widget.controller;
    final t = c.strings.t;
    final stories = c.stories;
    if (stories.isEmpty) return;
    var story = c.activeStory;
    var setAsCover = false;
    var portrait = false;
    String? entryId;
    var saving = false;
    String? error;

    List<DropdownMenuItem<String>> choices(Map<String, String> names) {
      final seen = <String>{};
      final duplicates = {
        for (final name in names.values)
          if (!seen.add(name)) name,
      };
      final counts = <String, int>{};
      return [
        for (final item in names.entries)
          DropdownMenuItem(
            value: item.key,
            child: Text(
              duplicates.contains(item.value)
                  ? '#${counts.update(item.value, (n) => n + 1, ifAbsent: () => 1)} · ${item.value}'
                  : item.value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ];
    }

    Future<void> submit(BuildContext ctx, StateSetter setS) async {
      if (!mounted || saving) return;
      if (!portrait) {
        Navigator.pop(ctx, true);
        return;
      }
      final id = entryId;
      if (id == null) return;
      setS(() {
        saving = true;
        error = null;
      });
      String? failure;
      try {
        final result = await c.attachLorePortrait(
          storyId: story.id,
          entryId: id,
          imagePath: imagePath,
          cloudFileId: cloudFileId,
        );
        if (result == null) {
          failure = t(
            '故事或词条已失效，请重新选择。',
            'The story or entry is no longer available.',
          );
        }
      } catch (_) {
        failure = t(
          '无法读取或保存原图，请检查图片、连接和存储空间后重试。',
          'Could not load or save the original. Check the image, connection and available storage.',
        );
      }
      if (!ctx.mounted) return;
      if (!mounted || failure == null) {
        Navigator.pop(ctx, mounted);
      } else {
        setS(() {
          saving = false;
          error = failure;
        });
      }
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final entries = {
            for (final entry in story.lorebook)
              if (entry.id.isNotEmpty)
                entry.id: entry.name.trim().isEmpty
                    ? t('未命名词条', 'Unnamed entry')
                    : entry.name.trim(),
          };
          return PopScope(
            canPop: !saving,
            child: AlertDialog(
              scrollable: true,
              title: Text(t('关联图片到故事', 'Attach Image to Story')),
              content: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: story.id,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: t('选择目标故事', 'Target Story'),
                      ),
                      items: choices({for (final s in stories) s.id: s.title}),
                      onChanged: saving
                          ? null
                          : (v) {
                              if (v == null || v == story.id) return;
                              setS(() {
                                story = stories.firstWhere((s) => s.id == v);
                                entryId = null;
                                setAsCover = false;
                                error = null;
                              });
                            },
                    ),
                    const SizedBox(height: 10),
                    StudioSwitchRow(
                      label: t('关联到设定集立绘', 'Attach as lorebook portrait'),
                      subtitle: entries.isEmpty
                          ? t(
                              '此故事暂无设定词条。',
                              'This story has no lorebook entries.',
                            )
                          : null,
                      enabled: !saving && (portrait || entries.isNotEmpty),
                      value: portrait,
                      onChanged: (v) => setS(() {
                        portrait = v;
                        entryId = null;
                        setAsCover = false;
                        error = null;
                      }),
                    ),
                    if (portrait && entries.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: ValueKey(story.id),
                        initialValue: entryId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: t('选择设定词条', 'Lorebook entry'),
                        ),
                        items: choices(entries),
                        onChanged: saving
                            ? null
                            : (v) => setS(() {
                                entryId = v;
                                error = null;
                              }),
                      ),
                    ],
                    if (!portrait && imagePath.isNotEmpty)
                      StudioSwitchRow(
                        label: t('同时设为该故事封面', 'Also set as story cover'),
                        value: setAsCover,
                        onChanged: (v) => setS(() => setAsCover = v),
                      ),
                    if (error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(ctx, false),
                  child: Text(t('取消', 'Cancel')),
                ),
                FilledButton(
                  onPressed: saving || portrait && entryId == null
                      ? null
                      : () => submit(ctx, setS),
                  child: Text(
                    saving ? t('正在关联…', 'Attaching…') : t('确认关联', 'Attach'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (ok != true || !mounted) return;
    final feedback = preview != null && preview.mounted ? preview : context;
    if (!feedback.mounted) return;
    if (!portrait) {
      final attached = c.attachImageToStory(
        storyId: story.id,
        imagePath: imagePath,
        cloudFileId: cloudFileId,
        caption: caption,
        setAsCover: setAsCover,
      );
      if (attached == null) {
        showStudioFeedback(
          feedback,
          t('目标故事已删除，未关联图片', 'The story was deleted. Image not attached.'),
        );
        return;
      }
    }
    final target =
        c.stories.where((s) => s.id == story.id).firstOrNull ?? story;
    final entry = target.lorebook.where((e) => e.id == entryId).firstOrNull;
    showStudioFeedback(
      feedback,
      portrait
          ? t(
              '已为《${target.title}》的「${entry?.name ?? ""}」关联立绘',
              'Attached portrait to ${entry?.name ?? ""} in "${target.title}"',
            )
          : t('已关联到故事《${target.title}》', 'Attached to "${target.title}"'),
      actionLabel: t('查看故事', 'Open Story'),
      onAction: () {
        if (preview != null &&
            preview.mounted &&
            ModalRoute.isCurrentOf(preview) == true) {
          Navigator.pop(preview);
        }
        c.returnToStoryStudio(storyId: story.id);
      },
    );
  }

  Future<void> _inspectExternalPng() async {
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
        zh ? '已解析「${file.name}」参数并导入创作台' : 'Imported ${file.name} to Studio',
        actionLabel: zh ? '前往创作' : 'Open Studio',
        onAction: () =>
            widget.controller.selectDestination(AppDestination.studio),
      );
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, e.toString());
    }
  }

  Future<bool> _confirmDelete(GalleryItem item) async {
    final zh = widget.controller.strings.zh;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '删除本地图片？' : 'Delete Local Image?'),
        content: Text(
          zh
              ? '将从磁盘永久删除：${item.fileName}'
              : 'Permanently delete ${item.fileName} from disk?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '确认删除' : 'Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    try {
      await widget.controller.deleteGalleryImage(item.path);
      if (!mounted) return true;
      setState(() {
        if (_selectedPath == item.path) _selectedPath = null;
        if (_sourceTab == 0) _batchSelectedIds.remove(item.path);
      });
      showStudioFeedback(
        context,
        zh ? '已删除本地图片：${item.fileName}' : 'Deleted ${item.fileName}',
      );
      return true;
    } catch (e) {
      if (mounted) showStudioFeedback(context, e.toString());
      return false;
    }
  }

  void _batchFeedback(String message) {
    final height = _batchMode
        ? _batchBarKey.currentContext?.size?.height
        : null;
    showStudioFeedback(context, message, bottomClearance: height ?? 0);
  }

  void _resetGalleryScroll() {
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
  }

  Future<void> _confirmBatchDeleteLocal([Set<String>? visibleIds]) async {
    final targets = visibleIds == null
        ? _batchSelectedIds.toSet()
        : _batchSelectedIds.where(visibleIds.contains).toSet();
    if (targets.isEmpty) return;
    final c = widget.controller;
    final zh = c.strings.zh;
    final count = targets.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '批量删除 $count 张本地图片？' : 'Delete $count Local Images?'),
        content: Text(
          zh
              ? '所选的 $count 张图片将从磁盘永久删除，操作不可撤销。'
              : 'Permanently delete $count selected images from disk?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '确认删除' : 'Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final n = await c.deleteGalleryImagesBatch(targets);
      if (!mounted) return;
      if (_sourceTab == 0 && _batchMode) {
        setState(() {
          _batchSelectedIds.removeAll(targets);
          if (_batchSelectedIds.isEmpty) _batchMode = false;
        });
      }
      _batchFeedback(zh ? '已批量删除 $n 张本地图片' : 'Deleted $n local images');
    } catch (e) {
      if (mounted) _batchFeedback(e.toString());
    }
  }

  bool _sameDrive(AppController c, GoogleDriveConfig drive) =>
      c == widget.controller && c.isCurrentDrive(drive);

  Future<void> _confirmBatchDeleteCloud([Set<String>? visibleIds]) async {
    if (_trashingCloud || _sourceTab != 1 || _batchSelectedIds.isEmpty) return;
    final c = widget.controller;
    final zh = c.strings.zh;
    final drive = c.drive;
    final targets = c.cloudImages
        .where(
          (image) =>
              _batchSelectedIds.contains(image.id) &&
              (visibleIds == null || visibleIds.contains(image.id)),
        )
        .toList(growable: false);
    final count = targets.length;
    if (count == 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '批量删除 $count 张云端图片？' : 'Delete $count cloud images?'),
        content: Text(
          zh
              ? '所选的 $count 张云端图片将移入 Google Drive 回收站，可在 Drive 中还原。本地图片不受影响。'
              : 'Move $count images to Google Drive Trash? You can restore them in Drive. Local images will be kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '移入回收站' : 'Move to Trash'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || _sourceTab != 1 || !_batchMode) return;
    if (!_sameDrive(c, drive)) {
      showStudioFeedback(
        context,
        zh ? 'Drive 连接已变更，请重新选择' : 'Drive changed. Select the images again.',
      );
      return;
    }
    setState(() => _trashingCloud = true);
    try {
      final removed = await c.trashCloudImages(targets);
      if (!mounted) return;
      if (_sameDrive(c, drive) && _sourceTab == 1) {
        setState(() {
          if (removed.contains(_selectedCloudId)) _selectedCloudId = null;
          if (!_batchMode) return;
          _batchSelectedIds.removeAll(removed);
          if (_batchSelectedIds.isEmpty) _batchMode = false;
        });
      }
      final failed = count - removed.length;
      final result = zh
          ? '已将 ${removed.length} 张云端图片移入 Google Drive 回收站'
          : 'Moved ${removed.length} images to Google Drive Trash';
      _batchFeedback(
        failed == 0
            ? result
            : zh
            ? '$result，$failed 张失败'
            : '$result. $failed failed.',
      );
    } catch (e) {
      if (mounted) showStudioFeedback(context, e.toString());
    } finally {
      if (mounted) setState(() => _trashingCloud = false);
    }
  }

  Future<bool> _confirmDeleteCloud(DriveCloudImage item) async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final drive = c.drive;
    var permanent = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(zh ? '删除 Google Drive 云端图片？' : 'Delete Cloud Image?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                zh ? '将删除云端文件：${item.name}' : 'Delete Drive file: ${item.name}',
              ),
              const SizedBox(height: 10),
              CheckboxListTile(
                value: permanent,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                title: Text(
                  zh
                      ? '彻底永久删除（不勾选则移入 Drive 回收站，可随时还原）'
                      : 'Permanently delete (unchecked moves to Drive Trash)',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                onChanged: (v) => setS(() => permanent = v ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                permanent
                    ? (zh ? '永久删除' : 'Delete Forever')
                    : (zh ? '移入回收站' : 'Move to Trash'),
              ),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return false;
    if (!_sameDrive(c, drive)) {
      showStudioFeedback(
        context,
        zh ? 'Drive 连接已变更，请重新选择' : 'Drive changed. Select the images again.',
      );
      return false;
    }
    try {
      await c.deleteCloudImage(item, permanent: permanent);
      if (!mounted) return true;
      setState(() {
        if (_selectedCloudId == item.id) _selectedCloudId = null;
        if (_sourceTab == 1) _batchSelectedIds.remove(item.id);
      });
      showStudioFeedback(
        context,
        permanent
            ? (zh ? '已永久删除云端图片：${item.name}' : 'Deleted ${item.name}')
            : (zh
                  ? '已移入 Google Drive 回收站：${item.name}'
                  : 'Moved ${item.name} to Drive Trash'),
      );
      return true;
    } catch (e) {
      if (mounted) {
        showStudioFeedback(context, e.toString());
      }
      return false;
    }
  }

  void _openLocalLightbox(List<GalleryItem> list, int initialIndex) {
    if (list.isEmpty) return;
    showDialog<void>(
      context: context,
      useSafeArea: false,
      barrierColor: Colors.black.withValues(alpha: 0.94),
      builder: (_) => ImagePreviewFrame(
        child: _LocalImageLightbox(
          controller: widget.controller,
          items: list,
          initialIndex: initialIndex.clamp(0, list.length - 1),
          onCategorize: _assignLocal,
          onMenu: _showLocalMenu,
          onAttachToStory: (ctx, item) => _openAttachToStoryDialog(
            preview: ctx,
            imagePath: item.path,
            caption: item.fileName,
          ),
          onDelete: _confirmDelete,
        ),
      ),
    );
  }

  void _openCloudLightbox(List<DriveCloudImage> list, int initialIndex) {
    if (list.isEmpty) return;
    showDialog<void>(
      context: context,
      useSafeArea: false,
      barrierColor: Colors.black.withValues(alpha: 0.94),
      builder: (_) => ImagePreviewFrame(
        child: _CloudImageLightbox(
          controller: widget.controller,
          items: list,
          initialIndex: initialIndex.clamp(0, list.length - 1),
          onCategorize: _assignCloud,
          onMenu: _showCloudMenu,
          onAttachToStory: (ctx, item) => _openAttachToStoryDialog(
            preview: ctx,
            cloudFileId: item.id,
            caption: item.name,
          ),
          onDelete: _confirmDeleteCloud,
        ),
      ),
    );
  }

  List<GalleryItem> _filterAndSortLocal(AppController c, String query) {
    final list = c.galleryItems.where((item) {
      final key = c.galleryKeyForLocalPath(item.path);
      final colIds = c.collectionIdsForImageKey(key);
      if (_selectedCollectionId == _kFavoritesFilter && !item.isFavorite) {
        return false;
      } else if (_selectedCollectionId == _kUncategorizedFilter &&
          colIds.isNotEmpty) {
        return false;
      } else if (_selectedCollectionId.isNotEmpty &&
          _selectedCollectionId != _kFavoritesFilter &&
          _selectedCollectionId != _kUncategorizedFilter &&
          !colIds.contains(_selectedCollectionId)) {
        return false;
      }
      if (_selectedFolder.isNotEmpty && item.folderName != _selectedFolder) {
        return false;
      }
      if (query.isEmpty) return true;
      final meta = item.meta;
      return item.fileName.toLowerCase().contains(query) ||
          item.folderName.toLowerCase().contains(query) ||
          (meta?.prompt.toLowerCase().contains(query) ?? false) ||
          (meta?.negative.toLowerCase().contains(query) ?? false) ||
          (meta?.modelLabel.toLowerCase().contains(query) ?? false) ||
          (meta?.seed?.toString().contains(query) ?? false);
    }).toList();

    switch (_sortMode) {
      case GallerySortMode.newest:
        list.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      case GallerySortMode.oldest:
        list.sort((a, b) => a.modifiedAt.compareTo(b.modifiedAt));
      case GallerySortMode.nameAsc:
        list.sort((a, b) => a.fileName.compareTo(b.fileName));
      case GallerySortMode.sizeDesc:
        list.sort((a, b) => b.fileSize.compareTo(a.fileSize));
    }
    return list;
  }

  List<DriveCloudImage> _filterAndSortCloud(AppController c, String query) {
    final list = c.cloudImages.where((img) {
      if (_selectedCollectionId == _kFavoritesFilter &&
          !c.isCloudFavorite(img)) {
        return false;
      }
      final key = c.galleryKeyForCloudImage(img);
      final colIds = c.collectionIdsForImageKey(key);
      if (_selectedCollectionId == _kUncategorizedFilter && colIds.isNotEmpty) {
        return false;
      } else if (_selectedCollectionId.isNotEmpty &&
          _selectedCollectionId != _kFavoritesFilter &&
          _selectedCollectionId != _kUncategorizedFilter &&
          !colIds.contains(_selectedCollectionId)) {
        return false;
      }
      if (_selectedFolder.isNotEmpty && img.folderPath != _selectedFolder) {
        return false;
      }
      if (query.isEmpty) return true;
      return img.name.toLowerCase().contains(query) ||
          img.folderPath.toLowerCase().contains(query) ||
          (img.meta?.prompt.toLowerCase().contains(query) ?? false) ||
          (img.meta?.negative.toLowerCase().contains(query) ?? false) ||
          (img.meta?.modelLabel.toLowerCase().contains(query) ?? false) ||
          (img.meta?.seed?.toString().contains(query) ?? false);
    }).toList();

    switch (_sortMode) {
      case GallerySortMode.newest:
        list.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      case GallerySortMode.oldest:
        list.sort((a, b) => a.modifiedAt.compareTo(b.modifiedAt));
      case GallerySortMode.nameAsc:
        list.sort((a, b) => a.name.compareTo(b.name));
      case GallerySortMode.sizeDesc:
        list.sort((a, b) => b.size.compareTo(a.size));
    }
    return list;
  }

  Map<String, int> _computeCollectionCounts(
    AppController c, {
    required bool isCloud,
  }) {
    final counts = <String, int>{};
    if (isCloud) {
      counts[''] = c.cloudImages.length;
      var fav = 0;
      var uncat = 0;
      for (final img in c.cloudImages) {
        if (c.isCloudFavorite(img)) fav++;
        final colIds = c.collectionIdsForImageKey(
          c.galleryKeyForCloudImage(img),
        );
        if (colIds.isEmpty) {
          uncat++;
        } else {
          for (final id in colIds) {
            counts[id] = (counts[id] ?? 0) + 1;
          }
        }
      }
      counts[_kFavoritesFilter] = fav;
      counts[_kUncategorizedFilter] = uncat;
    } else {
      counts[''] = c.galleryItems.length;
      var fav = 0;
      var uncat = 0;
      for (final item in c.galleryItems) {
        if (item.isFavorite) fav++;
        final colIds = c.collectionIdsForImageKey(
          c.galleryKeyForLocalPath(item.path),
        );
        if (colIds.isEmpty) {
          uncat++;
        } else {
          for (final id in colIds) {
            counts[id] = (counts[id] ?? 0) + 1;
          }
        }
      }
      counts[_kFavoritesFilter] = fav;
      counts[_kUncategorizedFilter] = uncat;
    }
    return counts;
  }

  String _dateKey(DateTime dt) {
    String pad(int n) => n.toString().padLeft(2, '0');
    final local = dt.toLocal();
    return '${local.year}-${pad(local.month)}-${pad(local.day)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final query = _searchCtrl.text.trim().toLowerCase();
    final isCloud = _sourceTab == 1;

    final localFolders =
        c.galleryItems.map((i) => i.folderName).toSet().toList()..sort();
    final cloudFolders = c.cloudImages.map((i) => i.folderPath).toSet().toList()
      ..sort();
    final activeFolders = isCloud ? cloudFolders : localFolders;
    final collectionCounts = _computeCollectionCounts(c, isCloud: isCloud);
    final colColorById = <String, Color>{
      for (final col in c.galleryCollections)
        col.id: galleryCollectionColor(col.colorIndex),
    };

    return CallbackShortcuts(
      bindings: {
        if (_batchMode)
          const SingleActivator(LogicalKeyboardKey.escape): () => setState(() {
            _batchMode = false;
            _batchSelectedIds.clear();
          }),
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 960;
          final isCompact = constraints.maxWidth < 700;

          return Column(
            children: [
              // Top Toolbar
              Container(
                color: palette.panelBg,
                padding: EdgeInsets.fromLTRB(
                  isCompact ? 10 : 14,
                  8,
                  isCompact ? 10 : 14,
                  8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (isWide)
                          StudioTopPill(
                            icon: Icons.view_sidebar_outlined,
                            tooltip: zh ? '显示/隐藏分类栏' : 'Toggle Albums Rail',
                            active: _showSidebar,
                            onTap: () =>
                                setState(() => _showSidebar = !_showSidebar),
                          ),
                        StudioSegment<int>(
                          compact: true,
                          items: [
                            (
                              value: 0,
                              icon: Icons.folder_outlined,
                              label: zh
                                  ? '本地 (${c.galleryItems.length})'
                                  : 'Local (${c.galleryItems.length})',
                            ),
                            (
                              value: 1,
                              icon: Icons.cloud_outlined,
                              label: zh
                                  ? 'Drive (${c.cloudImages.length})'
                                  : 'Drive (${c.cloudImages.length})',
                            ),
                          ],
                          selected: _sourceTab,
                          onChanged: (v) {
                            setState(() {
                              _sourceTab = v;
                              _selectedFolder = '';
                              _batchMode = false;
                              _batchSelectedIds.clear();
                              _visibleCount = 60;
                            });
                            _resetGalleryScroll();
                            if (v == 1 && c.drive.isConnected) {
                              if (c.cloudImages.isEmpty &&
                                  !c.isLoadingCloudImages) {
                                unawaited(c.refreshCloudImages(silent: true));
                              } else {
                                unawaited(
                                  c.checkCloudImagesForUpdates(
                                    silent: true,
                                    force: true,
                                  ),
                                );
                              }
                            }
                            _syncCloudAutoCheckTimer();
                          },
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: isCompact ? 140 : 180,
                            maxWidth: isCompact ? 220 : 250,
                          ),
                          child: TextField(
                            controller: _searchCtrl,
                            decoration: InputDecoration(
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                size: 15,
                              ),
                              hintText: zh
                                  ? '搜文件名 / 提示词 / Seed...'
                                  : 'Search prompt, seed...',
                              suffixIcon: _searchCtrl.text.isNotEmpty
                                  ? IconButton(
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 14,
                                      ),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        setState(() {});
                                      },
                                    )
                                  : null,
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        // Sort Menu
                        PopupMenuButton<GallerySortMode>(
                          tooltip: zh ? '排序方式' : 'Sort',
                          initialValue: _sortMode,
                          onSelected: (m) => setState(() => _sortMode = m),
                          itemBuilder: (_) => GallerySortMode.values
                              .map(
                                (m) => PopupMenuItem(
                                  value: m,
                                  child: Text(m.label(zh)),
                                ),
                              )
                              .toList(),
                          child: Container(
                            height: 28,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: BoxDecoration(
                              color: palette.inputBg,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(color: palette.hairline),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.sort_rounded,
                                  size: 14,
                                  color: palette.mutedText,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _sortMode.label(zh),
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ),
                        // Group toggle: Flat vs By Date
                        StudioTopPill(
                          icon: _groupMode == GalleryGroupMode.byDate
                              ? Icons.calendar_view_day_rounded
                              : Icons.grid_view_rounded,
                          label: _groupMode.label(zh),
                          active: _groupMode == GalleryGroupMode.byDate,
                          onTap: () => setState(() {
                            _groupMode = _groupMode == GalleryGroupMode.flat
                                ? GalleryGroupMode.byDate
                                : GalleryGroupMode.flat;
                          }),
                        ),
                        // Multi-select Batch Mode
                        StudioTopPill(
                          icon: Icons.checklist_rounded,
                          label: _batchMode
                              ? (zh ? '退出多选' : 'Done')
                              : (zh ? '多选整理' : 'Select'),
                          active: _batchMode,
                          onTap: () => setState(() {
                            _batchMode = !_batchMode;
                            _batchSelectedIds.clear();
                          }),
                        ),
                        if (!isCompact)
                          StudioTopPill(
                            icon: switch (_gridDensity) {
                              0 => Icons.grid_on_rounded,
                              2 => Icons.crop_portrait_rounded,
                              _ => Icons.apps_rounded,
                            },
                            tooltip: zh ? '切换缩略图密度' : 'Grid Density',
                            onTap: () => setState(
                              () => _gridDensity = (_gridDensity + 1) % 3,
                            ),
                          ),
                        if (!isCloud) ...[
                          StudioTopPill(
                            icon: Icons.refresh_rounded,
                            tooltip: zh ? '刷新本地画廊' : 'Refresh',
                            onTap: () {
                              if (!c.isScanningGallery) {
                                unawaited(c.refreshGallery());
                                showStudioFeedback(
                                  context,
                                  zh ? '正在刷新本地画廊…' : 'Refreshing gallery…',
                                );
                              }
                            },
                          ),
                          if (!DesktopPlatform.isMobile)
                            StudioTopPill(
                              icon: Icons.folder_open_rounded,
                              label: isCompact
                                  ? null
                                  : (zh ? '打开目录' : 'Folder'),
                              tooltip: zh ? '打开本地存图目录' : 'Open Folder',
                              onTap: () {
                                if (c.effectiveSaveRootDir.isNotEmpty) {
                                  unawaited(
                                    PlatformOpener.openDirectory(
                                      c.effectiveSaveRootDir,
                                    ),
                                  );
                                }
                              },
                            ),
                        ] else ...[
                          StudioTopPill(
                            icon: Icons.refresh_rounded,
                            label:
                                (c.isLoadingCloudImages ||
                                    c.isCheckingCloudUpdates)
                                ? (zh ? '检测中...' : 'Checking...')
                                : (isCompact
                                      ? null
                                      : (zh ? '刷新云端' : 'Refresh')),
                            tooltip: zh
                                ? '增量检测并刷新 Google Drive（未变动图片不重载）'
                                : 'Incremental Drive Refresh',
                            onTap: () async {
                              if (!c.drive.isConnected ||
                                  c.isLoadingCloudImages ||
                                  c.isCheckingCloudUpdates) {
                                return;
                              }
                              try {
                                final diff = await c.checkCloudImagesForUpdates(
                                  silent: false,
                                  force: true,
                                );
                                if (!context.mounted) return;
                                if (!diff.hasChanges) {
                                  showStudioFeedback(
                                    context,
                                    zh
                                        ? '云端图库已是最新（无变动）'
                                        : 'Cloud gallery is already up to date',
                                  );
                                } else {
                                  final parts = <String>[
                                    if (diff.added > 0)
                                      zh
                                          ? '新增 ${diff.added} 张'
                                          : '+${diff.added}',
                                    if (diff.updated > 0)
                                      zh
                                          ? '更新 ${diff.updated} 张'
                                          : '~${diff.updated}',
                                    if (diff.removed > 0)
                                      zh
                                          ? '移除 ${diff.removed} 张'
                                          : '-${diff.removed}',
                                  ];
                                  showStudioFeedback(
                                    context,
                                    zh
                                        ? '云端图库已增量更新：${parts.join(" · ")}'
                                        : 'Cloud updated: ${parts.join(", ")}',
                                  );
                                }
                              } catch (e) {
                                if (!context.mounted) return;
                                showStudioFeedback(context, e.toString());
                              }
                            },
                          ),
                          if (c.drive.isConnected)
                            FilledButton.tonalIcon(
                              onPressed: c.isSyncingCloudImages
                                  ? null
                                  : () async {
                                      try {
                                        final n = await c
                                            .syncCloudImagesToLocal();
                                        if (!context.mounted) return;
                                        showStudioFeedback(
                                          context,
                                          n > 0
                                              ? (zh
                                                    ? '已下载 $n 张云端图片到本地画廊${n == 40 ? '，可再次点击下载下一批' : ''}'
                                                    : 'Downloaded $n cloud image(s) locally${n == 40 ? '. Click again for the next batch.' : ''}')
                                              : (zh
                                                    ? '云端图片均已同步到本地'
                                                    : 'Cloud images are already synced locally'),
                                        );
                                      } catch (e) {
                                        if (!context.mounted) return;
                                        showStudioFeedback(
                                          context,
                                          e.toString(),
                                        );
                                      }
                                    },
                              icon: c.isSyncingCloudImages
                                  ? const SizedBox(
                                      width: 13,
                                      height: 13,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.download_rounded,
                                      size: 15,
                                    ),
                              label: Text(
                                isCompact
                                    ? (zh ? '同步到本地' : 'Sync')
                                    : (zh ? '批量下载到本地' : 'Sync to Local'),
                              ),
                            ),
                        ],
                        FilledButton.tonalIcon(
                          onPressed: _inspectExternalPng,
                          icon: const Icon(
                            Icons.image_search_outlined,
                            size: 15,
                          ),
                          label: Text(
                            isCompact
                                ? (zh ? 'PNG 导参' : 'Import PNG')
                                : (zh ? '外部 PNG 读图导参' : 'Import External PNG'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                    // Compact / Mobile Horizontal Category & Folder Strip
                    if (!isWide) ...[
                      const SizedBox(height: 8),
                      _buildCompactCategoryStrip(
                        context,
                        c,
                        zh,
                        activeFolders: activeFolders,
                        counts: collectionCounts,
                      ),
                    ],
                  ],
                ),
              ),
              Container(height: 1, color: palette.hairline),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isWide && _showSidebar) ...[
                      SizedBox(
                        width: 214,
                        child: _buildCategorySidebar(
                          context,
                          c,
                          zh,
                          isCloud: isCloud,
                          activeFolders: activeFolders,
                          counts: collectionCounts,
                        ),
                      ),
                      Container(width: 1, color: palette.hairline),
                    ],
                    Expanded(
                      child: isCloud
                          ? _buildCloudGalleryBody(
                              context,
                              c,
                              zh,
                              query,
                              colColorById: colColorById,
                              showSideInspector: constraints.maxWidth >= 1080,
                            )
                          : _buildLocalGalleryBody(
                              context,
                              c,
                              zh,
                              query,
                              colColorById: colColorById,
                              showSideInspector: constraints.maxWidth >= 1080,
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

  Widget _buildCompactCategoryStrip(
    BuildContext context,
    AppController c,
    bool zh, {
    required List<String> activeFolders,
    required Map<String, int> counts,
  }) {
    final palette = StudioPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _FolderPill(
                label: '${zh ? "全部" : "All"} (${counts[""] ?? 0})',
                selected:
                    _selectedCollectionId.isEmpty && _selectedFolder.isEmpty,
                onTap: () => setState(() {
                  _selectedCollectionId = '';
                  _selectedFolder = '';
                }),
              ),
              const SizedBox(width: 5),
              _FolderPill(
                icon: Icons.favorite_rounded,
                dotColor: Colors.pinkAccent,
                label:
                    '${zh ? "收藏" : "Fav"} (${counts[_kFavoritesFilter] ?? 0})',
                selected: _selectedCollectionId == _kFavoritesFilter,
                onTap: () => setState(() {
                  _selectedCollectionId =
                      _selectedCollectionId == _kFavoritesFilter
                      ? ''
                      : _kFavoritesFilter;
                }),
              ),
              const SizedBox(width: 5),
              _FolderPill(
                label:
                    '${zh ? "未分类" : "Uncategorized"} (${counts[_kUncategorizedFilter] ?? 0})',
                selected: _selectedCollectionId == _kUncategorizedFilter,
                onTap: () => setState(() {
                  _selectedCollectionId =
                      _selectedCollectionId == _kUncategorizedFilter
                      ? ''
                      : _kUncategorizedFilter;
                }),
              ),
              for (final col in c.galleryCollections) ...[
                const SizedBox(width: 5),
                GestureDetector(
                  onLongPress: () => _showCollectionActionsSheet(col),
                  onSecondaryTapUp: (_) => _showCollectionActionsSheet(col),
                  child: _FolderPill(
                    dotColor: galleryCollectionColor(col.colorIndex),
                    label: '${col.name} (${counts[col.id] ?? 0})',
                    selected: _selectedCollectionId == col.id,
                    onTap: () => setState(() {
                      _selectedCollectionId = _selectedCollectionId == col.id
                          ? ''
                          : col.id;
                    }),
                  ),
                ),
                if (_selectedCollectionId == col.id) ...[
                  const SizedBox(width: 4),
                  _FolderPill(
                    icon: Icons.edit_outlined,
                    label: zh ? '管理' : 'Edit',
                    selected: false,
                    onTap: () => _showCollectionActionsSheet(col),
                  ),
                ],
              ],
              const SizedBox(width: 5),
              _FolderPill(
                icon: Icons.add_rounded,
                label: zh ? '新建分类' : 'New Album',
                selected: false,
                onTap: () => _openCollectionEditor(),
              ),
              if (activeFolders.length > 1) ...[
                const SizedBox(width: 5),
                PopupMenuButton<String>(
                  tooltip: zh ? '按磁盘/云端目录筛选' : 'Filter by folder',
                  onSelected: (f) => setState(() => _selectedFolder = f),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: '',
                      child: Text(zh ? '全部目录' : 'All Folders'),
                    ),
                    const PopupMenuDivider(),
                    for (final f in activeFolders)
                      PopupMenuItem(value: f, child: Text(f)),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _selectedFolder.isNotEmpty
                          ? palette.accentSoft
                          : palette.inputBg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _selectedFolder.isNotEmpty
                            ? Theme.of(context).colorScheme.primary
                            : palette.hairline,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.folder_outlined,
                          size: 12,
                          color: _selectedFolder.isNotEmpty
                              ? Theme.of(context).colorScheme.primary
                              : palette.mutedText,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _selectedFolder.isEmpty
                              ? (zh ? '按目录' : 'Folders')
                              : _selectedFolder,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: _selectedFolder.isNotEmpty
                                ? Theme.of(context).colorScheme.primary
                                : palette.mutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  void _showCollectionActionsSheet(GalleryCollection col) {
    final zh = widget.controller.strings.zh;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: StudioPalette.of(context).panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                galleryCollectionIcon(col.iconKey),
                color: galleryCollectionColor(col.colorIndex),
              ),
              title: Text(col.name),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(zh ? '重命名 / 修改颜色图标' : 'Edit Album'),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_openCollectionEditor(existing: col));
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline_rounded,
                color: Theme.of(ctx).colorScheme.error,
              ),
              title: Text(
                zh ? '删除分类（不删图片）' : 'Delete Album',
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
              onTap: () {
                Navigator.pop(ctx);
                unawaited(_confirmDeleteCollection(col));
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategorySidebar(
    BuildContext context,
    AppController c,
    bool zh, {
    required bool isCloud,
    required List<String> activeFolders,
    required Map<String, int> counts,
  }) {
    final palette = StudioPalette.of(context);
    final cols = c.galleryCollections;

    return Container(
      color: palette.sidebarBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
            child: Row(
              children: [
                Text(
                  zh ? '画廊分类' : 'ALBUMS',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                StudioTopPill(
                  icon: Icons.create_new_folder_outlined,
                  tooltip: zh ? '新建自定义分类' : 'New Album',
                  accent: true,
                  onTap: () => _openCollectionEditor(),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              children: [
                _SidebarNavRow(
                  icon: Icons.photo_library_outlined,
                  label: zh ? '全部图片' : 'All Images',
                  count: counts[''] ?? 0,
                  selected:
                      _selectedCollectionId.isEmpty && _selectedFolder.isEmpty,
                  onTap: () => setState(() {
                    _selectedCollectionId = '';
                    _selectedFolder = '';
                  }),
                ),
                _SidebarNavRow(
                  icon: Icons.favorite_rounded,
                  iconColor: Colors.pinkAccent,
                  label: zh ? '我的收藏' : 'Favorites',
                  count: counts[_kFavoritesFilter] ?? 0,
                  selected: _selectedCollectionId == _kFavoritesFilter,
                  onTap: () => setState(() {
                    _selectedCollectionId = _kFavoritesFilter;
                    _selectedFolder = '';
                  }),
                ),
                _SidebarNavRow(
                  icon: Icons.inbox_outlined,
                  label: zh ? '未分类' : 'Uncategorized',
                  count: counts[_kUncategorizedFilter] ?? 0,
                  selected: _selectedCollectionId == _kUncategorizedFilter,
                  onTap: () => setState(() {
                    _selectedCollectionId = _kUncategorizedFilter;
                    _selectedFolder = '';
                  }),
                ),
                const SizedBox(height: 8),
                Divider(height: 1, color: palette.hairline),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Row(
                    children: [
                      Text(
                        zh
                            ? '自定义分类 (${cols.length})'
                            : 'Albums (${cols.length})',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: palette.mutedText),
                      ),
                    ],
                  ),
                ),
                if (cols.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                    child: OutlinedButton.icon(
                      onPressed: () => _openCollectionEditor(),
                      icon: const Icon(Icons.add_rounded, size: 14),
                      label: Text(zh ? '新建首个分类' : 'Create Album'),
                    ),
                  )
                else
                  for (final col in cols)
                    _SidebarNavRow(
                      key: ValueKey(col.id),
                      icon: galleryCollectionIcon(col.iconKey),
                      iconColor: galleryCollectionColor(col.colorIndex),
                      label: col.name,
                      count: counts[col.id] ?? 0,
                      selected: _selectedCollectionId == col.id,
                      trailing: PopupMenuButton<String>(
                        padding: EdgeInsets.zero,
                        iconSize: 14,
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          size: 14,
                          color: palette.mutedText,
                        ),
                        onSelected: (v) {
                          if (v == 'edit') {
                            unawaited(_openCollectionEditor(existing: col));
                          } else if (v == 'delete') {
                            unawaited(_confirmDeleteCollection(col));
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'edit',
                            child: Text(zh ? '编辑分类' : 'Edit'),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(
                              zh ? '删除分类' : 'Delete',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                      onTap: () => setState(() {
                        _selectedCollectionId = col.id;
                        _selectedFolder = '';
                      }),
                    ),
                if (activeFolders.length > 1) ...[
                  const SizedBox(height: 8),
                  Divider(height: 1, color: palette.hairline),
                  const SizedBox(height: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(7),
                    onTap: () =>
                        setState(() => _foldersExpanded = !_foldersExpanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 5,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _foldersExpanded
                                ? Icons.expand_more_rounded
                                : Icons.chevron_right_rounded,
                            size: 15,
                            color: palette.mutedText,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            zh
                                ? '存储目录 (${activeFolders.length})'
                                : 'Folders (${activeFolders.length})',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: palette.mutedText),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_foldersExpanded)
                    for (final f in activeFolders)
                      _SidebarNavRow(
                        icon: Icons.subdirectory_arrow_right_rounded,
                        label: f,
                        count: isCloud
                            ? c.cloudImages
                                  .where((i) => i.folderPath == f)
                                  .length
                            : c.galleryItems
                                  .where((i) => i.folderName == f)
                                  .length,
                        selected: _selectedFolder == f,
                        onTap: () => setState(() {
                          _selectedFolder = _selectedFolder == f ? '' : f;
                        }),
                      ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalGalleryBody(
    BuildContext context,
    AppController c,
    bool zh,
    String query, {
    required Map<String, Color> colColorById,
    required bool showSideInspector,
  }) {
    final palette = StudioPalette.of(context);
    final filtered = _filterAndSortLocal(c, query);
    final paged = filtered.take(_visibleCount).toList();
    final selectedItem = _selectedPath != null
        ? filtered.where((i) => i.path == _selectedPath).firstOrNull
        : (filtered.isNotEmpty ? filtered.first : null);

    if (showSideInspector &&
        selectedItem != null &&
        selectedItem.meta == null &&
        _attemptedLocalMetaPath != selectedItem.path) {
      final path = selectedItem.path;
      _attemptedLocalMetaPath = path;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(c.ensureGalleryMetaLoaded(path));
      });
    }

    if (filtered.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.photo_library_outlined,
                size: 42,
                color: palette.mutedText,
              ),
              const SizedBox(height: 10),
              Text(
                _selectedCollectionId.isNotEmpty || _selectedFolder.isNotEmpty
                    ? (zh ? '当前分类下还没有图片' : 'No images in this category')
                    : (zh ? '当前存图目录下还没有图片' : 'No images found in save folder'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              if (_selectedCollectionId.isNotEmpty ||
                  _selectedFolder.isNotEmpty)
                OutlinedButton(
                  onPressed: () => setState(() {
                    _selectedCollectionId = '';
                    _selectedFolder = '';
                  }),
                  child: Text(zh ? '查看全部图片' : 'Show All Images'),
                )
              else
                Text(
                  c.effectiveSaveRootDir.isEmpty
                      ? (zh
                            ? '请先在「设置」中指定本地保存目录'
                            : 'Configure a save folder in Settings')
                      : c.effectiveSaveRootDir,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final inspectorW = showSideInspector ? 350.0 : 0.0;
        final availW = constraints.maxWidth - inspectorW;
        final targetTileW = switch (_gridDensity) {
          0 => 132.0,
          2 => 230.0,
          _ => 172.0,
        };
        final gridCols = (availW / targetTileW).floor().clamp(2, 7);

        Widget buildTile(GalleryItem item, int indexInFiltered) {
          final key = c.galleryKeyForLocalPath(item.path);
          final colIds = c.collectionIdsForImageKey(key);
          final colColors = [
            for (final id in colIds)
              if (colColorById.containsKey(id)) colColorById[id]!,
          ];
          final isChecked = _batchSelectedIds.contains(item.path);
          final active = showSideInspector && selectedItem?.path == item.path;

          return GallerySweepTile(
            id: item.path,
            child: _GalleryThumbCard(
              key: ValueKey('local-tile-${item.path}'),
              item: item,
              active: active,
              batchMode: _batchMode,
              batchChecked: isChecked,
              collectionDots: colColors,
              onTap: () {
                if (_batchMode) {
                  _toggleBatchSelection(item.path);
                } else if (!showSideInspector) {
                  // On phones & narrow windows, single tap opens the swipeable
                  // fullscreen viewer immediately!
                  _selectLocalItem(item);
                  _openLocalLightbox(filtered, indexInFiltered);
                } else {
                  _selectLocalItem(item);
                }
              },
              onDoubleTap: (!showSideInspector || _batchMode)
                  ? null
                  : () {
                      _selectLocalItem(item);
                      _openLocalLightbox(filtered, indexInFiltered);
                    },
              zh: zh,
              onMenu: (position) => _showLocalMenu(context, item, position),
              onToggleFavorite: () {
                c.toggleFavoriteImage(item.path);
                showStudioFeedback(
                  context,
                  item.isFavorite
                      ? (zh ? '已取消收藏' : 'Removed from favorites')
                      : (zh ? '已加入收藏' : 'Added to favorites'),
                );
              },
            ),
          );
        }

        final Widget gridArea;
        if (_groupMode == GalleryGroupMode.byDate) {
          final grouped = <String, List<({GalleryItem item, int idx})>>{};
          for (var i = 0; i < paged.length; i++) {
            final d = _dateKey(paged[i].modifiedAt);
            grouped.putIfAbsent(d, () => []).add((item: paged[i], idx: i));
          }
          gridArea = CustomScrollView(
            controller: _scrollCtrl,
            slivers: [
              for (final entry in grouped.entries) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
                    child: Row(
                      children: [
                        Text(
                          entry.key,
                          style: StudioFonts.monoStyle(
                            size: 12,
                            weight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          zh
                              ? '${entry.value.length} 张'
                              : '${entry.value.length} imgs',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: palette.mutedText),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(height: 1, color: palette.hairline),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: gridCols,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.78,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (ctx, i) =>
                          buildTile(entry.value[i].item, entry.value[i].idx),
                      childCount: entry.value.length,
                      addAutomaticKeepAlives: false,
                    ),
                  ),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 20)),
            ],
          );
        } else {
          gridArea = GridView.builder(
            controller: _scrollCtrl,
            scrollCacheExtent: const ScrollCacheExtent.pixels(300),
            addAutomaticKeepAlives: false,
            padding: const EdgeInsets.all(12),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: gridCols,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.78,
            ),
            itemCount: paged.length,
            itemBuilder: (context, idx) => buildTile(paged[idx], idx),
          );
        }

        final mainCol = Column(
          children: [
            Expanded(child: _sweepGrid(gridArea, isCloud: false)),
            if (_batchMode)
              _buildBatchActionBar(
                context,
                c,
                zh,
                isCloud: false,
                visibleIds: filtered.map((e) => e.path).toList(),
                onAssignCategory: () {
                  final visible = filtered.map((e) => e.path).toSet();
                  _openAssignCollectionsModal(
                    imageKeys: _batchSelectedIds
                        .where(visible.contains)
                        .map(c.galleryKeyForLocalPath)
                        .toList(),
                  );
                },
              ),
          ],
        );

        if (!showSideInspector || selectedItem == null) {
          return mainCol;
        }

        final selectedIdx = filtered.indexWhere(
          (e) => e.path == selectedItem.path,
        );
        return Row(
          children: [
            Expanded(child: mainCol),
            Container(width: 1, color: palette.hairline),
            SizedBox(
              width: 350,
              child: Material(
                color: palette.panelBg,
                child: _buildLocalInspector(
                  context,
                  selectedItem,
                  zh,
                  onZoom: () => _openLocalLightbox(
                    filtered,
                    selectedIdx < 0 ? 0 : selectedIdx,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildCloudGalleryBody(
    BuildContext context,
    AppController c,
    bool zh,
    String query, {
    required Map<String, Color> colColorById,
    required bool showSideInspector,
  }) {
    final palette = StudioPalette.of(context);
    if (!c.drive.isConnected) {
      return Center(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 42,
                color: palette.mutedText,
              ),
              const SizedBox(height: 10),
              Text(
                zh ? '尚未连接 Google Drive' : 'Google Drive Not Connected',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Text(
                zh ? '前往「设置 → 存图与 Drive」连接后，即可直接浏览 Chrome 插件与桌面端历史上传的全部云端图片。' : 'Connect Google Drive in Settings to browse & import your cloud images.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => c.selectDestination(AppDestination.settings),
                child: Text(zh ? '前往设置连接 Drive' : 'Go to Settings'),
              ),
            ],
          ),
        ),
      );
    }

    if (!c.drive.hasDriveFileScope && c.cloudImages.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lock_open_rounded,
                size: 40,
                color: Color(0xFFF59E0B),
              ),
              const SizedBox(height: 10),
              Text(
                zh
                    ? '需要授权 Google Drive 文件权限以访问云端图片'
                    : 'Authorize Google Drive file scope to view cloud images',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Text(
                zh ? '当前授权缺少 drive.file 权限。点击下方重新授权一次即可在专用目录中上传与浏览生成图片！' : 'Re-authorize once with drive.file and drive.appdata scopes to upload and browse cloud images.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: c.isConnectingDrive
                    ? null
                    : () async {
                        try {
                          await c.connectGoogleDrive();
                          if (mounted) _syncCloudAutoCheckTimer();
                        } catch (e) {
                          if (!context.mounted) return;
                          showStudioFeedback(context, e.toString());
                        }
                      },
                child: Text(zh ? '立即授权并扫描云图' : 'Authorize & Scan Drive'),
              ),
            ],
          ),
        ),
      );
    }

    if (c.isLoadingCloudImages && c.cloudImages.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          primary: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(strokeWidth: 2.2),
              const SizedBox(height: 10),
              Text(
                zh
                    ? '正在扫描 Google Drive 中的历史图片...'
                    : 'Scanning Google Drive images...',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    final filtered = _filterAndSortCloud(c, query);

    if (filtered.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_done_outlined,
                size: 42,
                color: palette.mutedText,
              ),
              const SizedBox(height: 10),
              Text(
                _selectedCollectionId.isNotEmpty || _selectedFolder.isNotEmpty
                    ? (zh ? '当前分类下暂无云端图片' : 'No cloud images in this category')
                    : (zh
                          ? '云端目录「${c.drive.folderPath}/」暂未找到匹配图片'
                          : 'No images found in Drive folder "${c.drive.folderPath}/"'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ],
          ),
        ),
      );
    }

    final paged = filtered.take(_visibleCount).toList();
    final selectedCloud = _selectedCloudId != null
        ? filtered.where((i) => i.id == _selectedCloudId).firstOrNull
        : filtered.first;

    if (showSideInspector &&
        selectedCloud != null &&
        c.cachedCloudImageBytes(selectedCloud.id) == null &&
        !c.isLoadingCloudImage(selectedCloud.id) &&
        _attemptedInspectorCloudId != selectedCloud.id) {
      final target = selectedCloud;
      _attemptedInspectorCloudId = target.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(c.loadCloudImageBytes(target));
      });
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final inspectorW = showSideInspector ? 350.0 : 0.0;
        final availW = constraints.maxWidth - inspectorW;
        final targetTileW = switch (_gridDensity) {
          0 => 132.0,
          2 => 230.0,
          _ => 172.0,
        };
        final gridCols = (availW / targetTileW).floor().clamp(2, 7);

        Widget buildTile(DriveCloudImage img, int idxInFiltered) {
          final key = c.galleryKeyForCloudImage(img);
          final colColors = [
            for (final id in c.collectionIdsForImageKey(key))
              if (colColorById.containsKey(id)) colColorById[id]!,
          ];
          final active = showSideInspector && selectedCloud?.id == img.id;
          return GallerySweepTile(
            id: img.id,
            child: _CloudThumbCard(
              key: ValueKey('cloud-tile-${img.id}'),
              image: img,
              thumbListenable: c.cloudThumbListenable(img),
              active: active,
              batchMode: _batchMode,
              batchChecked: _batchSelectedIds.contains(img.id),
              collectionDots: colColors,
              onRequestThumbnail: () =>
                  unawaited(c.ensureCloudThumbnailLoaded(img)),
              onTap: () {
                if (_batchMode) {
                  _toggleBatchSelection(img.id);
                } else if (!showSideInspector) {
                  _selectCloudItem(img);
                  _openCloudLightbox(filtered, idxInFiltered);
                } else {
                  _selectCloudItem(img);
                }
              },
              onDoubleTap: (!showSideInspector || _batchMode)
                  ? null
                  : () {
                      _selectCloudItem(img);
                      _openCloudLightbox(filtered, idxInFiltered);
                    },
              zh: zh,
              isFavorite: c.isCloudFavorite(img),
              onToggleFavorite: () => c.toggleCloudFavorite(img),
              onMenu: (position) => _showCloudMenu(context, img, position),
            ),
          );
        }

        final Widget gridArea;
        if (_groupMode == GalleryGroupMode.byDate) {
          final grouped = <String, List<({DriveCloudImage item, int idx})>>{};
          for (var i = 0; i < paged.length; i++) {
            final d = _dateKey(paged[i].modifiedAt);
            grouped.putIfAbsent(d, () => []).add((item: paged[i], idx: i));
          }
          gridArea = CustomScrollView(
            controller: _scrollCtrl,
            slivers: [
              for (final entry in grouped.entries) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
                    child: Row(
                      children: [
                        Text(
                          entry.key,
                          style: StudioFonts.monoStyle(
                            size: 12,
                            weight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          zh
                              ? '${entry.value.length} 张'
                              : '${entry.value.length} imgs',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: palette.mutedText),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(height: 1, color: palette.hairline),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: gridCols,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.78,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (ctx, i) =>
                          buildTile(entry.value[i].item, entry.value[i].idx),
                      childCount: entry.value.length,
                      addAutomaticKeepAlives: false,
                    ),
                  ),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 20)),
            ],
          );
        } else {
          gridArea = GridView.builder(
            controller: _scrollCtrl,
            scrollCacheExtent: const ScrollCacheExtent.pixels(300),
            addAutomaticKeepAlives: false,
            padding: const EdgeInsets.all(12),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: gridCols,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.78,
            ),
            itemCount: paged.length,
            itemBuilder: (context, idx) => buildTile(paged[idx], idx),
          );
        }

        final mainCol = Column(
          children: [
            Expanded(child: _sweepGrid(gridArea, isCloud: true)),
            if (_batchMode)
              _buildBatchActionBar(
                context,
                c,
                zh,
                isCloud: true,
                visibleIds: filtered.map((e) => e.id).toList(),
                onAssignCategory: () {
                  final visible = filtered.map((e) => e.id).toSet();
                  _openAssignCollectionsModal(
                    imageKeys: _batchSelectedIds
                        .where(visible.contains)
                        .map(c.galleryKeyForCloudId)
                        .toList(),
                  );
                },
              ),
          ],
        );

        if (!showSideInspector || selectedCloud == null) {
          return mainCol;
        }

        final selectedCloudIdx = filtered.indexWhere(
          (e) => e.id == selectedCloud.id,
        );
        return Row(
          children: [
            Expanded(child: mainCol),
            Container(width: 1, color: palette.hairline),
            SizedBox(
              width: 350,
              child: Material(
                color: palette.panelBg,
                child: _buildCloudInspector(
                  context,
                  selectedCloud,
                  zh,
                  onZoom: () => _openCloudLightbox(
                    filtered,
                    selectedCloudIdx < 0 ? 0 : selectedCloudIdx,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBatchActionBar(
    BuildContext context,
    AppController c,
    bool zh, {
    required bool isCloud,
    required List<String> visibleIds,
    required VoidCallback onAssignCategory,
  }) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final visibleSet = visibleIds.toSet();
    final activeIds = _batchSelectedIds.where(visibleSet.contains).toSet();
    final selectedCount = activeIds.length;
    final allSelected =
        visibleSet.isNotEmpty && visibleSet.every(activeIds.contains);

    return Container(
      key: _batchBarKey,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: palette.sidebarBg,
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                zh ? '已选 $selectedCount 张' : '$selectedCount selected',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: primary,
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: () => setState(() {
                  if (allSelected) {
                    _batchSelectedIds.clear();
                  } else {
                    _batchSelectedIds
                      ..clear()
                      ..addAll(visibleIds);
                  }
                }),
                child: Text(
                  allSelected
                      ? (zh ? '取消全选' : 'Clear')
                      : (zh ? '全选当前' : 'Select All'),
                ),
              ),
            ],
          ),
          Text(
            DesktopPlatform.isMobile
                ? (zh
                      ? '横滑或长按拖动可勾选或取消'
                      : 'Swipe across or hold and drag to toggle')
                : (zh ? '按住拖动可连续勾选或取消' : 'Drag to select or deselect'),
            style: TextStyle(fontSize: 11, color: palette.mutedText),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (selectedCount == 2)
                FilledButton.tonalIcon(
                  key: const ValueKey('gallery-batch-compare'),
                  onPressed: () => _openBatchCompare(
                    context,
                    c,
                    zh,
                    isCloud: isCloud,
                    ids: activeIds.toList(),
                  ),
                  icon: const Icon(Icons.compare_rounded, size: 15),
                  label: Text(zh ? '对比' : 'Compare'),
                ),
              FilledButton.tonalIcon(
                onPressed: selectedCount == 0 ? null : onAssignCategory,
                icon: const Icon(Icons.drive_file_move_outlined, size: 15),
                label: Text(zh ? '加入分类' : 'Album'),
              ),
              OutlinedButton.icon(
                onPressed: selectedCount == 0
                    ? null
                    : () {
                        if (isCloud) {
                          c.favoriteCloudImages(activeIds);
                        } else {
                          c.setFavoriteImagesBatch(activeIds, true);
                        }
                        _batchFeedback(
                          zh
                              ? '已批量收藏 $selectedCount 张图片'
                              : 'Favorited $selectedCount images',
                        );
                      },
                icon: const Icon(Icons.favorite_outline_rounded, size: 15),
                label: Text(zh ? '收藏' : 'Fav'),
              ),
              TextButton.icon(
                onPressed: selectedCount == 0 || (isCloud && _trashingCloud)
                    ? null
                    : isCloud
                    ? () => _confirmBatchDeleteCloud(visibleSet)
                    : () => _confirmBatchDeleteLocal(visibleSet),
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 15,
                  color: Theme.of(context).colorScheme.error,
                ),
                label: Text(
                  isCloud && _trashingCloud
                      ? (zh ? '正在移入回收站…' : 'Moving to Trash…')
                      : (zh ? '删除' : 'Delete'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openBatchCompare(
    BuildContext context,
    AppController c,
    bool zh, {
    required bool isCloud,
    required List<String> ids,
  }) async {
    if (ids.length != 2) return;
    Uint8List? leftBytes;
    Uint8List? rightBytes;
    String leftLabel = 'A';
    String rightLabel = 'B';
    try {
      if (isCloud) {
        final leftItem = c.cloudImages
            .where((img) => img.id == ids[0])
            .firstOrNull;
        final rightItem = c.cloudImages
            .where((img) => img.id == ids[1])
            .firstOrNull;
        if (leftItem == null || rightItem == null) return;
        leftLabel = leftItem.name;
        rightLabel = rightItem.name;
        final results = await Future.wait([
          c.loadCloudImageBytes(leftItem),
          c.loadCloudImageBytes(rightItem),
        ]);
        leftBytes = results[0];
        rightBytes = results[1];
      } else {
        final leftItem = c.galleryItems
            .where((img) => img.path == ids[0])
            .firstOrNull;
        final rightItem = c.galleryItems
            .where((img) => img.path == ids[1])
            .firstOrNull;
        if (leftItem == null || rightItem == null) return;
        leftLabel = leftItem.fileName;
        rightLabel = rightItem.fileName;
        final results = await Future.wait([
          File(leftItem.path).readAsBytes(),
          File(rightItem.path).readAsBytes(),
        ]);
        leftBytes = results[0];
        rightBytes = results[1];
      }
    } catch (_) {
      if (context.mounted) {
        _batchFeedback(
          zh ? '读取对比图片失败，请稍后重试' : 'Failed to load images for comparison',
        );
      }
      return;
    }
    if (!context.mounted || leftBytes == null || rightBytes == null) {
      if (context.mounted) {
        _batchFeedback(zh ? '未能获取完整图片数据' : 'Could not load both images');
      }
      return;
    }
    final initialLeft = leftBytes;
    final initialRight = rightBytes;
    final initialLeftLabel = leftLabel;
    final initialRightLabel = rightLabel;
    var swapped = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final palette = StudioPalette.of(ctx);
          final size = MediaQuery.sizeOf(ctx);
          return Dialog(
            insetPadding: const EdgeInsets.all(20),
            backgroundColor: palette.panelBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: palette.hairline),
            ),
            child: SizedBox(
              width: (size.width * 0.88).clamp(320.0, 1180.0),
              height: (size.height * 0.84).clamp(320.0, 860.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: palette.sidebarBg,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(14),
                      ),
                      border: Border(
                        bottom: BorderSide(color: palette.hairline),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.compare_rounded, size: 17),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            zh ? '画廊双图滑动对比' : 'Gallery Split Compare',
                            style: Theme.of(ctx).textTheme.titleSmall,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              setDialogState(() => swapped = !swapped),
                          icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                          label: Text(zh ? '互换左右' : 'Swap'),
                        ),
                        IconButton(
                          tooltip: zh ? '关闭' : 'Close',
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: ColoredBox(
                          color: Colors.black,
                          child: SplitImageCompare(
                            leftBytes: swapped ? initialRight : initialLeft,
                            rightBytes: swapped ? initialLeft : initialRight,
                            leftLabel: swapped
                                ? initialRightLabel
                                : initialLeftLabel,
                            rightLabel: swapped
                                ? initialLeftLabel
                                : initialRightLabel,
                          ),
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
    );
  }

  Widget _buildCollectionChipsRow(
    BuildContext context,
    AppController c,
    String imageKey,
    bool zh,
  ) {
    final palette = StudioPalette.of(context);
    final assigned = c
        .collectionIdsForImageKey(imageKey)
        .map(
          (id) => c.galleryCollections.where((col) => col.id == id).firstOrNull,
        )
        .whereType<GalleryCollection>()
        .toList();

    return Wrap(
      spacing: 5,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final col in assigned)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: galleryCollectionColor(col.colorIndex)
                  .withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: galleryCollectionColor(col.colorIndex)
                    .withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  galleryCollectionIcon(col.iconKey),
                  size: 11.5,
                  color: galleryCollectionColor(col.colorIndex),
                ),
                const SizedBox(width: 4),
                Text(
                  col.name,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: galleryCollectionColor(col.colorIndex),
                  ),
                ),
              ],
            ),
          ),
        GestureDetector(
          onTap: () => _openAssignCollectionsModal(imageKeys: [imageKey]),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: palette.inputBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: palette.hairline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_rounded, size: 12, color: palette.mutedText),
                const SizedBox(width: 2),
                Text(
                  zh ? '设置分类' : 'Albums',
                  style: TextStyle(fontSize: 10.5, color: palette.mutedText),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLocalInspector(
    BuildContext context,
    GalleryItem item,
    bool zh, {
    required VoidCallback onZoom,
  }) {
    final c = widget.controller;
    final meta = item.meta;
    final palette = StudioPalette.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final imgKey = c.galleryKeyForLocalPath(item.path);
    void showMenu(Offset position) => _showLocalMenu(context, item, position);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 250,
            decoration: BoxDecoration(
              color: palette.canvasBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  onDoubleTap: onZoom,
                  onSecondaryTapUp: (d) => showMenu(d.globalPosition),
                  onLongPressStart: (d) => showMenu(d.globalPosition),
                  child: InteractiveViewer(
                    key: ValueKey(item.path),
                    maxScale: 4,
                    child: Image.file(
                      File(item.path),
                      fit: BoxFit.contain,
                      cacheWidth: 1024,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(Icons.broken_image_outlined, size: 32),
                      ),
                      frameBuilder: (ctx, child, frame, wasSync) {
                        if (wasSync) return child;
                        return AnimatedOpacity(
                          opacity: frame == null ? 0 : 1,
                          duration: const Duration(milliseconds: 160),
                          child: child,
                        );
                      },
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: _ImageMenuButton(zh: zh, onMenu: showMenu),
                ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: _PreviewZoomBadge(
                    label: zh ? '放大查看' : 'Zoom',
                    onTap: onZoom,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall,
                    ),
                    Text(
                      '${item.folderName} · ${(item.fileSize / 1024).round()} KB',
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: zh ? '关联为故事插图/封面' : 'Attach to Story',
                onPressed: () => _openAttachToStoryDialog(
                  imagePath: item.path,
                  caption: item.fileName,
                ),
                icon: const Icon(Icons.auto_stories_outlined, size: 17),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: zh ? '收藏' : 'Favorite',
                onPressed: () => c.toggleFavoriteImage(item.path),
                icon: Icon(
                  item.isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 17,
                  color: item.isFavorite ? Colors.pinkAccent : null,
                ),
              ),
              if (!DesktopPlatform.isMobile)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: zh ? '在系统文件夹中显示' : 'Reveal in folder',
                  onPressed: () => PlatformOpener.revealFile(item.path),
                  icon: const Icon(Icons.folder_open_rounded, size: 17),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: zh ? '删除文件' : 'Delete file',
                onPressed: () => _confirmDelete(item),
                icon: Icon(
                  Icons.delete_outline,
                  size: 17,
                  color: colorScheme.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildCollectionChipsRow(context, c, imgKey, zh),
          const SizedBox(height: 10),
          _GalleryMetadataSection(
            controller: c,
            fileName: item.fileName,
            meta: meta,
            zh: zh,
          ),
        ],
      ),
    );
  }

  Widget _buildCloudInspector(
    BuildContext context,
    DriveCloudImage item,
    bool zh, {
    required VoidCallback onZoom,
  }) {
    final c = widget.controller;
    final palette = StudioPalette.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fullBytes = c.cachedCloudImageBytes(item.id);
    final loading = c.isLoadingCloudImage(item.id);
    final imgKey = c.galleryKeyForCloudImage(item);
    void showMenu(Offset position) => _showCloudMenu(context, item, position);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 250,
            decoration: BoxDecoration(
              color: palette.canvasBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (fullBytes != null)
                  GestureDetector(
                    onDoubleTap: onZoom,
                    onSecondaryTapUp: (d) => showMenu(d.globalPosition),
                    onLongPressStart: (d) => showMenu(d.globalPosition),
                    child: InteractiveViewer(
                      key: ValueKey('cloud-full-${item.id}'),
                      maxScale: 4,
                      child: Image.memory(
                        fullBytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  )
                else
                  ValueListenableBuilder<CloudThumbState>(
                    valueListenable: c.cloudThumbListenable(item),
                    builder: (ctx, thumbState, _) {
                      final preview = thumbState.bytes;
                      if (preview != null) {
                        return GestureDetector(
                          onDoubleTap: onZoom,
                          onSecondaryTapUp: (d) => showMenu(d.globalPosition),
                          onLongPressStart: (d) => showMenu(d.globalPosition),
                          child: InteractiveViewer(
                            key: ValueKey('cloud-thumb-${item.id}'),
                            maxScale: 4,
                            child: Image.memory(
                              preview,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        );
                      }
                      return Center(
                        child: (loading || thumbState.loading)
                            ? const CircularProgressIndicator(strokeWidth: 2)
                            : Icon(
                                Icons.cloud_download_outlined,
                                size: 32,
                                color: palette.mutedText,
                              ),
                      );
                    },
                  ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: _ImageMenuButton(zh: zh, onMenu: showMenu),
                ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: _PreviewZoomBadge(
                    label: zh ? '放大查看' : 'Zoom',
                    onTap: onZoom,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall,
                    ),
                    Text(
                      'Drive/${item.folderPath} · ${(item.size / 1024).round()} KB',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: zh ? '关联为故事插图/封面' : 'Attach to Story',
                onPressed: () => _openAttachToStoryDialog(
                  cloudFileId: item.id,
                  caption: item.name,
                ),
                icon: const Icon(Icons.auto_stories_outlined, size: 17),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: c.isCloudFavorite(item)
                    ? (zh ? '取消收藏' : 'Unfavorite')
                    : (zh ? '收藏' : 'Favorite'),
                onPressed: () => c.toggleCloudFavorite(item),
                icon: Icon(
                  c.isCloudFavorite(item)
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 17,
                  color: c.isCloudFavorite(item) ? Colors.pinkAccent : null,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: zh ? '下载保存到本地画廊' : 'Save to local gallery',
                onPressed: () => _saveCloudImage(context, c, item),
                icon: const Icon(Icons.download_rounded, size: 17),
              ),
              if (item.webViewLink != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: zh ? '在 Google Drive 中打开' : 'Open in Drive',
                  onPressed: () => PlatformOpener.openUrl(item.webViewLink!),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: zh ? '删除云端图片' : 'Delete cloud image',
                onPressed: () => unawaited(_confirmDeleteCloud(item)),
                icon: Icon(
                  Icons.delete_outline,
                  size: 17,
                  color: colorScheme.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildCollectionChipsRow(context, c, imgKey, zh),
          const SizedBox(height: 10),
          if (loading && item.meta == null)
            Text(
              zh
                  ? '正在加载原图并解析 NovelAI 元数据...'
                  : 'Loading original PNG metadata...',
              style: textTheme.bodySmall,
            )
          else
            _GalleryMetadataSection(
              controller: c,
              fileName: item.name,
              meta: item.meta,
              zh: zh,
            ),
        ],
      ),
    );
  }
}

class _GalleryMetadataSection extends StatelessWidget {
  const _GalleryMetadataSection({
    required this.controller,
    required this.fileName,
    required this.meta,
    required this.zh,
    this.onAfterNavigateToStudio,
  });

  final AppController controller;
  final String fileName;
  final ParsedPngMeta? meta;
  final bool zh;
  final VoidCallback? onAfterNavigateToStudio;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final palette = StudioPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final parsedMeta = meta;

    if (parsedMeta == null || !parsedMeta.hasMetadata) {
      return Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: palette.elevatedBg,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: palette.hairline),
        ),
        child: Text(
          zh
              ? '未在此图片中检测到 NovelAI 元数据（或正在按需解析）。'
              : 'No NovelAI PNG metadata detected in this file.',
          style: textTheme.bodySmall,
        ),
      );
    }

    void savePreset([String? category, String? subgroup]) {
      final saved = c.createPresetFromPng(
        parsedMeta,
        fileName: fileName,
        group: category,
        subgroup: subgroup,
      );
      showStudioFeedback(
        context,
        saved.group == null
            ? (zh ? '已存为整套预设' : 'Saved as preset')
            : (zh
                  ? '预设已保存至「${presetCategoryPath(saved)}」'
                  : 'Preset saved to “${presetCategoryPath(saved)}”'),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final label in [
              if (parsedMeta.modelLabel.isNotEmpty)
                parsedMeta.v5Effort == V5Effort.medium
                    ? '${parsedMeta.modelLabel} Medium'
                    : parsedMeta.modelLabel,
              if (parsedMeta.width != null && parsedMeta.height != null)
                '${parsedMeta.width}×${parsedMeta.height}',
              if (parsedMeta.steps != null) 'Steps ${parsedMeta.steps}',
              if (parsedMeta.scale != null) 'CFG ${parsedMeta.scale}',
              if (parsedMeta.sampler.isNotEmpty) parsedMeta.sampler,
              if (parsedMeta.seed != null) 'Seed ${parsedMeta.seed}',
              if (parsedMeta.noiseSchedule case final schedule?)
                zh ? '噪声 ${schedule.label}' : 'Noise ${schedule.label}',
              if (parsedMeta.cfgRescale case final rescale?)
                'CFG Rescale $rescale',
              if (parsedMeta.qualityToggle == true &&
                  parsedMeta.v5Quality != null)
                parsedMeta.v5Quality == V5Quality.light
                    ? (zh ? '质量词 · 轻度' : 'Quality · Light')
                    : (zh ? '质量词 · 标准' : 'Quality · Standard'),
              if (parsedMeta.transparentBackground == true)
                zh ? '透明背景' : 'Transparent',
              if (parsedMeta.varietyPlus == true) 'Variety+',
              if (parsedMeta.smea == true)
                parsedMeta.smeaDyn == true ? 'SMEA DYN' : 'SMEA',
            ])
              Chip(visualDensity: VisualDensity.compact, label: Text(label)),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            FilledButton.icon(
              onPressed: () {
                c.importMetadataToStudio(meta!);
                c.selectDestination(AppDestination.studio);
                c.setStudioMode(StudioWorkspaceMode.image);
                onAfterNavigateToStudio?.call();
                showStudioFeedback(
                  context,
                  zh ? '已将提示词与参数导回创作台' : 'Imported prompts & params to Studio',
                );
              },
              icon: const Icon(Icons.publish_rounded, size: 14),
              label: Text(zh ? '全部导回创作台' : 'Import All'),
            ),
            OutlinedButton(
              onPressed: () {
                c.importMetadataToStudio(
                  meta!,
                  applyPrompt: false,
                  applyParams: true,
                );
                c.selectDestination(AppDestination.studio);
                c.setStudioMode(StudioWorkspaceMode.image);
                onAfterNavigateToStudio?.call();
                showStudioFeedback(
                  context,
                  zh ? '已仅导回采样参数与尺寸' : 'Imported parameters to Studio',
                );
              },
              child: Text(zh ? '仅导参数' : 'Params Only'),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: savePreset,
                  child: Text(zh ? '存为预设' : 'Save Preset'),
                ),
                SizedBox.square(
                  dimension: DesktopPlatform.isMobile ? 48 : 32,
                  child: PresetCategoryMenuButton(
                    controller: c,
                    tooltip: zh ? '保存到预设分类' : 'Save to preset category',
                    includeSubgroups: true,
                    icon: Icons.drive_file_move_outlined,
                    onSelected: savePreset,
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 11),
        _MetaTextBox(
          title: zh ? '正向提示词' : 'Prompt',
          content: meta!.prompt,
          zh: zh,
        ),
        if (meta!.negative.isNotEmpty) ...[
          const SizedBox(height: 8),
          _MetaTextBox(
            title: zh ? '负面提示词' : 'Negative Prompt',
            content: meta!.negative,
            zh: zh,
          ),
        ],
        if (meta!.characters.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (var i = 0; i < meta!.characters.length; i++) ...[
            _MetaTextBox(
              title: zh ? '角色 #${i + 1}' : 'Character #${i + 1}',
              content: meta!.characters[i].prompt,
              zh: zh,
            ),
            const SizedBox(height: 6),
          ],
        ],
      ],
    );
  }
}

class _SidebarNavRow extends StatefulWidget {
  const _SidebarNavRow({
    super.key,
    required this.icon,
    this.iconColor,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final Color? iconColor;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final PopupMenuButton<String>? trailing;

  @override
  State<_SidebarNavRow> createState() => _SidebarNavRowState();
}

class _SidebarNavRowState extends State<_SidebarNavRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final onSurface = Theme.of(context).colorScheme.onSurface;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: widget.trailing == null
            ? null
            : (d) =>
                  showButtonMenuAt(context, d.globalPosition, widget.trailing!),
        onLongPressStart: widget.trailing == null
            ? null
            : (d) =>
                  showButtonMenuAt(context, d.globalPosition, widget.trailing!),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          margin: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            color: widget.selected
                ? palette.accentSoft
                : (_hovered
                      ? palette.hoverBg
                      : palette.hoverBg.withValues(alpha: 0.0)),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 14.5,
                color:
                    widget.iconColor ??
                    (widget.selected ? primary : palette.mutedText),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: widget.selected
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: widget.selected ? primary : onSurface,
                  ),
                ),
              ),
              Text(
                '${widget.count}',
                style: StudioFonts.monoStyle(
                  size: 10,
                  color: widget.selected ? primary : palette.mutedText,
                ),
              ),
              if (widget.trailing != null) ...[
                const SizedBox(width: 2),
                // PopupMenuButton must stay mounted when the pointer enters its menu.
                Visibility(
                  visible:
                      _hovered || widget.selected || DesktopPlatform.isMobile,
                  maintainState: true,
                  maintainAnimation: true,
                  maintainSize: true,
                  child: widget.trailing!,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderPill extends StatelessWidget {
  const _FolderPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.dotColor,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? dotColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
          decoration: BoxDecoration(
            color: selected ? palette.accentSoft : palette.inputBg,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: selected ? primary : palette.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 12,
                  color: dotColor ?? (selected ? primary : palette.mutedText),
                ),
                const SizedBox(width: 4),
              ] else if (dotColor != null) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? primary : palette.mutedText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImageMenuButton extends StatelessWidget {
  const _ImageMenuButton({required this.zh, required this.onMenu});

  final bool zh;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final size = DesktopPlatform.isMobile ? 44.0 : 36.0;
    return IconButton(
      tooltip: zh ? '图片操作' : 'Image actions',
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      onPressed: () {
        final box = context.findRenderObject()! as RenderBox;
        onMenu(box.localToGlobal(box.size.center(Offset.zero)));
      },
      icon: const _ThumbBadge(icon: Icons.more_horiz_rounded),
    );
  }
}

class _ThumbBadge extends StatelessWidget {
  const _ThumbBadge({required this.icon, this.color = Colors.white});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 26,
      height: 26,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0x99000000),
      ),
      child: Icon(icon, size: 16, color: color),
    );
  }
}

class _ThumbActions extends StatelessWidget {
  const _ThumbActions({
    required this.zh,
    required this.batchMode,
    required this.checked,
    required this.favorite,
    required this.onFavorite,
    required this.onMenu,
  });

  final bool zh;
  final bool batchMode;
  final bool checked;
  final bool favorite;
  final VoidCallback onFavorite;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final size = DesktopPlatform.isMobile ? 44.0 : 36.0;
    return Positioned(
      top: 0,
      right: 0,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (batchMode)
            Container(
              width: 24,
              height: 24,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: checked
                    ? Theme.of(context).colorScheme.primary
                    : const Color(0x99000000),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: checked
                  ? const Icon(
                      Icons.check_rounded,
                      size: 15,
                      color: Colors.white,
                    )
                  : null,
            )
          else
            IconButton(
              tooltip: favorite
                  ? (zh ? '取消收藏' : 'Unfavorite')
                  : (zh ? '加入收藏' : 'Favorite'),
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(width: size, height: size),
              onPressed: onFavorite,
              icon: _ThumbBadge(
                icon: favorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: favorite ? Colors.pinkAccent : Colors.white,
              ),
            ),
          if (!batchMode) _ImageMenuButton(zh: zh, onMenu: onMenu),
        ],
      ),
    );
  }
}

class _GalleryThumbCard extends StatefulWidget {
  const _GalleryThumbCard({
    super.key,
    required this.item,
    required this.active,
    required this.batchMode,
    required this.batchChecked,
    required this.collectionDots,
    required this.onTap,
    required this.onDoubleTap,
    required this.zh,
    required this.onMenu,
    required this.onToggleFavorite,
  });

  final GalleryItem item;
  final bool active;
  final bool batchMode;
  final bool batchChecked;
  final List<Color> collectionDots;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final bool zh;
  final ValueChanged<Offset> onMenu;
  final VoidCallback onToggleFavorite;

  @override
  State<_GalleryThumbCard> createState() => _GalleryThumbCardState();
}

class _GalleryThumbCardState extends State<_GalleryThumbCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final item = widget.item;
    final highlightBorder = widget.batchChecked || widget.active;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
        onLongPressStart: widget.batchMode
            ? null
            : (d) => widget.onMenu(d.globalPosition),
        child: Container(
          decoration: BoxDecoration(
            color: palette.elevatedBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: highlightBorder
                  ? primary
                  : (_hovered
                        ? primary.withValues(alpha: 0.45)
                        : palette.hairline),
              width: highlightBorder ? 2.2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Crisp Retina-safe cacheWidth (640) + mipmap trilinear FilterQuality.medium
              // eliminates anime lineart jaggies while keeping memory low.
              Image.file(
                File(item.path),
                fit: BoxFit.cover,
                cacheWidth: 640,
                filterQuality: FilterQuality.medium,
                frameBuilder: (ctx, child, frame, wasSync) {
                  if (wasSync) return child;
                  return AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    child: child,
                  );
                },
                errorBuilder: (_, _, _) =>
                    const Center(child: Icon(Icons.broken_image_outlined)),
              ),
              // Collection color dots top-left
              if (widget.collectionDots.isNotEmpty && !widget.batchMode)
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.56),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final c in widget.collectionDots.take(
                          DesktopPlatform.isMobile ? 2 : 4,
                        ))
                          Container(
                            width: 6.5,
                            height: 6.5,
                            margin: const EdgeInsets.symmetric(horizontal: 1.5),
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              _ThumbActions(
                zh: widget.zh,
                batchMode: widget.batchMode,
                checked: widget.batchChecked,
                favorite: item.isFavorite,
                onFavorite: widget.onToggleFavorite,
                onMenu: widget.onMenu,
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.0),
                        Colors.black.withValues(alpha: 0.72),
                      ],
                    ),
                  ),
                  child: Text(
                    item.meta?.seed != null
                        ? 'Seed ${item.meta!.seed}'
                        : item.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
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
}

class _CloudThumbCard extends StatefulWidget {
  const _CloudThumbCard({
    super.key,
    required this.image,
    required this.thumbListenable,
    required this.active,
    required this.batchMode,
    required this.batchChecked,
    required this.collectionDots,
    required this.onRequestThumbnail,
    required this.onTap,
    required this.onDoubleTap,
    required this.zh,
    required this.onMenu,
    required this.isFavorite,
    required this.onToggleFavorite,
  });

  final DriveCloudImage image;
  final ValueListenable<CloudThumbState> thumbListenable;
  final bool active;
  final bool batchMode;
  final bool batchChecked;
  final List<Color> collectionDots;
  final VoidCallback onRequestThumbnail;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final bool zh;
  final ValueChanged<Offset> onMenu;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;

  @override
  State<_CloudThumbCard> createState() => _CloudThumbCardState();
}

class _CloudThumbCardState extends State<_CloudThumbCard> {
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _maybeLoadThumb();
  }

  @override
  void didUpdateWidget(covariant _CloudThumbCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.thumbCacheKey != widget.image.thumbCacheKey ||
        (oldWidget.image.thumbnailLink != widget.image.thumbnailLink &&
            widget.thumbListenable.value.bytes == null)) {
      _maybeLoadThumb();
    }
  }

  void _maybeLoadThumb() {
    final cur = widget.thumbListenable.value;
    if (cur.bytes == null &&
        !cur.loading &&
        (widget.image.thumbnailLink?.isNotEmpty ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onRequestThumbnail();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final img = widget.image;
    final highlightBorder = widget.batchChecked || widget.active;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
        onLongPressStart: widget.batchMode
            ? null
            : (d) => widget.onMenu(d.globalPosition),
        child: Container(
          decoration: BoxDecoration(
            color: palette.elevatedBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: highlightBorder
                  ? primary
                  : (_hovered
                        ? primary.withValues(alpha: 0.45)
                        : palette.hairline),
              width: highlightBorder ? 2.2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ValueListenableBuilder<CloudThumbState>(
                valueListenable: widget.thumbListenable,
                builder: (ctx, state, _) {
                  final bytes = state.bytes;
                  if (bytes != null) {
                    return Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      cacheWidth: 640,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                    );
                  }
                  if (state.loading) {
                    return Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: palette.mutedText.withValues(alpha: 0.65),
                        ),
                      ),
                    );
                  }
                  return Center(
                    child: Icon(
                      Icons.cloud_outlined,
                      size: 26,
                      color: palette.mutedText,
                    ),
                  );
                },
              ),
              Positioned(
                top: 6,
                left: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.cloud_done_outlined,
                        size: 11,
                        color: Colors.white,
                      ),
                      for (final c in widget.collectionDots.take(
                        DesktopPlatform.isMobile ? 2 : 3,
                      )) ...[
                        const SizedBox(width: 3),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              _ThumbActions(
                zh: widget.zh,
                batchMode: widget.batchMode,
                checked: widget.batchChecked,
                favorite: widget.isFavorite,
                onFavorite: widget.onToggleFavorite,
                onMenu: widget.onMenu,
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.0),
                        Colors.black.withValues(alpha: 0.72),
                      ],
                    ),
                  ),
                  child: Text(
                    img.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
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
}

class _MetaTextBox extends StatelessWidget {
  const _MetaTextBox({
    required this.title,
    required this.content,
    required this.zh,
  });

  final String title;
  final String content;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.inputBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              InkWell(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: content));
                  showStudioFeedback(context, zh ? '已复制 $title' : 'Copied');
                },
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(Icons.copy_rounded, size: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            content,
            style: StudioFonts.monoStyle(
              size: 11.5,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewZoomBadge extends StatelessWidget {
  const _PreviewZoomBadge({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.zoom_in_rounded, size: 14, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive slide supporting smooth pinch/wheel zoom & double-tap 2.5×
/// while yielding horizontal swipes cleanly to [PageView] at 1.0× scale.
class _ZoomableSlide extends StatefulWidget {
  const _ZoomableSlide({
    super.key,
    required this.child,
    required this.onScaleChanged,
    required this.onMenu,
  });

  final Widget child;
  final ValueChanged<double> onScaleChanged;
  final ValueChanged<Offset> onMenu;

  @override
  State<_ZoomableSlide> createState() => _ZoomableSlideState();
}

class _ZoomableSlideState extends State<_ZoomableSlide> {
  final TransformationController _ctrl = TransformationController();
  double _scale = 1.0;
  Size _viewport = Size.zero;
  Offset? _lastTap;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void setScale(double next, {Offset? focalPoint}) {
    final clamped = next.clamp(1.0, 6.0);
    if (clamped <= 1.01) {
      _ctrl.value = Matrix4.identity();
      setState(() => _scale = 1.0);
      widget.onScaleChanged(1.0);
      return;
    }
    final focal =
        focalPoint ??
        (_viewport.isEmpty
            ? Offset.zero
            : Offset(_viewport.width / 2, _viewport.height / 2));
    final current = _ctrl.value;
    final curScale = current.getMaxScaleOnAxis().clamp(1.0, 6.0);
    final curTx = current.getTranslation().x;
    final curTy = current.getTranslation().y;
    final sceneX = (focal.dx - curTx) / curScale;
    final sceneY = (focal.dy - curTy) / curScale;
    var tx = focal.dx - sceneX * clamped;
    var ty = focal.dy - sceneY * clamped;
    if (!_viewport.isEmpty) {
      final minTx = _viewport.width * (1.0 - clamped);
      final minTy = _viewport.height * (1.0 - clamped);
      tx = tx.clamp(minTx, 0.0);
      ty = ty.clamp(minTy, 0.0);
    }
    _ctrl.value = Matrix4.identity()
      ..translateByDouble(tx, ty, 0.0, 1.0)
      ..scaleByDouble(clamped, clamped, 1.0, 1.0);
    setState(() => _scale = clamped);
    widget.onScaleChanged(_scale);
  }

  void resetZoom() => setScale(1.0);

  void _toggleDoubleTap() {
    if (_scale > 1.2) {
      resetZoom();
    } else {
      setScale(2.5, focalPoint: _lastTap);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.biggest;
        return GestureDetector(
          onDoubleTapDown: (d) => _lastTap = d.localPosition,
          onDoubleTap: _toggleDoubleTap,
          onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
          onLongPressStart: (d) => widget.onMenu(d.globalPosition),
          child: InteractiveViewer(
            transformationController: _ctrl,
            minScale: 1.0,
            maxScale: 6.0,
            panEnabled: _scale > 1.02,
            onInteractionUpdate: (_) {
              final s = _ctrl.value.getMaxScaleOnAxis();
              if ((s - _scale).abs() > 0.01) {
                setState(() => _scale = s);
                widget.onScaleChanged(s);
              }
            },
            onInteractionEnd: (_) {
              final s = _ctrl.value.getMaxScaleOnAxis();
              if (s < 1.02) {
                resetZoom();
              }
            },
            child: Center(child: widget.child),
          ),
        );
      },
    );
  }
}

/// Swipeable cross-platform Lightbox using [PageView.builder] so mobile users
/// can swipe left/right effortlessly AND access metadata, albums, favorite & delete.
class _SwipeableLightboxShell extends StatefulWidget {
  const _SwipeableLightboxShell({
    required this.itemCount,
    required this.initialIndex,
    required this.zh,
    required this.titleFor,
    required this.subtitleFor,
    required this.slideBuilder,
    required this.bottomActionsFor,
    required this.onPageChanged,
    required this.onMenu,
    this.onToggleFavorite,
    this.onDelete,
  });

  final int itemCount;
  final int initialIndex;
  final bool zh;
  final String Function(int index) titleFor;
  final String Function(int index) subtitleFor;
  final Widget Function(BuildContext context, int index) slideBuilder;
  final List<Widget> Function(BuildContext context, int index) bottomActionsFor;
  final ValueChanged<int> onPageChanged;
  final void Function(int index, Offset position) onMenu;
  final ValueChanged<int>? onToggleFavorite;
  final ValueChanged<int>? onDelete;

  @override
  State<_SwipeableLightboxShell> createState() =>
      _SwipeableLightboxShellState();
}

class _SwipeableLightboxShellState extends State<_SwipeableLightboxShell> {
  late PageController _pageCtrl;
  late int _index;
  double _currentScale = 1.0;
  final Map<int, GlobalKey<_ZoomableSlideState>> _slideKeys = {};

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.itemCount - 1);
    _pageCtrl = PageController(initialPage: _index);
  }

  @override
  void didUpdateWidget(covariant _SwipeableLightboxShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.itemCount < oldWidget.itemCount) {
      _slideKeys.clear();
      _currentScale = 1.0;
      _index = widget.initialIndex.clamp(0, widget.itemCount - 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageCtrl.hasClients) {
          _pageCtrl.jumpToPage(_index);
        }
      });
    }
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  GlobalKey<_ZoomableSlideState> _keyFor(int idx) =>
      _slideKeys.putIfAbsent(idx, () => GlobalKey<_ZoomableSlideState>());

  void _goTo(int target) {
    if (target < 0 || target >= widget.itemCount) return;
    _slideKeys[_index]?.currentState?.resetZoom();
    setState(() {
      _currentScale = 1.0;
      _index = target;
    });
    _pageCtrl.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    widget.onPageChanged(target);
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    final safeIdx = _index.clamp(0, widget.itemCount - 1);
    final isCompact =
        MediaQuery.sizeOf(context).width < 700 || DesktopPlatform.isMobile;
    final zoomed = _currentScale > 1.03;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _goTo(safeIdx - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _goTo(safeIdx + 1),
        const SingleActivator(LogicalKeyboardKey.equal): () =>
            _slideKeys[safeIdx]?.currentState?.setScale(_currentScale * 1.25),
        const SingleActivator(LogicalKeyboardKey.equal, shift: true): () =>
            _slideKeys[safeIdx]?.currentState?.setScale(_currentScale * 1.25),
        const SingleActivator(LogicalKeyboardKey.numpadAdd): () =>
            _slideKeys[safeIdx]?.currentState?.setScale(_currentScale * 1.25),
        const SingleActivator(LogicalKeyboardKey.minus): () =>
            _slideKeys[safeIdx]?.currentState?.setScale(_currentScale / 1.25),
        const SingleActivator(LogicalKeyboardKey.numpadSubtract): () =>
            _slideKeys[safeIdx]?.currentState?.setScale(_currentScale / 1.25),
        const SingleActivator(LogicalKeyboardKey.digit0): () =>
            _slideKeys[safeIdx]?.currentState?.resetZoom(),
        const SingleActivator(LogicalKeyboardKey.numpad0): () =>
            _slideKeys[safeIdx]?.currentState?.resetZoom(),
        const SingleActivator(LogicalKeyboardKey.space): () =>
            _slideKeys[safeIdx]?.currentState?.resetZoom(),
        if (widget.onToggleFavorite != null)
          const SingleActivator(LogicalKeyboardKey.keyF): () =>
              widget.onToggleFavorite!(safeIdx),
        if (widget.onDelete != null)
          const SingleActivator(LogicalKeyboardKey.delete): () =>
              widget.onDelete!(safeIdx),
        if (widget.onDelete != null)
          const SingleActivator(LogicalKeyboardKey.backspace): () =>
              widget.onDelete!(safeIdx),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: Colors.transparent,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                controller: _pageCtrl,
                physics: zoomed
                    ? const NeverScrollableScrollPhysics()
                    : const PageScrollPhysics(),
                itemCount: widget.itemCount,
                onPageChanged: (next) {
                  setState(() {
                    _index = next;
                    _currentScale = 1.0;
                  });
                  widget.onPageChanged(next);
                },
                itemBuilder: (ctx, i) => _ZoomableSlide(
                  key: _keyFor(i),
                  onMenu: (position) => widget.onMenu(i, position),
                  onScaleChanged: (s) {
                    if (i == _index) {
                      setState(() => _currentScale = s);
                    }
                  },
                  child: widget.slideBuilder(ctx, i),
                ),
              ),
              // Top bar
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isCompact ? 12 : 18,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.80),
                          Colors.black.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.titleFor(safeIdx),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '${safeIdx + 1} / ${widget.itemCount} · ${widget.subtitleFor(safeIdx)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!isCompact) ...[
                          _LightboxIconBtn(
                            icon: Icons.zoom_out_rounded,
                            tooltip: zh ? '缩小 (-)' : 'Zoom out (-)',
                            onTap: () => _slideKeys[safeIdx]?.currentState
                                ?.setScale(_currentScale / 1.25),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: GestureDetector(
                              onTap: () => _slideKeys[safeIdx]?.currentState
                                  ?.resetZoom(),
                              child: Text(
                                '${(_currentScale * 100).round()}%',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontFamily: 'JetBrainsMono',
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ),
                          _LightboxIconBtn(
                            icon: Icons.zoom_in_rounded,
                            tooltip: zh ? '放大 (+)' : 'Zoom in (+)',
                            onTap: () => _slideKeys[safeIdx]?.currentState
                                ?.setScale(_currentScale * 1.25),
                          ),
                          _LightboxIconBtn(
                            icon: Icons.fit_screen_rounded,
                            tooltip: zh ? '适应窗口 (0)' : 'Reset zoom (0)',
                            onTap: () =>
                                _slideKeys[safeIdx]?.currentState?.resetZoom(),
                          ),
                        ],
                        _ImageMenuButton(
                          zh: zh,
                          onMenu: (position) =>
                              widget.onMenu(safeIdx, position),
                        ),
                        _LightboxIconBtn(
                          icon: Icons.close_rounded,
                          tooltip: zh ? '关闭 (Esc)' : 'Close (Esc)',
                          onTap: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Desktop Prev / Next side arrows
              if (!isCompact && safeIdx > 0)
                Positioned(
                  left: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _LightboxNavArrow(
                      icon: Icons.chevron_left_rounded,
                      onTap: () => _goTo(safeIdx - 1),
                    ),
                  ),
                ),
              if (!isCompact && safeIdx < widget.itemCount - 1)
                Positioned(
                  right: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _LightboxNavArrow(
                      icon: Icons.chevron_right_rounded,
                      onTap: () => _goTo(safeIdx + 1),
                    ),
                  ),
                ),
              // Bottom Floating Action Dock (thumb-friendly on phones & sleek on PC)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  top: false,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.84),
                          Colors.black.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: widget.bottomActionsFor(context, safeIdx),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          isCompact
                              ? (zh
                                    ? '左右滑动切图 · 双指缩放 · 双击放大'
                                    : 'Swipe to browse · Pinch/double-tap to zoom')
                              : (zh
                                    ? '滚轮/双指缩放 · 左右滑动或 ←/→ 切图 · 双击 2.5× · Esc 关闭'
                                    : 'Scroll/pinch zoom · Swipe or ←/→ · Double-tap 2.5× · Esc close'),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 10.5,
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
}

class _LightboxDockButton extends StatelessWidget {
  const _LightboxDockButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Material(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: color ?? Colors.white),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: color ?? Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LightboxIconBtn extends StatelessWidget {
  const _LightboxIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, size: 19, color: Colors.white),
      ),
    );
  }
}

class _LightboxNavArrow extends StatelessWidget {
  const _LightboxNavArrow({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.52),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
          child: Icon(icon, size: 26, color: Colors.white),
        ),
      ),
    );
  }
}

abstract class _ImageLightboxState<W extends StatefulWidget, T>
    extends State<W> {
  late List<T> _items;
  late int _index;

  bool _removeDeleted(T item) {
    if (!mounted) return false;
    // Other deletions and page changes can finish while this request is pending.
    final removed = _items.indexOf(item);
    if (removed < 0) return false;
    if (_items.length == 1) {
      // Keep the last slide valid during dismissal and leave any newer dialog open.
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        if (route.isCurrent) {
          Navigator.of(context).pop();
        } else {
          Navigator.of(context).removeRoute(route);
        }
      }
      return false;
    }
    setState(() {
      _items.removeAt(removed);
      if (removed < _index || _index >= _items.length) _index--;
    });
    return true;
  }
}

class _LocalImageLightbox extends StatefulWidget {
  const _LocalImageLightbox({
    required this.controller,
    required this.items,
    required this.initialIndex,
    required this.onCategorize,
    required this.onAttachToStory,
    required this.onDelete,
    required this.onMenu,
  });

  final AppController controller;
  final List<GalleryItem> items;
  final int initialIndex;
  final Future<void> Function(GalleryItem item) onCategorize;
  final Future<void> Function(BuildContext context, GalleryItem item)
  onAttachToStory;
  final Future<bool> Function(GalleryItem item) onDelete;
  final _PreviewMenu<GalleryItem> onMenu;

  @override
  State<_LocalImageLightbox> createState() => _LocalImageLightboxState();
}

class _LocalImageLightboxState
    extends _ImageLightboxState<_LocalImageLightbox, GalleryItem> {
  @override
  void initState() {
    super.initState();
    _items = List<GalleryItem>.from(widget.items);
    _index = widget.initialIndex.clamp(0, _items.length - 1);
    _prefetchMeta(_index);
  }

  void _prefetchMeta(int idx) {
    if (idx < 0 || idx >= _items.length) return;
    unawaited(widget.controller.ensureGalleryMetaLoaded(_items[idx].path));
  }

  Future<void> _delete(GalleryItem item) async {
    final deleted = await widget.onDelete(item);
    if (deleted && _removeDeleted(item)) _prefetchMeta(_index);
  }

  void _showMetadataSheet(BuildContext context, GalleryItem item) {
    final c = widget.controller;
    final zh = c.strings.zh;
    unawaited(c.ensureGalleryMetaLoaded(item.path));
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: StudioPalette.of(context).panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        minChildSize: 0.35,
        maxChildSize: 0.92,
        builder: (ctx, scrollCtrl) => ListenableBuilder(
          listenable: c,
          builder: (ctx, _) {
            final latest =
                c.galleryItems.where((e) => e.path == item.path).firstOrNull ??
                item;
            return SingleChildScrollView(
              controller: scrollCtrl,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          latest.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.titleSmall,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 19),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _GalleryMetadataSection(
                    controller: c,
                    fileName: latest.fileName,
                    meta: latest.meta,
                    zh: zh,
                    onAfterNavigateToStudio: () {
                      Navigator.pop(ctx);
                      if (Navigator.canPop(context)) {
                        Navigator.pop(context);
                      }
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => _SwipeableLightboxShell(
        itemCount: _items.length,
        initialIndex: _index,
        zh: zh,
        onPageChanged: (i) {
          _index = i;
          _prefetchMeta(i);
        },
        titleFor: (i) => _items[i].fileName,
        onMenu: (i, position) {
          final item = _items[i];
          widget.onMenu(context, item, position, () => _delete(item));
        },
        onToggleFavorite: (i) {
          final item = _items[i];
          final isFav =
              c.galleryItems
                  .where((e) => e.path == item.path)
                  .firstOrNull
                  ?.isFavorite ??
              item.isFavorite;
          c.toggleFavoriteImage(item.path);
          showStudioFeedback(
            context,
            isFav
                ? (zh ? '已取消收藏' : 'Unfavorited')
                : (zh ? '已加入收藏' : 'Favorited'),
          );
        },
        onDelete: (i) => _delete(_items[i]),
        subtitleFor: (i) =>
            '${_items[i].folderName} · ${(_items[i].fileSize / 1024).round()} KB',
        slideBuilder: (ctx, i) => Image.file(
          File(_items[i].path),
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
        bottomActionsFor: (ctx, i) {
          final item = _items[i];
          final isFav =
              c.galleryItems
                  .where((e) => e.path == item.path)
                  .firstOrNull
                  ?.isFavorite ??
              item.isFavorite;
          final colCount = c
              .collectionIdsForImageKey(c.galleryKeyForLocalPath(item.path))
              .length;
          return [
            _LightboxDockButton(
              icon: isFav
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              color: isFav ? Colors.pinkAccent : Colors.white,
              label: isFav ? (zh ? '已收藏' : 'Fav') : (zh ? '收藏' : 'Fav'),
              onTap: () {
                c.toggleFavoriteImage(item.path);
                showStudioFeedback(
                  context,
                  isFav
                      ? (zh ? '已取消收藏' : 'Unfavorited')
                      : (zh ? '已加入收藏' : 'Favorited'),
                );
              },
            ),
            _LightboxDockButton(
              icon: Icons.folder_special_outlined,
              label: colCount > 0
                  ? (zh ? '分类 ($colCount)' : 'Albums ($colCount)')
                  : (zh ? '归类' : 'Album'),
              onTap: () => unawaited(widget.onCategorize(item)),
            ),
            _LightboxDockButton(
              icon: Icons.info_outline_rounded,
              label: zh ? '参数/导参' : 'Metadata',
              onTap: () => _showMetadataSheet(context, item),
            ),
            _LightboxDockButton(
              icon: Icons.auto_stories_outlined,
              label: zh ? '配给故事' : 'Story',
              onTap: () => unawaited(widget.onAttachToStory(context, item)),
            ),
            if (!DesktopPlatform.isMobile)
              _LightboxDockButton(
                icon: Icons.folder_open_rounded,
                label: zh ? '定位文件' : 'Reveal',
                onTap: () => PlatformOpener.revealFile(item.path),
              ),
            _LightboxDockButton(
              icon: Icons.delete_outline_rounded,
              color: const Color(0xFFF87171),
              label: zh ? '删除' : 'Delete',
              onTap: () => _delete(item),
            ),
          ];
        },
      ),
    );
  }
}

class _CloudImageLightbox extends StatefulWidget {
  const _CloudImageLightbox({
    required this.controller,
    required this.items,
    required this.initialIndex,
    required this.onCategorize,
    required this.onAttachToStory,
    required this.onDelete,
    required this.onMenu,
  });

  final AppController controller;
  final List<DriveCloudImage> items;
  final int initialIndex;
  final Future<void> Function(DriveCloudImage item) onCategorize;
  final Future<void> Function(BuildContext context, DriveCloudImage item)
  onAttachToStory;
  final Future<bool> Function(DriveCloudImage item) onDelete;
  final _PreviewMenu<DriveCloudImage> onMenu;

  @override
  State<_CloudImageLightbox> createState() => _CloudImageLightboxState();
}

class _CloudImageLightboxState
    extends _ImageLightboxState<_CloudImageLightbox, DriveCloudImage> {
  Future<void> _delete(DriveCloudImage item) async {
    final deleted = await widget.onDelete(item);
    if (deleted && _removeDeleted(item)) _ensureLoaded(_index);
  }

  @override
  void initState() {
    super.initState();
    _items = List<DriveCloudImage>.from(widget.items);
    _index = widget.initialIndex.clamp(0, _items.length - 1);
    _ensureLoaded(_index);
  }

  void _ensureLoaded(int idx) {
    if (idx < 0 || idx >= _items.length) return;
    final current = _items[idx];
    if (widget.controller.cachedCloudImageBytes(current.id) == null) {
      unawaited(widget.controller.loadCloudImageBytes(current));
    }
  }

  void _showMetadataSheet(BuildContext context, DriveCloudImage item) {
    final c = widget.controller;
    final zh = c.strings.zh;
    _ensureLoaded(_index);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: StudioPalette.of(context).panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        minChildSize: 0.35,
        maxChildSize: 0.92,
        builder: (ctx, scrollCtrl) => ListenableBuilder(
          listenable: c,
          builder: (ctx, _) {
            final latest =
                c.cloudImages.where((e) => e.id == item.id).firstOrNull ?? item;
            return SingleChildScrollView(
              controller: scrollCtrl,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          latest.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.titleSmall,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 19),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (c.isLoadingCloudImage(latest.id) && latest.meta == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          Text(zh ? '正在加载无损原图解析元数据…' : 'Loading PNG metadata…'),
                        ],
                      ),
                    )
                  else
                    _GalleryMetadataSection(
                      controller: c,
                      fileName: latest.name,
                      meta: latest.meta,
                      zh: zh,
                      onAfterNavigateToStudio: () {
                        Navigator.pop(ctx);
                        if (Navigator.canPop(context)) {
                          Navigator.pop(context);
                        }
                      },
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => _SwipeableLightboxShell(
        itemCount: _items.length,
        initialIndex: _index,
        zh: zh,
        onPageChanged: (i) {
          _index = i;
          _ensureLoaded(i);
        },
        titleFor: (i) => _items[i].name,
        onMenu: (i, position) {
          final item = _items[i];
          widget.onMenu(context, item, position, () => _delete(item));
        },
        onToggleFavorite: (i) => c.toggleCloudFavorite(_items[i]),
        onDelete: (i) => _delete(_items[i]),
        subtitleFor: (i) {
          final item = _items[i];
          final hasBytes = c.cachedCloudImageBytes(item.id) != null;
          return 'Drive/${item.folderPath} · ${(item.size / 1024).round()} KB${hasBytes ? (zh ? " · 无损原图" : " · Lossless") : ""}';
        },
        slideBuilder: (ctx, i) {
          final item = _items[i];
          final bytes = c.cachedCloudImageBytes(item.id);
          final cachedThumb = c.cachedCloudThumbnailBytes(item);
          final loading = c.isLoadingCloudImage(item.id);
          final hiResThumb = item.thumbnailLink?.replaceFirst(
            RegExp(r'=s\d+$'),
            '=s1600',
          );
          if (bytes != null) {
            return Image.memory(
              bytes,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.high,
            );
          }
          if (cachedThumb != null ||
              (hiResThumb != null && hiResThumb.isNotEmpty)) {
            return Stack(
              alignment: Alignment.center,
              children: [
                if (cachedThumb != null)
                  Image.memory(
                    cachedThumb,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                  )
                else
                  Image.network(
                    hiResThumb!,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                    headers: c.drive.accessToken.isNotEmpty
                        ? {'Authorization': 'Bearer ${c.drive.accessToken}'}
                        : null,
                    errorBuilder: (_, _, _) => const Center(
                      child: Icon(
                        Icons.broken_image_outlined,
                        size: 36,
                        color: Colors.white54,
                      ),
                    ),
                  ),
                if (loading)
                  Positioned(
                    bottom: 86,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            zh ? '正在加载无损原图…' : 'Loading lossless PNG…',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          }
          return const CircularProgressIndicator(color: Colors.white);
        },
        bottomActionsFor: (ctx, i) {
          final item = _items[i];
          final fav = c.isCloudFavorite(item);
          final colCount = c
              .collectionIdsForImageKey(c.galleryKeyForCloudImage(item))
              .length;
          return [
            _LightboxDockButton(
              icon: fav
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              color: fav ? Colors.pinkAccent : Colors.white,
              label: fav ? (zh ? '已收藏' : 'Favorited') : (zh ? '收藏' : 'Fav'),
              onTap: () => c.toggleCloudFavorite(item),
            ),
            _LightboxDockButton(
              icon: Icons.folder_special_outlined,
              label: colCount > 0
                  ? (zh ? '分类 ($colCount)' : 'Albums ($colCount)')
                  : (zh ? '归类' : 'Album'),
              onTap: () => unawaited(widget.onCategorize(item)),
            ),
            _LightboxDockButton(
              icon: Icons.info_outline_rounded,
              label: zh ? '参数/导参' : 'Metadata',
              onTap: () => _showMetadataSheet(context, item),
            ),
            _LightboxDockButton(
              icon: Icons.download_rounded,
              label: zh ? '存本地' : 'Save',
              onTap: () => _saveCloudImage(context, c, item),
            ),
            _LightboxDockButton(
              icon: Icons.auto_stories_outlined,
              label: zh ? '配给故事' : 'Story',
              onTap: () => unawaited(widget.onAttachToStory(context, item)),
            ),
            if (item.webViewLink != null)
              _LightboxDockButton(
                icon: Icons.open_in_new_rounded,
                label: 'Drive',
                onTap: () => PlatformOpener.openUrl(item.webViewLink!),
              ),
            _LightboxDockButton(
              icon: Icons.delete_outline_rounded,
              color: const Color(0xFFF87171),
              label: zh ? '删除' : 'Delete',
              onTap: () => _delete(item),
            ),
          ];
        },
      ),
    );
  }
}
