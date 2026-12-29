import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/drive_models.dart';
import '../../core/services/google_drive_service.dart';
import 'drive_conflict_dialog.dart';

bool canSyncDrive(AppController c) =>
    c.drive.isConnected &&
    (c.drive.syncConfig || c.drive.syncStats) &&
    !c.isSyncingDrive &&
    !c.isMigratingDrive &&
    !c.isConnectingDrive;

Future<Map<String, DriveConflictPolicy>?> reviewDriveConflicts(
  BuildContext context,
  AppController c,
  List<DriveConflict> details,
) async {
  if (!context.mounted) return null;
  return showDialog<Map<String, DriveConflictPolicy>>(
    context: context,
    builder: (_) => DriveConflictDialog(details: details, zh: c.strings.zh),
  );
}

/// The title bar and Settings use the same manual sync, including review.
/// Keep the dialog anchored to the navigator if a resize hides the button.
Future<void> syncDriveNow(BuildContext context, AppController c) async {
  if (!canSyncDrive(c)) return;
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  FocusManager.instance.primaryFocus?.unfocus();
  String message;
  try {
    final r = await c.syncGoogleDriveNow(
      resolveDetails: (details) => navigator.mounted
          ? reviewDriveConflicts(navigator.overlay!.context, c, details)
          : Future.value(null),
    );
    final t = c.strings.t;
    if (r.uploadedSnapshot) {
      message = c.driveStatusMessage ?? t('Drive 同步完成', 'Drive synced');
      unawaited(c.refreshCloudImages(silent: true));
    } else if (c.driveSyncIssue == DriveSyncIssue.retry) {
      message = t('数据发生变化，请重新同步。', 'Data changed. Please sync again.');
    } else {
      return;
    }
  } catch (e) {
    final detail = c.driveStatusMessage?.trim();
    if (detail != null && detail.isNotEmpty) {
      message = detail;
    } else if (e is GoogleDriveException && e.message.trim().isNotEmpty) {
      message = e.message.trim();
    } else {
      message = c.strings.t(
        '同步失败，请检查网络、Drive 授权和本机存档后重试。',
        'Sync failed. Check your connection, Drive access and local files, then retry.',
      );
    }
  }
  if (messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }
}
