import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/constants/app_constants.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/sidestore.dart';
import 'app_update_tasks.dart';

class SideStoreDialog extends StatefulWidget {
  const SideStoreDialog._(this.controller, this.update);
  final AppController controller;
  final AppUpdate? update;

  static Future<void> show(
    BuildContext context,
    AppController controller, {
    AppUpdate? update,
  }) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => SideStoreDialog._(controller, update),
  );

  @override
  State<SideStoreDialog> createState() => _SideStoreDialogState();
}

class _SideStoreDialogState extends State<SideStoreDialog> {
  bool _busy = false;
  String? _message;

  Future<void> _open({bool manual = false}) async {
    final c = widget.controller;
    if (_busy || AppTaskProgress.active(c).isNotEmpty) return;
    final t = c.strings.t;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final saved = await c.saveNow();
      if (!mounted) return;
      await c.flushStudioDraft();
      if (!mounted) return;
      if (!saved || c.draftRecoveryEnabled && c.draftRecoveryFailed) {
        _message = t(
          '本地保存失败。请先保存或导出备份，再重试。',
          'Could not save locally. Save your work or export a backup first.',
        );
        return;
      }
      // A Drive sync may have started while saving. Never launch an
      // installer automatically after a background task finishes.
      if (AppTaskProgress.active(c).isNotEmpty) return;
      final result = await SideStore.open(
        update: widget.update,
        manual: manual,
      );
      if (!mounted) return;
      if (result == SideStoreResult.opened) {
        Navigator.pop(context);
        return;
      }
      _message = result == SideStoreResult.unavailable
          ? t(
              '未检测到 SideStore。请先安装并配置 SideStore。',
              'SideStore was not found. Install and set up SideStore first.',
            )
          : t('无法打开链接，请稍后重试。', 'Could not open the link. Please try again.');
    } catch (_) {
      _message = t('未能完成操作，请稍后重试。', 'Could not continue. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copySource() async {
    final t = widget.controller.strings.t;
    String message;
    try {
      await Clipboard.setData(const ClipboardData(text: SideStore.source));
      message = t('已复制源地址。', 'Source URL copied.');
    } on PlatformException {
      message = t('复制失败，请重试。', 'Could not copy the URL. Try again.');
    }
    if (mounted) setState(() => _message = message);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final update = widget.update;
    return ListenableBuilder(
      listenable: Listenable.merge([c, c.driveTaskProgress]),
      builder: (context, _) {
        final t = c.strings.t;
        final tasks = AppTaskProgress.active(c);
        final enabled = !_busy && tasks.isEmpty;
        return PopScope(
          canPop: !_busy,
          child: AlertDialog(
            insetPadding: const EdgeInsets.all(16),
            scrollable: true,
            title: Text(
              update == null
                  ? t('添加 SideStore 源', 'Add SideStore source')
                  : t(
                      '发现新版本 v${update.version}',
                      'Update to v${update.version}',
                    ),
            ),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                if (update == null)
                  Text(
                    t(
                      '在 SideStore 中添加 NovelAI Studio 官方源，之后可在其中查看和安装新版本。续签不会自动升级应用。',
                      'Add the official NovelAI Studio source to check for and install releases in SideStore. Refreshing a signature does not update the app.',
                    ),
                  )
                else ...[
                  Text(
                    'v${AppConstants.appVersion} → v${update.version} · ${(update.size / 1048576).toStringAsFixed(1)} MB',
                  ),
                  Text(
                    t(
                      '请先另存未保存的图片。SideStore 将下载并签名 IPA，请使用原 Apple ID 和相同的应用标识覆盖安装，保留旧版及其数据。',
                      'Save any unsaved images first. SideStore downloads and signs the IPA. Use the same Apple ID and app identifier to update in place. Do not uninstall the app.',
                    ),
                  ),
                ],
                if (tasks.isNotEmpty) ...[
                  Text(t('请等待以下任务完成', 'Wait for these tasks to finish')),
                  for (final task in tasks) task.build(context),
                ],
                if (_message != null)
                  Semantics(liveRegion: true, child: Text(_message!)),
                FilledButton(
                  onPressed: enabled ? _open : null,
                  child: Text(
                    _busy
                        ? t('正在准备…', 'Preparing…')
                        : update == null
                        ? t('在 SideStore 中添加', 'Add in SideStore')
                        : t('用 SideStore 更新', 'Update with SideStore'),
                  ),
                ),
                if (update != null)
                  OutlinedButton(
                    onPressed: enabled ? () => _open(manual: true) : null,
                    child: Text(t('手动下载 IPA', 'Download IPA manually')),
                  )
                else
                  OutlinedButton(
                    onPressed: _busy ? null : _copySource,
                    child: Text(t('复制源地址', 'Copy source URL')),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: Text(t('关闭', 'Close')),
              ),
            ],
          ),
        );
      },
    );
  }
}
