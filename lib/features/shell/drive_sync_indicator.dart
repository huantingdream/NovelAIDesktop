import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_update_tasks.dart';

/// The title bar shows one short status. The expanded view keeps all concurrent
/// transfers visible without exposing file names or raw provider messages.
class DriveSyncIndicator extends StatelessWidget {
  const DriveSyncIndicator({
    super.key,
    required this.controller,
    required this.maxWidth,
    this.mobile = false,
  });

  final AppController controller;
  final double maxWidth;
  final bool mobile;
  static const mobileIconSize = 44.0;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final compact =
        maxWidth < 150 ||
        maxWidth < 40 + 10 * MediaQuery.textScalerOf(context).scale(11);
    return ValueListenableBuilder<DriveTaskProgress>(
      valueListenable: c.driveTaskProgress,
      builder: (context, _, _) {
        final tasks = AppTaskProgress.driveTasks(c);
        final task = tasks.firstOrNull;
        final status = _status(c);
        final fraction = task?.fraction;
        final suffix = [
          if (fraction != null)
            '${task?.id == 'drive' ? '≈' : ''}${(fraction * 100).round()}%',
          if (tasks.length > 1) '+${tasks.length - 1}',
        ].join('  ');
        final palette = StudioPalette.of(context);
        final scheme = Theme.of(context).colorScheme;
        final warning = task == null && c.driveSyncIssue != null;
        final color = warning
            ? scheme.error
            : task != null
            ? scheme.primary
            : palette.mutedText;
        final hint = [
          'Google Drive',
          if (tasks.isEmpty) status.label,
          for (final item in tasks)
            [
              item.label,
              if (item.detail?.isNotEmpty == true) item.detail!,
            ].join(' · '),
        ].join('\n');
        return Tooltip(
          message: hint,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: TextButton(
              key: const ValueKey('drive-status-button'),
              style: TextButton.styleFrom(
                foregroundColor: color,
                minimumSize: mobile
                    ? const Size.square(mobileIconSize)
                    : const Size(30, 28),
                padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 8),
                visualDensity: VisualDensity.standard,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => _showDriveStatus(context, c),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (fraction != null && fraction > 0 && compact)
                    SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        value: fraction,
                        strokeWidth: 2,
                        backgroundColor: palette.hairline,
                      ),
                    )
                  else
                    Icon(
                      task != null ? Icons.sync_rounded : status.icon,
                      size: mobile ? 18 : 16,
                    ),
                  if (!compact) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        task?.label ?? status.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                    if (suffix.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(suffix, style: const TextStyle(fontSize: 11)),
                    ],
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

({IconData icon, String label}) _status(AppController c) {
  final t = c.strings.t;
  final drive = c.drive;
  if (!drive.isConnected) {
    return (
      icon: Icons.cloud_off_outlined,
      label: drive.hasGrant
          ? t('待选择 Drive 目录', 'Select Drive folder')
          : t('Drive 未连接', 'Drive not connected'),
    );
  }
  final issue = c.driveSyncIssue;
  if (issue != null) {
    return (
      icon: Icons.warning_amber_rounded,
      label: switch (issue) {
        DriveSyncIssue.conflict => t('同步冲突待处理', 'Sync conflicts'),
        DriveSyncIssue.retry => t('需要重新同步', 'Sync again'),
        DriveSyncIssue.failed => t('同步失败', 'Sync failed'),
        DriveSyncIssue.missingImages => t('部分插图未同步', 'Some images unavailable'),
        DriveSyncIssue.history => t('同步历史未完整保存', 'Incomplete sync history'),
      },
    );
  }
  if (!drive.syncConfig && !drive.syncStats) {
    return drive.uploadImages
        ? (
            icon: Icons.cloud_upload_outlined,
            label: t('仅直传图片', 'Image uploads only'),
          )
        : (icon: Icons.sync_disabled_rounded, label: t('同步未开启', 'Sync off'));
  }
  final last = _lastSync(c);
  return (
    icon: !drive.autoSync
        ? Icons.sync_disabled_rounded
        : last == null
        ? Icons.cloud_outlined
        : Icons.cloud_done_outlined,
    label: last == null
        ? (drive.autoSync
              ? t('尚未同步', 'Never synced')
              : t('手动同步', 'Manual sync'))
        : t(
            '上次同步 ${last.substring(5, 16)}',
            'Last sync ${last.substring(5, 16)}',
          ),
  );
}

String? _lastSync(AppController c) {
  final ms = c.drive.lastSyncAtMs;
  return ms > 0
      ? DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 19)
      : null;
}

Future<void> _showDriveStatus(BuildContext context, AppController c) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final settings = await showDialog<bool>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: Listenable.merge([c, c.driveTaskProgress]),
      builder: (context, _) {
        final t = c.strings.t;
        final drive = c.drive;
        final tasks = AppTaskProgress.driveTasks(c);
        final last = _lastSync(c);
        final sync = drive.isConnected && (drive.syncConfig || drive.syncStats);
        final scopes = [
          if (drive.syncConfig) t('词库、预设与故事', 'Library, presets and stories'),
          if (drive.syncStats) t('用量统计', 'Usage'),
          if (drive.uploadImages) t('图片直传', 'Image uploads'),
        ];
        return AlertDialog(
          scrollable: true,
          title: Text(t('Google Drive 同步状态', 'Google Drive sync')),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!sync || c.driveSyncIssue != null)
                  Text(
                    _status(c).label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                if (sync) ...[
                  Text(
                    drive.autoSync
                        ? t('每 5 分钟自动同步', 'Auto-sync every 5 minutes')
                        : t('手动同步', 'Manual sync'),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    last == null
                        ? t('尚未同步', 'Never synced')
                        : t('上次同步 $last', 'Last sync $last'),
                  ),
                ],
                if (drive.isConnected && scopes.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    scopes.join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                for (final task in tasks) task.build(context),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('关闭', 'Close')),
            ),
            FilledButton.tonal(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('同步设置', 'Drive settings')),
            ),
          ],
        );
      },
    ),
  );
  if (settings == true && context.mounted) c.openSettingsTab(1);
}
