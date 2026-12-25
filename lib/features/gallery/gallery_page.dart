import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/drive_models.dart';
import '../../core/models/gallery_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

class GalleryPage extends StatefulWidget {
  const GalleryPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  int _sourceTab = 0; // 0: Local, 1: Google Drive Cloud
  String _selectedFolder = '';
  bool _favoritesOnly = false;
  String? _selectedPath;
  String? _selectedCloudId;
  int _visibleCount = 48;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
  }

  void _onScroll() {
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 360) {
      final total = _sourceTab == 0
          ? widget.controller.galleryItems.length
          : widget.controller.cloudImages.length;
      if (_visibleCount < total) {
        setState(() => _visibleCount += 48);
      }
    }
  }

  @override
  void dispose() {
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

  Future<void> _inspectExternalPng() async {
    final zh = widget.controller.strings.zh;
    const typeGroup = XTypeGroup(label: 'PNG', extensions: ['png']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;
    try {
      final bytes = await File(file.path).readAsBytes();
      final meta = PngMetadataParser.parse(bytes);
      widget.controller.importMetadataToStudio(meta);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '已解析「${file.name}」参数并导入创作台'
                : 'Imported ${file.name} to Studio',
          ),
          action: SnackBarAction(
            label: zh ? '前往创作' : 'Open Studio',
            onPressed: () =>
                widget.controller.selectDestination(AppDestination.studio),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _confirmDelete(GalleryItem item) async {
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
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '确认删除' : 'Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.controller.deleteGalleryImage(item.path);
      if (_selectedPath == item.path) {
        setState(() => _selectedPath = null);
      }
    }
  }

  Future<bool> _confirmDeleteCloud(DriveCloudImage item) async {
    final zh = widget.controller.strings.zh;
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
    if (ok != true) return false;
    try {
      await widget.controller.deleteCloudImage(item, permanent: permanent);
      if (_selectedCloudId == item.id && mounted) {
        setState(() => _selectedCloudId = null);
      }
      if (!mounted) return true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            permanent
                ? (zh ? '已永久删除云端图片：${item.name}' : 'Deleted ${item.name}')
                : (zh
                      ? '已移入 Google Drive 回收站：${item.name}'
                      : 'Moved ${item.name} to Drive Trash'),
          ),
        ),
      );
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
      return false;
    }
  }

  void _openLocalLightbox(List<GalleryItem> list, int initialIndex) {
    if (list.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.90),
      builder: (_) => _LocalImageLightbox(
        controller: widget.controller,
        items: list,
        initialIndex: initialIndex.clamp(0, list.length - 1),
        onDelete: (item) async {
          await _confirmDelete(item);
          return !widget.controller.galleryItems.any(
            (e) => e.path == item.path,
          );
        },
      ),
    );
  }

  void _openCloudLightbox(List<DriveCloudImage> list, int initialIndex) {
    if (list.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.90),
      builder: (_) => _CloudImageLightbox(
        controller: widget.controller,
        items: list,
        initialIndex: initialIndex.clamp(0, list.length - 1),
        onDelete: _confirmDeleteCloud,
      ),
    );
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

    return Column(
      children: [
        Container(
          color: palette.panelBg,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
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
                            ? 'Google Drive (${c.cloudImages.length})'
                            : 'Drive (${c.cloudImages.length})',
                      ),
                    ],
                    selected: _sourceTab,
                    onChanged: (v) {
                      setState(() {
                        _sourceTab = v;
                        _selectedFolder = '';
                        _visibleCount = 48;
                      });
                      if (v == 1 &&
                          c.drive.isConnected &&
                          c.cloudImages.isEmpty &&
                          !c.isLoadingCloudImages) {
                        unawaited(c.refreshCloudImages(silent: true));
                      }
                    },
                  ),
                  SizedBox(
                    width: 240,
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded, size: 15),
                        hintText: zh
                            ? '按文件名 / 提示词 / Seed 搜索...'
                            : 'Search filename, prompt, seed...',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (!isCloud) ...[
                    StudioTopPill(
                      icon: _favoritesOnly
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      label: zh ? '仅看收藏' : 'Favorites',
                      active: _favoritesOnly,
                      onTap: () =>
                          setState(() => _favoritesOnly = !_favoritesOnly),
                    ),
                    StudioTopPill(
                      icon: Icons.refresh_rounded,
                      label: zh ? '刷新' : 'Refresh',
                      onTap: () {
                        if (!c.isScanningGallery) unawaited(c.refreshGallery());
                      },
                    ),
                    StudioTopPill(
                      icon: Icons.folder_open_rounded,
                      label: zh ? '打开目录' : 'Open Folder',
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
                      label: c.isLoadingCloudImages
                          ? (zh ? '加载中...' : 'Loading...')
                          : (zh ? '刷新云端' : 'Refresh Drive'),
                      onTap: () {
                        if (c.drive.isConnected && !c.isLoadingCloudImages) {
                          unawaited(c.refreshCloudImages(silent: true));
                        }
                      },
                    ),
                    if (c.drive.isConnected)
                      FilledButton.tonalIcon(
                        onPressed: c.isSyncingCloudImages
                            ? null
                            : () async {
                                try {
                                  final n = await c.syncCloudImagesToLocal();
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        n > 0
                                            ? (zh
                                                  ? '已下载 $n 张云端历史图到本地画廊'
                                                  : 'Downloaded $n cloud image(s) locally')
                                            : (zh
                                                  ? '近期云端图片均已同步到本地'
                                                  : 'Cloud images are already synced locally'),
                                      ),
                                    ),
                                  );
                                } catch (e) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())),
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
                            : const Icon(Icons.download_rounded, size: 15),
                        label: Text(
                          c.isSyncingCloudImages
                              ? (zh ? '同步下载中...' : 'Syncing...')
                              : (zh ? '批量下载到本地' : 'Sync to Local'),
                        ),
                      ),
                  ],
                  FilledButton.tonalIcon(
                    onPressed: _inspectExternalPng,
                    icon: const Icon(Icons.image_search_outlined, size: 15),
                    label: Text(
                      zh ? '外部 PNG 读图导参' : 'Import External PNG',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              if (activeFolders.length > 1) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    _FolderPill(
                      label: zh ? '全部目录' : 'All Folders',
                      selected: _selectedFolder.isEmpty,
                      onTap: () => setState(() => _selectedFolder = ''),
                    ),
                    for (final f in activeFolders.take(18))
                      _FolderPill(
                        label: f,
                        selected: _selectedFolder == f,
                        onTap: () => setState(() => _selectedFolder = f),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        Container(height: 1, color: palette.hairline),
        Expanded(
          child: isCloud
              ? _buildCloudGalleryBody(context, c, zh, query)
              : _buildLocalGalleryBody(context, c, zh, query),
        ),
      ],
    );
  }

  Widget _buildLocalGalleryBody(
    BuildContext context,
    AppController c,
    bool zh,
    String query,
  ) {
    final palette = StudioPalette.of(context);
    final filtered = c.galleryItems.where((item) {
      if (_favoritesOnly && !item.isFavorite) return false;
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

    final paged = filtered.take(_visibleCount).toList();
    final selectedItem = _selectedPath != null
        ? filtered.where((i) => i.path == _selectedPath).firstOrNull
        : (filtered.isNotEmpty ? filtered.first : null);

    if (selectedItem != null && selectedItem.meta == null) {
      final path = selectedItem.path;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(c.ensureGalleryMetaLoaded(path));
      });
    }

    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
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
                zh ? '当前存图目录下还没有图片' : 'No images found in save folder',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 5),
              Text(
                c.effectiveSaveRootDir.isEmpty
                    ? (zh
                          ? '请先在「设置」中指定本地保存目录'
                          : 'Configure a save folder in Settings')
                    : c.effectiveSaveRootDir,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final showInspectorSide = constraints.maxWidth >= 900;
        final gridCols = showInspectorSide
            ? ((constraints.maxWidth - 350) ~/ 176).clamp(2, 6)
            : (constraints.maxWidth ~/ 176).clamp(2, 5);

        final grid = GridView.builder(
          controller: _scrollCtrl,
          scrollCacheExtent: const ScrollCacheExtent.pixels(640),
          addAutomaticKeepAlives: false,
          padding: const EdgeInsets.all(14),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: gridCols,
            mainAxisSpacing: 11,
            crossAxisSpacing: 11,
            childAspectRatio: 0.78,
          ),
          itemCount: paged.length,
          itemBuilder: (context, idx) {
            final item = paged[idx];
            final active = selectedItem?.path == item.path;
            return _GalleryThumbCard(
              item: item,
              active: active,
              onTap: () => _selectLocalItem(item),
              onDoubleTap: () {
                _selectLocalItem(item);
                _openLocalLightbox(filtered, idx);
              },
              onToggleFavorite: () => c.toggleFavoriteImage(item.path),
            );
          },
        );

        if (!showInspectorSide || selectedItem == null) {
          return grid;
        }

        final selectedIdx = filtered.indexWhere(
          (e) => e.path == selectedItem.path,
        );
        return Row(
          children: [
            Expanded(child: grid),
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
    String query,
  ) {
    final palette = StudioPalette.of(context);
    if (!c.drive.isConnected) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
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

    if (!c.drive.hasFullDriveScope && c.cloudImages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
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
                zh ? '需要升级 Google Drive 权限以读取历史图片' : 'Upgrade Google Drive permission to view historical images',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Text(
                zh
                    ? '你之前使用的是受限权限（drive.file），只能看见本软件新上传的图。点击下方重新授权一次即可读取 Chrome 插件之前保存的所有图片与词库！'
                    : 'Re-authorize once with full Drive scope to read Chrome extension history & images.',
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
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(
                            context,
                          ).showSnackBar(SnackBar(content: Text(e.toString())));
                        }
                      },
                child: Text(zh ? '立即升级授权并扫描云图' : 'Upgrade & Scan Drive'),
              ),
            ],
          ),
        ),
      );
    }

    if (c.isLoadingCloudImages && c.cloudImages.isEmpty) {
      return Center(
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
      );
    }

    final filtered = c.cloudImages.where((img) {
      if (_selectedFolder.isNotEmpty && img.folderPath != _selectedFolder) {
        return false;
      }
      if (query.isEmpty) return true;
      return img.name.toLowerCase().contains(query) ||
          img.folderPath.toLowerCase().contains(query) ||
          (img.meta?.prompt.toLowerCase().contains(query) ?? false) ||
          (img.meta?.seed?.toString().contains(query) ?? false);
    }).toList();

    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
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
                zh
                    ? '云端目录「${c.drive.folderPath}/」暂未找到匹配图片'
                    : 'No images found in Drive folder "${c.drive.folderPath}/"',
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

    if (selectedCloud != null &&
        c.cachedCloudImageBytes(selectedCloud.id) == null &&
        !c.isLoadingCloudImage(selectedCloud.id)) {
      final target = selectedCloud;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(c.loadCloudImageBytes(target));
      });
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final showInspectorSide = constraints.maxWidth >= 900;
        final gridCols = showInspectorSide
            ? ((constraints.maxWidth - 350) ~/ 176).clamp(2, 6)
            : (constraints.maxWidth ~/ 176).clamp(2, 5);

        final grid = GridView.builder(
          controller: _scrollCtrl,
          scrollCacheExtent: const ScrollCacheExtent.pixels(640),
          addAutomaticKeepAlives: false,
          padding: const EdgeInsets.all(14),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: gridCols,
            mainAxisSpacing: 11,
            crossAxisSpacing: 11,
            childAspectRatio: 0.78,
          ),
          itemCount: paged.length,
          itemBuilder: (context, idx) {
            final img = paged[idx];
            final active = selectedCloud?.id == img.id;
            return _CloudThumbCard(
              image: img,
              cachedBytes: c.cachedCloudImageBytes(img.id),
              accessToken: c.drive.accessToken,
              active: active,
              onTap: () => _selectCloudItem(img),
              onDoubleTap: () {
                _selectCloudItem(img);
                _openCloudLightbox(filtered, idx);
              },
            );
          },
        );

        if (!showInspectorSide || selectedCloud == null) {
          return grid;
        }

        final selectedCloudIdx = filtered.indexWhere(
          (e) => e.id == selectedCloud.id,
        );
        return Row(
          children: [
            Expanded(child: grid),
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

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 260,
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
                  child: InteractiveViewer(
                    maxScale: 4,
                    child: Image.file(
                      File(item.path),
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.medium,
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
                tooltip: zh ? '全屏放大查看' : 'Fullscreen zoom',
                onPressed: onZoom,
                icon: const Icon(Icons.zoom_in_rounded, size: 18),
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
          const SizedBox(height: 10),
          _buildMetadataSection(
            context,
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
    final bytes = c.cachedCloudImageBytes(item.id);
    final loading = c.isLoadingCloudImage(item.id);
    final hiResThumb = item.thumbnailLink?.replaceFirst(
      RegExp(r'=s\d+$'),
      '=s1200',
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 260,
            decoration: BoxDecoration(
              color: palette.canvasBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (bytes != null)
                  GestureDetector(
                    onDoubleTap: onZoom,
                    child: InteractiveViewer(
                      maxScale: 4,
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  )
                else if (hiResThumb != null && hiResThumb.isNotEmpty)
                  GestureDetector(
                    onDoubleTap: onZoom,
                    child: Image.network(
                      hiResThumb,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.medium,
                      headers: c.drive.accessToken.isNotEmpty
                          ? {'Authorization': 'Bearer ${c.drive.accessToken}'}
                          : null,
                      errorBuilder: (_, _, _) => Center(
                        child: Icon(
                          Icons.cloud_download_outlined,
                          size: 32,
                          color: palette.mutedText,
                        ),
                      ),
                    ),
                  )
                else
                  Center(
                    child: loading
                        ? const CircularProgressIndicator(strokeWidth: 2)
                        : Icon(
                            Icons.cloud_download_outlined,
                            size: 32,
                            color: palette.mutedText,
                          ),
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
                tooltip: zh ? '全屏放大查看' : 'Fullscreen zoom',
                onPressed: onZoom,
                icon: const Icon(Icons.zoom_in_rounded, size: 18),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: zh ? '下载保存到本地画廊' : 'Save to local gallery',
                onPressed: () async {
                  try {
                    final saved = await c.downloadCloudImageToLocal(item);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          zh ? '已保存至本地：$saved' : 'Saved locally: $saved',
                        ),
                      ),
                    );
                  } catch (e) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(e.toString())));
                  }
                },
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
          const SizedBox(height: 10),
          if (loading && item.meta == null)
            Text(
              zh
                  ? '正在加载原图并解析 NovelAI 元数据...'
                  : 'Loading original PNG metadata...',
              style: textTheme.bodySmall,
            )
          else
            _buildMetadataSection(
              context,
              fileName: item.name,
              meta: item.meta,
              zh: zh,
            ),
        ],
      ),
    );
  }

  Widget _buildMetadataSection(
    BuildContext context, {
    required String fileName,
    required ParsedPngMeta? meta,
    required bool zh,
  }) {
    final c = widget.controller;
    final palette = StudioPalette.of(context);
    final textTheme = Theme.of(context).textTheme;

    if (meta == null || !meta.hasMetadata) {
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            if (meta.modelLabel.isNotEmpty)
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(meta.modelLabel),
              ),
            if (meta.width != null && meta.height != null)
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text('${meta.width}×${meta.height}'),
              ),
            if (meta.steps != null)
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text('Steps ${meta.steps}'),
              ),
            if (meta.scale != null)
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text('CFG ${meta.scale}'),
              ),
            if (meta.sampler.isNotEmpty)
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(meta.sampler),
              ),
            if (meta.seed != null)
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text('Seed ${meta.seed}'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            FilledButton.icon(
              onPressed: () {
                c.importMetadataToStudio(meta);
                c.selectDestination(AppDestination.studio);
              },
              icon: const Icon(Icons.publish_rounded, size: 14),
              label: Text(zh ? '全部导回创作台' : 'Import All'),
            ),
            OutlinedButton(
              onPressed: () {
                c.importMetadataToStudio(
                  meta,
                  applyPrompt: false,
                  applyParams: true,
                );
                c.selectDestination(AppDestination.studio);
              },
              child: Text(zh ? '仅导参数' : 'Params Only'),
            ),
            OutlinedButton(
              onPressed: () {
                final parts = PromptTools.splitPromptParts(meta.prompt);
                c.upsertPreset(
                  Preset(
                    id: '',
                    name: fileName.replaceAll(
                      RegExp(r'\.png$', caseSensitive: false),
                      '',
                    ),
                    style: parts.style,
                    prompt: parts.prompt,
                    quality: parts.quality,
                    negative: meta.negative,
                    model: meta.modelLabel,
                    width: meta.width,
                    height: meta.height,
                    steps: meta.steps,
                    guidance: meta.scale,
                    sampler: meta.sampler,
                    seed: meta.seed,
                    useCoords: meta.useCoords,
                    roles: meta.characters,
                  ),
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(zh ? '已存为整套预设' : 'Saved as preset')),
                );
              },
              child: Text(zh ? '存为预设' : 'Save Preset'),
            ),
          ],
        ),
        const SizedBox(height: 11),
        _MetaTextBox(
          title: zh ? '正向提示词' : 'Prompt',
          content: meta.prompt,
          zh: zh,
        ),
        if (meta.negative.isNotEmpty) ...[
          const SizedBox(height: 8),
          _MetaTextBox(
            title: zh ? '负面提示词' : 'Negative Prompt',
            content: meta.negative,
            zh: zh,
          ),
        ],
        if (meta.characters.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (var i = 0; i < meta.characters.length; i++) ...[
            _MetaTextBox(
              title: zh ? '角色 #${i + 1}' : 'Character #${i + 1}',
              content: meta.characters[i].prompt,
              zh: zh,
            ),
            const SizedBox(height: 6),
          ],
        ],
      ],
    );
  }
}

