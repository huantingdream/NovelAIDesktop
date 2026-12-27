import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/drive_models.dart';
import '../../core/services/drive_history.dart';
import '../../core/theme/app_theme.dart';

class DriveHistoryDialog extends StatefulWidget {
  const DriveHistoryDialog({
    super.key,
    required this.controller,
    required this.zh,
  });

  final AppController controller;
  final bool zh;

  @override
  State<DriveHistoryDialog> createState() => _DriveHistoryDialogState();
}

class _DriveHistoryDialogState extends State<DriveHistoryDialog> {
  AppController get controller => widget.controller;
  bool get zh => widget.zh;
  late final GoogleDriveConfig _drive;
  late Future<List<DriveHistoryEntry>> _history;
  String? _restoring;
  bool _restoreFailed = false;

  @override
  void initState() {
    super.initState();
    _drive = controller.drive;
    _history = controller.listDriveHistory();
  }

  bool get _sameDrive =>
      controller.drive.isConnected &&
      _drive.clientId == controller.drive.clientId &&
      _drive.accountEmail == controller.drive.accountEmail &&
      _drive.rootFolderId == controller.drive.rootFolderId &&
      _drive.deviceId == controller.drive.deviceId;

  bool get _canRestore =>
      _sameDrive &&
      controller.drive.syncConfig &&
      !controller.isSyncingDrive &&
      !controller.isMigratingDrive &&
      !controller.isConnectingDrive &&
      !controller.isGeneratingStory &&
      _restoring == null;

  String _date(DriveHistoryEntry entry) =>
      DateTime.fromMillisecondsSinceEpoch(entry.timestampMs)
          .toString()
          .substring(0, 19);

  String _stage(DriveHistoryEntry entry) =>
      entry.beforeSync ? (zh ? '同步前' : 'Before sync') : (zh ? '已同步' : 'Synced');

  String _counts(DriveHistoryEntry entry) => zh
      ? '词块 ${entry.snippets} · 分类 ${entry.categories} · 预设 ${entry.presets} · 故事 ${entry.stories}'
      : '${entry.snippets} snippets · ${entry.categories} categories · ${entry.presets} presets · ${entry.stories} stories';

  Future<void> _restore(DriveHistoryEntry entry) async {
    if (!_canRestore) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(16),
        constraints: const BoxConstraints(maxWidth: 480),
        title: Text(zh ? '恢复此版本到本地？' : 'Restore this version locally?'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_date(entry)} · ${_stage(entry)}',
              style: Theme.of(ctx).textTheme.titleMedium,
            ),
            Text(_counts(entry), style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 14),
            Text(
              zh ? '应用会先在本机保存当前配置的副本，再用此版本替换词库、预设、故事和画廊分类。原图和用量统计不受影响。' : 'The app will save a local copy of your current settings, then replace your library, presets, stories, and gallery collections. Original images and usage statistics stay unchanged.',
            ),
            const SizedBox(height: 10),
            Text(
              zh ? '恢复后将暂停自动同步，冲突处理改为「每次询问」。检查无误后，点击「立即同步 Drive」即可发布为新版本。' : 'Auto-sync will pause and conflicts will be set to Ask each time. Review the restored data, then choose Sync Now to publish a new version.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (_, _) => FilledButton(
              onPressed: _canRestore ? () => Navigator.pop(ctx, true) : null,
              child: Text(zh ? '确认恢复' : 'Confirm restore'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || !_canRestore) return;
    setState(() {
      _restoring = entry.id;
      _restoreFailed = false;
    });
    try {
      await controller.restoreDriveHistory(entry);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _restoring = null;
        _restoreFailed = true;
      });
    }
  }

  Widget _entry(DriveHistoryEntry entry) {
    final theme = Theme.of(context);
    final color = entry.beforeSync
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.primary;
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            Text(
              _date(entry),
              style: StudioFonts.monoStyle(
                size: 13,
                weight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            Text(
              _stage(entry),
              style: theme.textTheme.labelLarge?.copyWith(color: color),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(_counts(entry), style: theme.textTheme.bodySmall),
      ],
    );
    final action = OutlinedButton.icon(
      key: ValueKey(entry.id),
      onPressed: _canRestore ? () => _restore(entry) : null,
      icon: _restoring == entry.id
          ? const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.restore_rounded, size: 16),
      label: Text(zh ? '恢复到本地' : 'Restore locally'),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (_, constraints) => constraints.maxWidth < 450
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [summary, const SizedBox(height: 8), action],
              )
            : Row(
                children: [
                  Expanded(child: summary),
                  const SizedBox(width: 12),
                  action,
                ],
              ),
      ),
    );
  }

  Widget _body() {
    if (!_sameDrive) {
      return Text(
        zh
            ? 'Drive 连接已变更，请重新打开同步历史。'
            : 'Drive connection changed. Reopen sync history.',
      );
    }
    return FutureBuilder<List<DriveHistoryEntry>>(
      future: _history,
      builder: (_, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(zh ? '无法读取本机同步历史' : 'Could not load local sync history'),
              TextButton.icon(
                onPressed: () => setState(() {
                  _history = controller.listDriveHistory();
                }),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(zh ? '重试' : 'Retry'),
              ),
            ],
          );
        }
        final entries = snapshot.requireData;
        if (entries.isEmpty) {
          return Text(
            zh ? '此设备暂无同步历史。同步配置后可在这里查看最近的版本。' : 'No history on this device yet. Sync your settings to start saving versions.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              !controller.drive.syncConfig
                  ? (zh
                        ? '启用词库与预设同步后，才可恢复本机版本。'
                        : 'Enable library and preset sync to restore a local version.')
                  : (zh
                        ? '仅显示此设备最近保存的版本，最新的排在最前面。'
                        : 'Recent versions saved on this device, newest first.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_restoreFailed)
              Text(
                zh ? '恢复失败。请检查本机版本文件或重试。' : 'Restore failed. Check the local version file or try again.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 8),
            const Divider(),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: entries.length,
                itemBuilder: (_, index) => _entry(entries[index]),
                separatorBuilder: (_, _) => const Divider(),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _restoring == null,
    child: AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      constraints: const BoxConstraints(maxWidth: 660),
      title: Text(zh ? '同步历史' : 'Sync history'),
      contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      content: SizedBox(
        width: 620,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.min(
              480.0,
              MediaQuery.sizeOf(context).height * 0.62,
            ),
          ),
          child: ListenableBuilder(
            listenable: controller,
            builder: (_, _) => _body(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _restoring == null ? () => Navigator.pop(context) : null,
          child: Text(zh ? '关闭' : 'Close'),
        ),
      ],
    ),
  );
}
