import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_update_tasks.dart';
import '../settings/drive_sync_action.dart';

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
    final sync =
        c.drive.isConnected && (c.drive.syncConfig || c.drive.syncStats);
    final direct = sync && !mobile && maxWidth >= 76;
    final labelWidth = maxWidth - (direct ? 34 : 0);
    final compact =
        labelWidth < 150 ||
        labelWidth < 40 + 10 * MediaQuery.textScalerOf(context).scale(11);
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
        final statusButton = Tooltip(
          message: hint,
          child: TextButton(
            key: const ValueKey('drive-status-details'),
            style: TextButton.styleFrom(
              foregroundColor: color,
              minimumSize: mobile
                  ? const Size.square(mobileIconSize)
                  : const Size(30, 28),
              padding: EdgeInsets.symmetric(
                horizontal: direct && compact ? 11 : 8,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => _showDriveStatus(context, c),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (fraction != null && fraction > 0 && (compact || direct))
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
        );
        return ConstrainedBox(
          key: const ValueKey('drive-status-button'),
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: !direct
              ? statusButton
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.elevatedBg,
                    border: Border.all(color: palette.hairline),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: statusButton),
                      Container(width: 1, height: 14, color: palette.hairline),
                      IconButton(
                        key: const ValueKey('drive-quick-sync'),
                        tooltip: c.isSyncingDrive
                            ? c.strings.t('同步中…', 'Syncing…')
                            : c.strings.t('立即同步 Drive', 'Sync Drive now'),
                        onPressed: canSyncDrive(c)
                            ? () => syncDriveNow(context, c)
                            : null,
                        style: IconButton.styleFrom(
                          foregroundColor: scheme.primary,
                          minimumSize: const Size(32, 28),
                          visualDensity: VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(7),
                          ),
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(Icons.sync_rounded, size: 17),
                      ),
                    ],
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
    icon: last == null ? Icons.cloud_outlined : Icons.cloud_done_outlined,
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

enum _DriveAction { settings, sync }

Future<void> _showDriveStatus(BuildContext context, AppController c) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final action = await showDialog<_DriveAction>(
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
        final palette = StudioPalette.of(context);
        final theme = Theme.of(context);
        final accent = c.driveSyncIssue == null
            ? theme.colorScheme.primary
            : theme.colorScheme.error;
        final narrow =
            MediaQuery.sizeOf(context).width < 410 ||
            MediaQuery.textScalerOf(context).scale(14) > 17;
        final actionSize = Size(48, DesktopPlatform.isMobile ? 44 : 32);
        final secondary = TextButton.styleFrom(
          visualDensity: VisualDensity.standard,
          minimumSize: actionSize,
        );
        return AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 16, 0),
          contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          actionsPadding: const EdgeInsets.fromLTRB(14, 6, 18, 16),
          title: Row(
            children: [
              Icon(
                Icons.cloud_outlined,
                color: theme.colorScheme.primary,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  t('Google Drive 同步状态', 'Google Drive sync'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (narrow)
                IconButton(
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(44),
                    visualDensity: VisualDensity.standard,
                  ),
                  tooltip: t('关闭', 'Close'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
            ],
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.inputBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(_status(c).icon, size: 18, color: accent),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                !sync || c.driveSyncIssue != null
                                    ? _status(c).label
                                    : drive.autoSync
                                    ? t(
                                        '每 5 分钟自动同步',
                                        'Auto-sync every 5 minutes',
                                      )
                                    : t('手动同步', 'Manual sync'),
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                        if (sync) ...[
                          const SizedBox(height: 8),
                          Text(
                            last == null
                                ? t('尚未同步', 'Never synced')
                                : t('上次同步 $last', 'Last sync $last'),
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                        if (drive.isConnected && scopes.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            scopes.join(' · '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.mutedText,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                for (final task in tasks) task.build(context),
              ],
            ),
          ),
          actions: [
            if (!narrow)
              TextButton(
                style: secondary,
                onPressed: () => Navigator.pop(context),
                child: Text(t('关闭', 'Close')),
              ),
            TextButton(
              style: secondary,
              onPressed: () => Navigator.pop(context, _DriveAction.settings),
              child: Text(t('同步设置', 'Drive settings')),
            ),
            if (sync)
              FilledButton.icon(
                key: const ValueKey('drive-sync-now'),
                style: FilledButton.styleFrom(
                  minimumSize: actionSize,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  visualDensity: VisualDensity.standard,
                ),
                onPressed: canSyncDrive(c)
                    ? () => Navigator.pop(context, _DriveAction.sync)
                    : null,
                icon: const Icon(Icons.sync_rounded, size: 17),
                label: Text(
                  c.isSyncingDrive
                      ? t('同步中…', 'Syncing…')
                      : t('立即同步', 'Sync now'),
                ),
              ),
          ],
        );
      },
    ),
  );
  if (!context.mounted) return;
  if (action == _DriveAction.settings) c.openSettingsTab(1);
  if (action == _DriveAction.sync) await syncDriveNow(context, c);
}