class _FolderPill extends StatelessWidget {
  const _FolderPill({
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
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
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
      ),
    );
  }
}

class _GalleryThumbCard extends StatefulWidget {
  const _GalleryThumbCard({
    required this.item,
    required this.active,
    required this.onTap,
    required this.onDoubleTap,
    required this.onToggleFavorite,
  });

  final GalleryItem item;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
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

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: palette.elevatedBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: widget.active
                  ? primary
                  : (_hovered
                        ? primary.withValues(alpha: 0.45)
                        : palette.hairline),
              width: widget.active ? 2 : 1,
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
              Positioned(
                top: 6,
                right: 6,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 120),
                  opacity: _hovered || item.isFavorite ? 1.0 : 0.0,
                  child: GestureDetector(
                    onTap: widget.onToggleFavorite,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.58),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        item.isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 13.5,
                        color: item.isFavorite
                            ? Colors.pinkAccent
                            : Colors.white,
                      ),
                    ),
                  ),
                ),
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
    required this.image,
    required this.cachedBytes,
    required this.accessToken,
    required this.active,
    required this.onTap,
    required this.onDoubleTap,
  });

  final DriveCloudImage image;
  final Uint8List? cachedBytes;
  final String accessToken;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  State<_CloudThumbCard> createState() => _CloudThumbCardState();
}

