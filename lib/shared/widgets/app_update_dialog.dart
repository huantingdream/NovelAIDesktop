import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/constants/app_constants.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/window_chrome.dart';

class _UpdateDialogProgress {
  const _UpdateDialogProgress({
    this.downloading = false,
    this.received = 0,
    this.total = 0,
    this.verifying = false,
    this.needsInstallPermission = false,
    this.downloadedFile,
  });

  final bool downloading;
  final int received;
  final int total;
  final bool verifying;
  final bool needsInstallPermission;
  final File? downloadedFile;

  double? get fraction => total > 0 ? (received / total).clamp(0.0, 1.0) : null;
}

abstract final class AppUpdateDialog {
  static Future<void>? _inFlight;
  static bool _manual = false;

  static Future<void> check(
    BuildContext context,
    AppController controller, {
    bool automatic = false,
  }) {
    final isDesktopInstall =
        DesktopPlatform.isWindows || DesktopPlatform.isMacOS;
    final canInstall = isDesktopInstall || DesktopPlatform.isAndroid;
    // Skip unsolicited automatic startup checks on mobile (cellular / battery).
    if (automatic && !isDesktopInstall) return Future.value();
    // A user tapping during the startup check should see its final result too.
    if (!automatic) _manual = true;
    return _inFlight ??= _run(context, controller, canInstall).whenComplete(() {
      _inFlight = null;
      _manual = false;
    });
  }

