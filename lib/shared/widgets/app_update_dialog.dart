import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/constants/app_constants.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/window_chrome.dart';

abstract final class AppUpdateDialog {
  static Future<void>? _inFlight;
  static bool _manual = false;

  static Future<void> check(
    BuildContext context,
    AppController controller, {
    bool automatic = false,
  }) {
    final canInstall = DesktopPlatform.isWindows || DesktopPlatform.isMacOS;
    if (automatic && !canInstall) return Future.value();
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
      final update = await AppUpdate.check(
        client: client,
        macOS: DesktopPlatform.isMacOS,
      );
      if (!context.mounted) return;
      if (update == null) {
        upToDate();
        return;
      }
      if (!_manual && ModalRoute.of(context)?.isCurrent != true) return;
      offered = true;
      final busy = ValueNotifier(false);
      try {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => ValueListenableBuilder<bool>(
            valueListenable: busy,
            builder: (ctx, loading, _) => PopScope(
              canPop: !loading,
              child: AlertDialog(
                title: Text(
                  zh
                      ? '发现新版本 v${update.version}'
                      : 'Update to v${update.version}',
                ),
                content: Text(
                  loading
                      ? (zh
                            ? '正在下载安装包并校验 SHA-256…'
                            : 'Downloading and verifying SHA-256…')
                      : 'v${AppConstants.appVersion} → v${update.version}  ·  ${(update.size / 1048576).toStringAsFixed(1)} MB\n\n'
                            '${zh ? "请先保存工作。校验通过后应用会退出，" : "Save your work. After verification the app will close and "}'
                            '${AppUpdate.installedOnWindows ? (zh ? "自动安装并重启。" : "restart after installation.") : (zh ? "请按系统安装向导完成更新。" : "the installer will guide you through the update.")}',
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
                            busy.value = true;
                            try {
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
                              final file = await update.download(client);
                              if (!ctx.mounted || inUse()) {
                                throw StateError('Unavailable');
                              }
                              await update.launch(file);
                              await WindowChrome.close();
                            } catch (_) {
                              message(
                                zh ? '无法完成更新，请前往 GitHub 下载正式版。' : 'Update failed. Download the installer from GitHub.',
                                link: AppUpdate.releases,
                              );
                            } finally {
                              if (ctx.mounted) {
                                busy.value = false;
                                Navigator.pop(ctx);
                              }
                            }
                          },
                    child: Text(zh ? '下载并安装' : 'Download & install'),
                  ),
                ],
              ),
            ),
          ),
        );
      } finally {
        busy.dispose();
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