class _CloudThumbCardState extends State<_CloudThumbCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final img = widget.image;
    final hiResThumb = img.thumbnailLink?.replaceFirst(
      RegExp(r'=s\d+$'),
      '=s640',
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: palette.elevatedBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: widget.active
                  ? primary
                  : (_hovered
                        ? primary.withValues(alpha: 0.45)
                        : palette.hairline),
              width: widget.active ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.cachedBytes != null)
                Image.memory(
                  widget.cachedBytes!,
                  fit: BoxFit.cover,
                  cacheWidth: 640,
                  filterQuality: FilterQuality.medium,
                )
              else if (hiResThumb != null && hiResThumb.isNotEmpty)
                Image.network(
                  hiResThumb,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                  headers: widget.accessToken.isNotEmpty
                      ? {'Authorization': 'Bearer ${widget.accessToken}'}
                      : null,
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      Icons.cloud_outlined,
                      size: 26,
                      color: palette.mutedText,
                    ),
                  ),
                )
              else
                Center(
                  child: Icon(
                    Icons.cloud_outlined,
                    size: 26,
                    color: palette.mutedText,
                  ),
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
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Icon(
                    Icons.cloud_done_outlined,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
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
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(zh ? '已复制' : 'Copied')),
                  );
                },
                child: const Icon(Icons.copy_rounded, size: 14),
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