  static Future<void> _run(
    BuildContext context,
    AppController controller,
    bool canInstall,
  ) async {
    final zh = controller.strings.zh;
    void message(String text, {String? link}) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(text),
          persist: false,
          action: link != null
              ? SnackBarAction(
                  label: zh ? '查看版本' : 'Releases',
                  textColor: Theme.of(context)
                      .snackBarTheme
                      .contentTextStyle
                      ?.color,
                  onPressed: () => PlatformOpener.openUrl(link),
                )
              : null,
        ),
      );
    }

    void upToDate() {
      if (!_manual) return;
      message(
        zh
            ? '已是最新正式版 · v${AppConstants.appVersion}'
            : 'You have the latest stable release · v${AppConstants.appVersion}',
      );
    }

    final client = http.Client();
    var offered = false;
    try {
      if (!canInstall) {
        final version = await AppUpdate.checkVersion(client: client);
        if (version == null) {
          upToDate();
        } else {
          message(
            zh ? '发现新版本 v$version' : 'Update available · v$version',
            link: '${AppUpdate.releases}/tag/v$version',
          );
        }
        return;
      }

      final isAndroid = DesktopPlatform.isAndroid;
      final checkRes = await AppUpdate.checkWithFallback(
        client: client,
        macOS: DesktopPlatform.isMacOS,
        android: isAndroid,
      );
      if (!context.mounted) return;
      if (checkRes.version == null) {
        upToDate();
        return;
      }
      final update = checkRes.update;
      if (update == null) {
        message(
          zh
              ? '发现新版本 v${checkRes.version}'
              : 'Update available · v${checkRes.version}',
          link: '${AppUpdate.releases}/tag/v${checkRes.version}',
        );
        return;
      }
      if (!_manual && ModalRoute.of(context)?.isCurrent != true) return;
      offered = true;
      final state = ValueNotifier(const _UpdateDialogProgress());
      try {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => ValueListenableBuilder<_UpdateDialogProgress>(
            valueListenable: state,
            builder: (ctx, progress, _) {
              final loading = progress.downloading;
              final totalMb = (update.size / 1048576).toStringAsFixed(1);
              final gotMb = (progress.received / 1048576).toStringAsFixed(1);
              final pct = progress.fraction != null
                  ? '${(progress.fraction! * 100).round()}%'
                  : '';

              String bodyText() {
                if (loading) {
                  if (progress.verifying) {
                    return zh
                        ? '下载完成，正在校验 SHA-256 签名…'
                        : 'Verifying SHA-256 checksum…';
                  }
                  return zh
                      ? '正在应用内下载安装包… $gotMb / $totalMb MB ($pct)'
                      : 'Downloading installer… $gotMb / $totalMb MB ($pct)';
                }
                if (progress.needsInstallPermission) {
                  return zh
                      ? 'APK 已下载并完成 SHA-256 校验！\n\n请在系统设置中开启「允许安装未知应用」，返回后点击「立即安装」即可直接安装，无需重新下载。'
                      : 'APK downloaded and SHA-256 verified.\n\nAllow "Install unknown apps" in Android Settings, then return and tap Install Now.';
                }
                if (isAndroid) {
                  return 'v${AppConstants.appVersion} → v${update.version}  ·  $totalMb MB\n\n'
                      '${zh ? "将直接在应用内下载正式签名 APK（校验 SHA-256），下载完成后自动调起系统安装界面，无需跳转浏览器。" : "Downloads and SHA-256 verifies the signed APK directly in-app, then opens the Android installer."}';
                }
                return 'v${AppConstants.appVersion} → v${update.version}  ·  $totalMb MB\n\n'
                    '${zh ? "请先保存工作。校验通过后应用会退出，" : "Save your work. After verification the app will close and "}'
                    '${AppUpdate.installedOnWindows ? (zh ? "自动安装并重启。" : "restart after installation.") : (zh ? "请按系统安装向导完成更新。" : "the installer will guide you through the update.")}';
              }

              return PopScope(
                canPop: !loading,
                child: AlertDialog(
                  title: Text(
                    zh
                        ? '发现新版本 v${update.version}'
                        : 'Update to v${update.version}',
                  ),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(bodyText()),
                      if (loading) ...[
                        const SizedBox(height: 14),
                        LinearProgressIndicator(
                          value: progress.verifying ? null : progress.fraction,
                        ),
                      ],
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: loading
                          ? null
                          : () => PlatformOpener.openUrl(
                              '${AppUpdate.releases}/tag/v${update.version}',
                            ),
                      child: Text(zh ? '版本说明' : 'Release notes'),
                    ),
                    TextButton(
                      onPressed: loading ? null : () => Navigator.pop(ctx),
                      child: Text(zh ? '稍后' : 'Later'),
                    ),
                    FilledButton(
                      onPressed: loading
                          ? null
                          : () async {
                              bool inUse() =>
                                  controller.isGenerating ||
                                  controller.isSyncingDrive ||
                                  controller.isSyncingCloudImages ||
                                  controller.isMigratingDrive ||
                                  controller.pendingDriveUploads > 0 ||
                                  controller.isConvertingAi ||
                                  controller.isConnectingDrive;
                              if (inUse()) {
                                message(
                                  zh ? '请等待当前任务完成后再更新' : 'Wait for active tasks to finish before updating.',
                                );
                                return;
                              }

                              var keepOpenForPermission = false;
                              try {
                                File file;
                                final cachedFile = progress.downloadedFile;
                                if (isAndroid &&
                                    cachedFile != null &&
                                    await update.verifyFile(cachedFile)) {
                                  file = cachedFile;
                                } else {
                                  state.value = _UpdateDialogProgress(
                                    downloading: true,
                                    received: 0,
                                    total: update.size,
                                  );
                                  var lastNotify = 0;
                                  file = await update.download(
                                    client,
                                    onProgress: (received, total) {
                                      final now =
                                          DateTime.now().millisecondsSinceEpoch;
                                      if (received == total ||
                                          now - lastNotify >= 120) {
                                        lastNotify = now;
                                        state.value = _UpdateDialogProgress(
                                          downloading: true,
                                          received: received,
                                          total: total,
                                          verifying: received >= total,
                                        );
                                      }
                                    },
                                  );
                                }
                                if (!ctx.mounted || inUse()) {
                                  throw StateError('Unavailable');
                                }

                                if (isAndroid) {
                                  final installRes = await update.launchAndroid(
                                    file,
                                  );
                                  if (installRes ==
                                      AndroidApkInstallResult.needsPermission) {
                                    keepOpenForPermission = true;
                                    if (ctx.mounted) {
                                      state.value = _UpdateDialogProgress(
                                        downloading: false,
                                        needsInstallPermission: true,
                                        downloadedFile: file,
                                      );
                                    }
                                    return;
                                  }
                                  if (installRes !=
                                      AndroidApkInstallResult.launched) {
                                    throw StateError('Android install failed');
                                  }
                                  message(
                                    zh
                                        ? '已调起系统安装器，请按提示完成更新'
                                        : 'Android installer opened',
                                  );
                                } else {
                                  await update.launch(file);
                                  await WindowChrome.close();
                                }
                              } catch (_) {
                                message(
                                  zh ? '无法完成更新，请前往 GitHub 下载正式版。' : 'Update failed. Download the installer from GitHub.',
                                  link: AppUpdate.releases,
                                );
                              } finally {
                                if (ctx.mounted && !keepOpenForPermission) {
                                  state.value = const _UpdateDialogProgress();
                                  Navigator.pop(ctx);
                                }
                              }
                            },
                      child: Text(
                        progress.needsInstallPermission
                            ? (zh ? '立即安装' : 'Install now')
                            : (zh ? '下载并安装' : 'Download & install'),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      } finally {
        state.dispose();
      }
    } catch (_) {
      if (_manual || offered) {
        message(
          zh
              ? '无法检查更新，请稍后重试。'
              : 'Could not check for updates. Try again later.',
          link: AppUpdate.releases,
        );
      }
    } finally {
      client.close();
    }
  }
}
