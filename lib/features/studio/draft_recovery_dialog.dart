import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';

Future<void> askToRestoreStudioDraft(
  BuildContext context,
  AppController c,
) async {
  final draft = c.pendingStudioDraft;
  if (draft == null) return;
  final t = c.strings.t;
  final saved = draft.savedAt.toLocal().toString().substring(0, 16);
  // No prompt or character text is exposed until recovery is confirmed.
  final restore = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: AlertDialog(
        scrollable: true,
        title: Text(t('恢复上次的生图草稿？', 'Restore the last image draft?')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t(
                '上次会话留下了本地草稿，暂存于 $saved。',
                'A local draft from the last session was saved at $saved.',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              t(
                '恢复提示词、积木、角色和参数。放弃会删除这份暂存，保留本次启动的默认设置。',
                'Restore your prompts, blocks, characters and parameters. Discard deletes the checkpoint and keeps your startup defaults.',
              ),
            ),
            if (draft.hadImages) ...[
              const SizedBox(height: 8),
              Text(
                t(
                  '底图与参考图需重新选择。',
                  'Please reattach the base and reference images.',
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('放弃草稿', 'Discard draft')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('恢复草稿', 'Restore draft')),
          ),
        ],
      ),
    ),
  );
  if (restore != null && context.mounted) {
    await c.resolveStudioDraft(restore: restore);
  }
}