class _LightboxShell extends StatefulWidget {
  const _LightboxShell({
    required this.title,
    required this.subtitle,
    required this.index,
    required this.total,
    required this.zh,
    required this.imageChild,
    required this.actions,
    required this.onPrev,
    required this.onNext,
  });

  final String title;
  final String subtitle;
  final int index;
  final int total;
  final bool zh;
  final Widget imageChild;
  final List<Widget> actions;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  State<_LightboxShell> createState() => _LightboxShellState();
}

class _LightboxShellState extends State<_LightboxShell> {
  final TransformationController _transformCtrl = TransformationController();
  double _scale = 1.0;

  @override
  void didUpdateWidget(covariant _LightboxShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index || oldWidget.title != widget.title) {
      _resetZoom();
    }
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    super.dispose();
  }

  void _setScale(double next) {
    final clamped = next.clamp(0.5, 8.0);
    _transformCtrl.value = Matrix4.diagonal3Values(clamped, clamped, 1.0);
    setState(() => _scale = clamped);
  }

  void _resetZoom() {
    _transformCtrl.value = Matrix4.identity();
    setState(() => _scale = 1.0);
  }

  void _toggleDoubleTapZoom() {
    if (_scale > 1.2) {
      _resetZoom();
    } else {
      _setScale(2.5);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            widget.onPrev?.call(),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            widget.onNext?.call(),
        const SingleActivator(LogicalKeyboardKey.equal): () =>
            _setScale(_scale * 1.25),
        const SingleActivator(LogicalKeyboardKey.minus): () =>
            _setScale(_scale / 1.25),
        const SingleActivator(LogicalKeyboardKey.digit0): _resetZoom,
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: Colors.transparent,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                onDoubleTap: _toggleDoubleTapZoom,
                child: InteractiveViewer(
                  transformationController: _transformCtrl,
                  minScale: 0.5,
                  maxScale: 8.0,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  onInteractionUpdate: (_) {
                    final s = _transformCtrl.value.getMaxScaleOnAxis();
                    if ((s - _scale).abs() > 0.01) {
                      setState(() => _scale = s);
                    }
                  },
                  child: Center(child: widget.imageChild),
                ),
              ),
              // Top bar
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.78),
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
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${widget.index + 1} / ${widget.total} · ${widget.subtitle}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _LightboxIconBtn(
                        icon: Icons.zoom_out_rounded,
                        tooltip: zh ? '缩小 (-)' : 'Zoom out (-)',
                        onTap: () => _setScale(_scale / 1.25),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: GestureDetector(
                          onTap: _resetZoom,
                          child: Text(
                            '${(_scale * 100).round()}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontFamily: 'JetBrainsMono',
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                      _LightboxIconBtn(
                        icon: Icons.zoom_in_rounded,
                        tooltip: zh ? '放大 (+)' : 'Zoom in (+)',
                        onTap: () => _setScale(_scale * 1.25),
                      ),
                      _LightboxIconBtn(
                        icon: Icons.fit_screen_rounded,
                        tooltip: zh ? '适应窗口 (0)' : 'Reset zoom (0)',
                        onTap: _resetZoom,
                      ),
                      const SizedBox(width: 8),
                      ...widget.actions,
                      const SizedBox(width: 6),
                      _LightboxIconBtn(
                        icon: Icons.close_rounded,
                        tooltip: zh ? '关闭 (Esc)' : 'Close (Esc)',
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
              ),
              // Prev / Next arrows
              if (widget.onPrev != null)
                Positioned(
                  left: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _LightboxNavArrow(
                      icon: Icons.chevron_left_rounded,
                      onTap: widget.onPrev!,
                    ),
                  ),
                ),
              if (widget.onNext != null)
                Positioned(
                  right: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _LightboxNavArrow(
                      icon: Icons.chevron_right_rounded,
                      onTap: widget.onNext!,
                    ),
                  ),
                ),
              // Bottom tip
              Positioned(
                bottom: 14,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        zh ? '滚轮缩放 · 拖拽平移 · 双击切换 2.5× · ←/→ 切图 · Esc 关闭' : 'Scroll to zoom · Drag to pan · Double-click 2.5× · ←/→ navigate · Esc close',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 11,
                        ),
                      ),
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

