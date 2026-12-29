import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/services/storage_space.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/studio_controls.dart';

String _size(int bytes) {
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB'];
  var value = bytes.toDouble();
  var index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  return '${value.toStringAsFixed(value == value.round() ? 0 : 1)} ${units[index]}';
}

class StorageCard extends StatefulWidget {
  const StorageCard({super.key, required this.controller});

  final AppController controller;

  @override
  State<StorageCard> createState() => _StorageCardState();
}

enum _Step { confirming, working }

class _StorageCardState extends State<StorageCard> {
  StorageSpace? _space;
  _Step? _step;
  bool _failed = false;

  // A null result means cancel. A false result keeps all caches.
  Future<bool?> _confirm(StorageSpace preview) {
    final t = widget.controller.strings.t;
    var cache = false;
    return showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final bytes =
              preview.reclaimableBytes + (cache ? preview.cacheBytes : 0);
          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            constraints: const BoxConstraints(maxWidth: 480),
            title: Text(t('安全清理预览', 'Review cleanup')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Text(
                  t(
                    '预计可释放 ${_size(bytes)}',
                    'Estimated savings · ${_size(bytes)}',
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (preview.reclaimableBytes > 0)
                  Text(
                    t(
                      '仅移除已确认不再使用的旧存档片段（${_size(preview.reclaimableBytes)}）。',
                      'Remove only old save data confirmed to be unused (${_size(preview.reclaimableBytes)}).',
                    ),
                  ),
                if (preview.cacheBytes > 0)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      t(
                        '清理缓存（${_size(preview.cacheBytes)}）',
                        'Clear cache (${_size(preview.cacheBytes)})',
                      ),
                    ),
                    subtitle: Text(
                      t(
                        '包含 Drive 缩略图和 Vibe 编码。重新编码可能消耗 Anlas。',
                        'Includes Drive thumbnails and Vibe encodings. Re-encoding may cost Anlas.',
                      ),
                    ),
                    value: cache,
                    onChanged: (value) => update(() => cache = value == true),
                  ),
                Text(
                  t(
                    '保留作品、原图、备份、草稿和所有同步删除标记。',
                    'Keeps your work, original images, backups, drafts and all sync deletion records.',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: bytes > 0
                    ? () => Navigator.pop(context, cache)
                    : null,
                child: Text(t('确认清理', 'Confirm cleanup')),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _run([StorageSpace? preview]) async {
    if (_step != null) return;
    final c = widget.controller;
    try {
      if (preview != null) setState(() => _step = _Step.confirming);
      final cache = preview == null ? false : await _confirm(preview);
      if (!mounted || cache == null) return;
      if (preview != null && _isBusy(c)) {
        showStudioFeedback(
          context,
          c.strings.t(
            '正在生图、写文或同步 Drive，请完成后再清理。',
            'Wait for image generation, writing, or Drive sync to finish.',
          ),
        );
        return;
      }
      setState(() {
        _step = _Step.working;
        _failed = false;
      });
      final next = preview == null
          ? await c.inspectStorage()
          : await c.cleanStorage(preview, clearCache: cache);
      if (!mounted) return;
      _space = next;
      if (preview != null) {
        final t = c.strings.t;
        final saved = preview.totalBytes - next.totalBytes;
        showStudioFeedback(
          context,
          next.failures > 0
              ? t(
                  '部分项目无法处理，已更新统计。',
                  'Some items were unavailable. Usage updated.',
                )
              : saved > 0
              ? t(
                  '占用比预览时减少 ${_size(saved)}。',
                  'Storage use is down ${_size(saved)} since the preview.',
                )
              : t('已重新核对存档，空间占用未减少。', 'Usage rechecked. No space was freed.'),
        );
      }
    } catch (_) {
      // Do not reuse a stale preview after a failed operation.
      _space = null;
      _failed = true;
    } finally {
      if (mounted) setState(() => _step = null);
    }
  }

  bool _isBusy(AppController c) =>
      c.isGenerating || c.isGeneratingStory || c.isSyncingDrive;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = c.strings.t;
    final space = _space;
    final theme = Theme.of(context);
    final warning = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.error,
    );
    return SectionCard(
      title: t('本机空间占用', 'Local storage'),
      subtitle: t(
        '统计存档、故事素材和缓存。画廊原图和手动导出的文件不计入总量。',
        'Counts local saves, story assets and caches. Excludes original gallery images and manual exports.',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          if (space != null) ...[
            Text(
              t(
                '已统计 ${_size(space.totalBytes)}',
                'Total measured · ${_size(space.totalBytes)}',
              ),
              style: theme.textTheme.titleMedium,
            ),
            _breakdown([
              (t('配置与词库', 'Settings and library'), space.configBytes),
              (
                t(
                  '故事存档（${space.storyCount} 篇）',
                  'Stories (${space.storyCount})',
                ),
                space.storyBytes,
              ),
              (t('用量记录', 'Usage records'), space.usageBytes),
              (t('故事素材', 'Story assets'), space.assetBytes),
              (t('恢复草稿', 'Recovery drafts'), space.draftBytes),
              (t('回退与历史备份', 'Recovery and history'), space.backupBytes),
              (t('旧存档片段', 'Old save data'), space.retiredBytes),
              (t('可再生成缓存', 'Rebuildable cache'), space.cacheBytes),
            ]),
            const Divider(height: 1),
            if (space.reclaimableBytes > 0)
              Text(
                t(
                  '旧存档片段中有 ${_size(space.reclaimableBytes)} 可安全移除。',
                  'You can safely remove ${_size(space.reclaimableBytes)} of old save data.',
                ),
              )
            else if (space.cacheBytes > 0)
              Text(t('目前仅有缓存可选清理。', 'Only caches can be cleared.'))
            else if (space.failures == 0)
              Text(t('暂无可安全清理的内容。', 'Nothing to clean up.')),
            Text(
              t(
                '保留 ${space.tombstoneCount} 条同步删除标记，防止离线设备重新同步已删除的内容。',
                'Deletion records kept · ${space.tombstoneCount}. They prevent offline devices from restoring deleted items when they sync.',
              ),
              style: theme.textTheme.bodySmall,
            ),
            if (space.failures > 0)
              Text(
                t(
                  '有 ${space.failures} 项无法访问，统计可能不完整。',
                  'Some items were unavailable. Totals may be incomplete.',
                ),
                style: warning,
              ),
          ],
          if (_failed)
            Text(
              t(
                '操作未完成，请重新统计后再试。',
                'Operation incomplete. Check storage again to retry.',
              ),
              style: warning,
            ),
          if (_step == _Step.working) const LinearProgressIndicator(),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _step != null ? null : () => _run(),
                icon: Icon(
                  space == null ? Icons.storage_rounded : Icons.refresh_rounded,
                  size: 17,
                ),
                label: Text(
                  space == null
                      ? t('统计空间占用', 'Check storage')
                      : t('重新统计', 'Refresh'),
                ),
              ),
              if (space != null)
                Tooltip(
                  message: _isBusy(c)
                      ? t(
                          '生图、写文或 Drive 同步进行中，暂不可清理',
                          'Disabled while generating, writing, or syncing Drive',
                        )
                      : '',
                  child: FilledButton.icon(
                    onPressed:
                        _step != null ||
                            _isBusy(c) ||
                            (space.reclaimableBytes == 0 &&
                                space.cacheBytes == 0)
                        ? null
                        : () => _run(space),
                    icon: const Icon(
                      Icons.cleaning_services_outlined,
                      size: 17,
                    ),
                    label: Text(t('安全清理', 'Safe cleanup')),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _breakdown(List<(String, int)> entries) => LayoutBuilder(
    builder: (context, box) {
      const gap = 24.0;
      final twoColumns =
          box.maxWidth >= MediaQuery.textScalerOf(context).scale(540);
      final width = twoColumns ? (box.maxWidth - gap) / 2 : box.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: 8,
        children: [
          for (final (label, bytes) in entries)
            SizedBox(
              width: width,
              child: Row(
                children: [
                  Expanded(child: Text(label)),
                  const SizedBox(width: 8),
                  Text(
                    _size(bytes),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
