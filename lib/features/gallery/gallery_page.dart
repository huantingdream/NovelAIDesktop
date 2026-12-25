import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/gallery_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/prompt_tools.dart';

class GalleryPage extends StatefulWidget {
  const GalleryPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedFolder = '';
  bool _favoritesOnly = false;
  String? _selectedPath;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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
                ? '已解析「${file.name}」参数并导入创作工坊'
                : 'Imported ${file.name} to Studio',
          ),
          action: SnackBarAction(
            label: zh ? '前往工坊' : 'Open Studio',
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

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final colorScheme = Theme.of(context).colorScheme;
    final query = _searchCtrl.text.trim().toLowerCase();

    final folders = c.galleryItems.map((i) => i.folderName).toSet().toList()
      ..sort();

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

    final selectedItem = _selectedPath != null
        ? filtered.where((i) => i.path == _selectedPath).firstOrNull
        : (filtered.isNotEmpty ? filtered.first : null);

    return Column(
      children: [
        // Filter toolbar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        hintText: zh
                            ? '按提示词 / Seed / 模型 / 文件名搜索...'
                            : 'Search prompt, seed, model...',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  FilterChip(
                    selected: _favoritesOnly,
                    avatar: Icon(
                      _favoritesOnly
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: 16,
                    ),
                    label: Text(zh ? '仅看收藏' : 'Favorites'),
                    onSelected: (v) => setState(() => _favoritesOnly = v),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.isScanningGallery ? null : c.refreshGallery,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(
                      zh
                          ? '刷新 (${c.galleryItems.length})'
                          : 'Refresh (${c.galleryItems.length})',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.effectiveSaveRootDir.isEmpty
                        ? null
                        : () => PlatformOpener.openDirectory(
                            c.effectiveSaveRootDir,
                          ),
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: Text(zh ? '打开存图目录' : 'Open Folder'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _inspectExternalPng,
                    icon: const Icon(Icons.image_search_outlined, size: 16),
                    label: Text(zh ? '外部 PNG 读图导参' : 'Import External PNG'),
                  ),
                ],
              ),
              if (folders.length > 1) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      label: Text(zh ? '全部目录' : 'All Folders'),
                      selected: _selectedFolder.isEmpty,
                      onSelected: (_) => setState(() => _selectedFolder = ''),
                    ),
                    for (final f in folders.take(12))
                      ChoiceChip(
                        label: Text(f, style: const TextStyle(fontSize: 11)),
                        selected: _selectedFolder == f,
                        onSelected: (_) => setState(() => _selectedFolder = f),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.photo_library_outlined,
                          size: 48,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          zh
                              ? '当前存图目录下还没有图片'
                              : 'No images found in save folder',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          c.effectiveSaveRootDir.isEmpty
                              ? (zh
                                    ? '请先在「设置」中指定本地保存目录'
                                    : 'Configure a save folder in Settings')
                              : c.effectiveSaveRootDir,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final showInspectorSide = constraints.maxWidth >= 900;
                    final gridCols = showInspectorSide
                        ? ((constraints.maxWidth - 360) ~/ 170).clamp(2, 6)
                        : (constraints.maxWidth ~/ 170).clamp(2, 5);

                    final grid = GridView.builder(
                      padding: const EdgeInsets.all(14),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: gridCols,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 0.78,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (context, idx) {
                        final item = filtered[idx];
                        final active = selectedItem?.path == item.path;
                        return InkWell(
                          onTap: () =>
                              setState(() => _selectedPath = item.path),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: active
                                    ? colorScheme.primary
                                    : colorScheme.outlineVariant,
                                width: active ? 2 : 1,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.file(
                                  File(item.path),
                                  fit: BoxFit.cover,
                                  cacheWidth: 360,
                                  errorBuilder: (_, _, _) => const Center(
                                    child: Icon(Icons.broken_image_outlined),
                                  ),
                                ),
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: InkWell(
                                    onTap: () =>
                                        c.toggleFavoriteImage(item.path),
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Icon(
                                        item.isFavorite
                                            ? Icons.favorite_rounded
                                            : Icons.favorite_border_rounded,
                                        size: 15,
                                        color: item.isFavorite
                                            ? Colors.pinkAccent
                                            : Colors.white,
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
                                    color: Colors.black.withValues(alpha: 0.65),
                                    child: Text(
                                      item.meta?.seed != null
                                          ? 'Seed ${item.meta!.seed}'
                                          : item.fileName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );

                    if (!showInspectorSide || selectedItem == null) {
                      return grid;
                    }

                    return Row(
                      children: [
                        Expanded(child: grid),
                        const VerticalDivider(width: 1),
                        SizedBox(
                          width: 360,
                          child: _buildInspector(context, selectedItem, zh),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildInspector(BuildContext context, GalleryItem item, bool zh) {
    final c = widget.controller;
    final meta = item.meta;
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
              color: colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: InteractiveViewer(
              maxScale: 4,
              child: Image.file(File(item.path), fit: BoxFit.contain),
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
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${item.folderName} · ${(item.fileSize / 1024).round()} KB',
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: zh ? '收藏' : 'Favorite',
                onPressed: () => c.toggleFavoriteImage(item.path),
                icon: Icon(
                  item.isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: item.isFavorite ? Colors.pinkAccent : null,
                ),
              ),
              IconButton(
                tooltip: zh ? '在系统文件夹中显示' : 'Reveal in folder',
                onPressed: () => PlatformOpener.revealFile(item.path),
                icon: const Icon(Icons.folder_open_rounded),
              ),
              IconButton(
                tooltip: zh ? '删除文件' : 'Delete file',
                onPressed: () => _confirmDelete(item),
                icon: Icon(Icons.delete_outline, color: colorScheme.error),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (meta == null || !meta.hasMetadata)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                zh
                    ? '未在此图片中检测到 NovelAI 元数据。'
                    : 'No NovelAI PNG metadata detected in this file.',
                style: textTheme.bodySmall,
              ),
            )
          else ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (meta.modelLabel.isNotEmpty)
                  Chip(
                    label: Text(
                      meta.modelLabel,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                if (meta.width != null && meta.height != null)
                  Chip(
                    label: Text(
                      '${meta.width}×${meta.height}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                if (meta.steps != null)
                  Chip(
                    label: Text(
                      'Steps ${meta.steps}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                if (meta.scale != null)
                  Chip(
                    label: Text(
                      'CFG ${meta.scale}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                if (meta.sampler.isNotEmpty)
                  Chip(
                    label: Text(
                      meta.sampler,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                if (meta.seed != null)
                  Chip(
                    label: Text(
                      'Seed ${meta.seed}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () {
                    c.importMetadataToStudio(meta);
                    c.selectDestination(AppDestination.studio);
                  },
                  icon: const Icon(Icons.publish_rounded, size: 16),
                  label: Text(zh ? '全部导回工坊' : 'Import All to Studio'),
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
                  child: Text(zh ? '仅导 Seed 与参数' : 'Params & Seed Only'),
                ),
                OutlinedButton(
                  onPressed: () {
                    final parts = PromptTools.splitPromptParts(meta.prompt);
                    c.upsertPreset(
                      Preset(
                        id: '',
                        name: item.fileName.replaceAll('.png', ''),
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
                      SnackBar(
                        content: Text(zh ? '已存为整套预设' : 'Saved as preset'),
                      ),
                    );
                  },
                  child: Text(zh ? '存为预设' : 'Save Preset'),
                ),
              ],
            ),
            const SizedBox(height: 12),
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
        ],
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
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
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
          SelectableText(content, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