class _LightboxIconBtn extends StatelessWidget {
  const _LightboxIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, size: 19, color: color ?? Colors.white),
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

class _LocalImageLightbox extends StatefulWidget {
  const _LocalImageLightbox({
    required this.controller,
    required this.items,
    required this.initialIndex,
    required this.onDelete,
  });

  final AppController controller;
  final List<GalleryItem> items;
  final int initialIndex;
  final Future<bool> Function(GalleryItem item) onDelete;

  @override
  State<_LocalImageLightbox> createState() => _LocalImageLightboxState();
}

class _LocalImageLightboxState extends State<_LocalImageLightbox> {
  late List<GalleryItem> _items;
  late int _index;

  @override
  void initState() {
    super.initState();
    _items = List<GalleryItem>.from(widget.items);
    _index = widget.initialIndex.clamp(0, _items.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final item = _items[_index];
    final isFav =
        c.galleryItems
            .where((e) => e.path == item.path)
            .firstOrNull
            ?.isFavorite ??
        item.isFavorite;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => _LightboxShell(
        title: item.fileName,
        subtitle: '${item.folderName} · ${(item.fileSize / 1024).round()} KB',
        index: _index,
        total: _items.length,
        zh: zh,
        imageChild: Image.file(
          File(item.path),
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
        onPrev: _index > 0 ? () => setState(() => _index--) : null,
        onNext: _index < _items.length - 1
            ? () => setState(() => _index++)
            : null,
        actions: [
          _LightboxIconBtn(
            icon: isFav
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            color: isFav ? Colors.pinkAccent : Colors.white,
            tooltip: zh ? '收藏' : 'Favorite',
            onTap: () => c.toggleFavoriteImage(item.path),
          ),
          _LightboxIconBtn(
            icon: Icons.folder_open_rounded,
            tooltip: zh ? '在系统文件夹中显示' : 'Reveal in folder',
            onTap: () => PlatformOpener.revealFile(item.path),
          ),
          _LightboxIconBtn(
            icon: Icons.delete_outline_rounded,
            color: const Color(0xFFF87171),
            tooltip: zh ? '删除本地图片' : 'Delete image',
            onTap: () async {
              final deleted = await widget.onDelete(item);
              if (!deleted || !mounted) return;
              setState(() {
                _items.removeAt(_index);
                if (_items.isEmpty) {
                  Navigator.of(context).pop();
                } else if (_index >= _items.length) {
                  _index = _items.length - 1;
                }
              });
            },
          ),
        ],
      ),
    );
  }
}

class _CloudImageLightbox extends StatefulWidget {
  const _CloudImageLightbox({
    required this.controller,
    required this.items,
    required this.initialIndex,
    required this.onDelete,
  });

