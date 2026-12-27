import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/theme/app_theme.dart';

/// Keep the install guard and its explanations in sync. Only task categories
/// and counts belong here, never filenames, private book titles or Drive paths.
class AppTaskProgress {
  const AppTaskProgress(this.id, this.label, {this.fraction, this.detail});
  final String id, label;
  final double? fraction;
  final String? detail;

  static List<AppTaskProgress> driveTasks(AppController c) {
    final t = c.strings.t;
    final p = c.driveTaskProgress.value;
    final pending = c.pendingDriveUploads;
    return [
      if (c.isSyncingDrive) _drive(c, p),
      if (c.isSyncingCloudImages)
        AppTaskProgress(
          'gallery',
          t('下载云端画廊原图', 'Downloading Drive gallery images'),
          detail: p.galleryTotal > 0
              ? t(
                  '已检查 ${p.galleryChecked} / ${p.galleryTotal} 张，已下载 ${p.galleryDownloaded} 张',
                  'Checked ${p.galleryChecked} / ${p.galleryTotal} · Downloaded ${p.galleryDownloaded}',
                )
              : t('正在读取图片列表', 'Reading the image list'),
          fraction: _ratio(p.galleryChecked, p.galleryTotal),
        ),
      if (pending > 0)
        AppTaskProgress(
          'upload',
          t('上传生成图片到 Drive', 'Uploading generated images to Drive'),
          detail: p.uploadTotal >= pending
              ? t(
                  '已处理 ${p.uploadTotal - pending} / ${p.uploadTotal} 张',
                  'Processed ${p.uploadTotal - pending} / ${p.uploadTotal}',
                )
              : t('剩余 $pending 张', '$pending remaining'),
          fraction: p.uploadTotal >= pending
              ? _ratio(p.uploadTotal - pending, p.uploadTotal)
              : null,
        ),
      if (c.isMigratingDrive)
        AppTaskProgress(
          'migrate',
          t('迁移 Drive 旧版目录', 'Migrating legacy Drive folders'),
        ),
      if (c.isConnectingDrive)
        AppTaskProgress(
          'connect',
          t('连接 Google Drive', 'Connecting to Google Drive'),
        ),
    ];
  }

  static List<AppTaskProgress> active(AppController c) {
    final t = c.strings.t;
    final batch = c.batchProgressTotal;
    final current = c.batchProgressCurrent;
    return [
      ...driveTasks(c),
      if (c.isGenerating)
        AppTaskProgress(
          'image',
          t('生成或处理图片', 'Generating or editing images'),
          detail: batch > 1 && current > 0
              ? t(
                  '正在处理第 $current / $batch 张',
                  'Processing image $current / $batch',
                )
              : null,
          fraction: batch > 1 ? _ratio(current - 1, batch) : null,
        ),
      if (c.isGeneratingStory)
        AppTaskProgress('story', t('续写故事', 'Continuing the story')),
      if (c.isConvertingAi)
        AppTaskProgress('convert', t('AI 转换提示词', 'Converting prompts')),
    ];
  }

  static double? _ratio(int done, int total) =>
      total > 0 ? (done / total).clamp(0.0, 1.0) : null;

  static AppTaskProgress _drive(AppController c, DriveTaskProgress p) {
    final t = c.strings.t;
    final contents = [
      if (c.drive.syncConfig) t('词库、预设和故事', 'library, presets and stories'),
      if (c.drive.syncStats) t('用量统计', 'usage'),
    ].join(' · ');
    final pictureRatio = _ratio(p.storyProcessed, p.storyTotal);
    // The snapshot service has no byte totals. Reserve the largest share
    // for original image transfers and label stage-based estimates as such.
    final (step, estimate) = switch (p.syncPhase) {
      DriveSyncPhase.idle => (t('准备同步', 'Preparing sync'), null),
      DriveSyncPhase.reading => (t('读取云端快照', 'Reading Drive snapshots'), 0.08),
      DriveSyncPhase.merging => (
        t('合并本地与云端修改', 'Merging local and cloud edits'),
        0.22,
      ),
      DriveSyncPhase.reviewing => (
        t('等待确认同步冲突', 'Waiting for conflict review'),
        null,
      ),
      DriveSyncPhase.rechecking => (
        t('复核云端快照', 'Rechecking the Drive snapshot'),
        0.26,
      ),
      DriveSyncPhase.backingUp => (t('备份本机数据', 'Backing up local data'), 0.30),
      DriveSyncPhase.pictures => (
        t(
          '核对并同步封面、插图和立绘',
          'Checking and syncing covers, illustrations and portraits',
        ),
        0.35 + 0.45 * (pictureRatio ?? 0),
      ),
      DriveSyncPhase.writing => (
        t('写入云端快照', 'Writing the Drive snapshot'),
        0.84,
      ),
      DriveSyncPhase.saving => (
        t('保存本机数据与同步历史', 'Saving local data and sync history'),
        0.95,
      ),
      DriveSyncPhase.restoring => (
        t('恢复本机同步历史', 'Restoring a local sync snapshot'),
        null,
      ),
    };
    final detail = [
      if (p.syncPhase == DriveSyncPhase.pictures && p.storyTotal > 0)
        t(
          '已处理 ${p.storyProcessed} / ${p.storyTotal} 张',
          'Processed ${p.storyProcessed} / ${p.storyTotal}',
        )
      else if (contents.isNotEmpty && p.syncPhase != DriveSyncPhase.restoring)
        contents,
      if (estimate != null)
        t('约 ${(estimate * 100).round()}%', '~${(estimate * 100).round()}%'),
    ].join(' · ');
    return AppTaskProgress(
      'drive',
      'Drive · $step',
      detail: detail,
      fraction: estimate,
    );
  }

  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final palette = theme.extension<StudioPalette>();
    return Container(
      key: ValueKey('update-task-$id'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette?.elevatedBg ?? theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: palette?.hairline ?? theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: text.labelLarge),
          if (detail != null && detail!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(detail!, style: text.bodySmall),
          ],
          const SizedBox(height: 6),
          LinearProgressIndicator(
            semanticsLabel: label,
            value: fraction,
            minHeight: 4.5,
            backgroundColor:
                palette?.hairline ?? theme.colorScheme.outlineVariant,
            borderRadius: BorderRadius.circular(3),
          ),
        ],
      ),
    );
  }
}
