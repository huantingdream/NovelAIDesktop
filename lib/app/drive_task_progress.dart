part of 'app_controller.dart';

/// Only the outcome of configuration and statistics sync. Never contains
/// provider errors, account details, paths or the contents of a conflict.
enum DriveSyncIssue { conflict, retry, failed, missingImages, history }

enum DriveSyncPhase {
  idle,
  reading,
  merging,
  reviewing,
  rechecking,
  backingUp,
  pictures,
  writing,
  saving,
  restoring,
}

/// A transient snapshot. Story sync, gallery downloads and generated PNG
/// uploads can overlap. Counts describe work, not bytes or successful transfers.
class DriveTaskProgress {
  const DriveTaskProgress({
    this.syncPhase = DriveSyncPhase.idle,
    this.storyProcessed = 0,
    this.storyTotal = 0,
    this.galleryChecked = 0,
    this.galleryTotal = 0,
    this.galleryDownloaded = 0,
    this.uploadTotal = 0,
    this.uploadPending = 0,
  });

  final DriveSyncPhase syncPhase;
  final int storyProcessed, storyTotal;
  final int galleryChecked, galleryTotal, galleryDownloaded;
  final int uploadTotal, uploadPending;
}

extension _DriveProgress on AppController {
  void _recordDriveSyncIssue(
    DriveSyncIssue? issue, {
    bool? config,
    bool? stats,
  }) {
    _driveConfigIssue = (config ?? _drive.syncConfig) ? issue : null;
    _driveStatsIssue = (stats ?? _drive.syncStats) ? issue : null;
  }

  // A disconnected account can reconnect with the same folder and device IDs
  // before a pending request settles. Reject its late result in that case too.
  void _invalidateDriveSyncStatus({GoogleDriveConfig? remaining}) {
    _driveSyncEpoch++;
    if (remaining?.syncConfig != true) _driveConfigIssue = null;
    if (remaining?.syncStats != true) _driveStatsIssue = null;
  }

  /// Read the latest snapshot on every update, including after awaits, so
  /// completing one operation cannot roll back another operation's counters.
  void _reportDriveProgress({
    DriveSyncPhase? phase,
    int? storyProcessed,
    int? storyTotal,
    int? galleryChecked,
    int? galleryTotal,
    int? galleryDownloaded,
    bool uploadStarted = false,
  }) {
    if (_disposed) return;
    if (!_isSyncingDrive &&
        !_isSyncingCloudImages &&
        _pendingDriveUploads == 0) {
      _driveTaskProgress.value = const DriveTaskProgress();
      return;
    }
    final current = _driveTaskProgress.value;
    final sync = _isSyncingDrive
        ? phase ?? current.syncPhase
        : DriveSyncPhase.idle;
    final pictures = sync == DriveSyncPhase.pictures;
    _driveTaskProgress.value = DriveTaskProgress(
      syncPhase: sync,
      storyProcessed: pictures ? storyProcessed ?? current.storyProcessed : 0,
      storyTotal: pictures ? storyTotal ?? current.storyTotal : 0,
      galleryChecked: _isSyncingCloudImages
          ? galleryChecked ?? current.galleryChecked
          : 0,
      galleryTotal: _isSyncingCloudImages
          ? galleryTotal ?? current.galleryTotal
          : 0,
      galleryDownloaded: _isSyncingCloudImages
          ? galleryDownloaded ?? current.galleryDownloaded
          : 0,
      uploadTotal: _pendingDriveUploads == 0
          ? 0
          : current.uploadTotal + (uploadStarted ? 1 : 0),
      uploadPending: _pendingDriveUploads,
    );
  }
}