  final AppController controller;
  final List<DriveCloudImage> items;
  final int initialIndex;
  final Future<bool> Function(DriveCloudImage item) onDelete;

  @override
  State<_CloudImageLightbox> createState() => _CloudImageLightboxState();
}

class _CloudImageLightboxState extends State<_CloudImageLightbox> {
  late List<DriveCloudImage> _items;
  late int _index;

  @override
  void initState() {
    super.initState();
    _items = List<DriveCloudImage>.from(widget.items);
    _index = widget.initialIndex.clamp(0, _items.length - 1);
    _ensureCurrentLoaded();
  }

  void _ensureCurrentLoaded() {
    if (_items.isEmpty) return;
    final current = _items[_index];
    if (widget.controller.cachedCloudImageBytes(current.id) == null) {
      unawaited(widget.controller.loadCloudImageBytes(current));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final item = _items[_index];

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final bytes = c.cachedCloudImageBytes(item.id);
        final loading = c.isLoadingCloudImage(item.id);
        final hiResThumb = item.thumbnailLink?.replaceFirst(
          RegExp(r'=s\d+$'),
          '=s1600',
        );

        Widget imgWidget;
        if (bytes != null) {
          imgWidget = Image.memory(
            bytes,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          );
        } else if (hiResThumb != null && hiResThumb.isNotEmpty) {
          imgWidget = Stack(
            alignment: Alignment.center,
            children: [
              Image.network(
                hiResThumb,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
                headers: c.drive.accessToken.isNotEmpty
                    ? {'Authorization': 'Bearer ${c.drive.accessToken}'}
                    : null,
              ),
              if (loading)
                Positioned(
                  bottom: 52,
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
        } else {
          imgWidget = const CircularProgressIndicator(color: Colors.white);
        }

        return _LightboxShell(
          title: item.name,
          subtitle:
              'Drive/${item.folderPath} · ${(item.size / 1024).round()} KB${bytes != null ? (zh ? " · 无损原图" : " · Lossless") : ""}',
          index: _index,
          total: _items.length,
          zh: zh,
          imageChild: imgWidget,
          onPrev: _index > 0
              ? () {
                  setState(() => _index--);
                  _ensureCurrentLoaded();
                }
              : null,
          onNext: _index < _items.length - 1
              ? () {
                  setState(() => _index++);
                  _ensureCurrentLoaded();
                }
              : null,
          actions: [
            _LightboxIconBtn(
              icon: Icons.download_rounded,
              tooltip: zh ? '保存到本地画廊' : 'Save to local gallery',
              onTap: () async {
                try {
                  final saved = await c.downloadCloudImageToLocal(item);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        zh ? '已保存至本地：$saved' : 'Saved locally: $saved',
                      ),
                    ),
                  );
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(e.toString())));
                }
              },
            ),
            if (item.webViewLink != null)
              _LightboxIconBtn(
                icon: Icons.open_in_new_rounded,
                tooltip: zh ? '在 Google Drive 中打开' : 'Open in Drive',
                onTap: () => PlatformOpener.openUrl(item.webViewLink!),
              ),
            _LightboxIconBtn(
              icon: Icons.delete_outline_rounded,
              color: const Color(0xFFF87171),
              tooltip: zh ? '删除云端图片' : 'Delete cloud image',
              onTap: () async {
                final deleted = await widget.onDelete(item);
                if (!deleted || !mounted) return;
                setState(() {
                  _items.removeAt(_index);
                  if (_items.isEmpty) {
                    Navigator.of(context).pop();
                  } else if (_index >= _items.length) {
                    _index = _items.length - 1;
                    _ensureCurrentLoaded();
                  } else {
                    _ensureCurrentLoaded();
                  }
                });
              },
            ),
          ],
        );
      },
    );
  }
}
