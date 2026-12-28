import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/workflow_preferences.dart';
import '../../shared/widgets/studio_controls.dart';

Future<void> showClearPromptsDialog(
  BuildContext context,
  AppController c,
) async {
  final t = c.strings.t;
  final draft = c.config;
  final selected = {...c.localPreferences.promptClearTargets};
  final count = draft.characters.length;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) {
        Widget option(PromptClearTarget target, String title, String detail) {
          final paused =
              target == PromptClearTarget.negative && draft.isV5Medium;
          return CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(title),
            subtitle: Text(
              paused
                  ? t(
                      'V5 Medium 暂停使用负面词，原有内容会保留。',
                      'Negative prompts are paused on V5 Medium. Your text is kept.',
                    )
                  : c.hasClearablePrompt(target)
                  ? detail
                  : t('已为空', 'Already empty'),
            ),
            value: !paused && selected.contains(target),
            onChanged: paused
                ? null
                : (checked) => update(() {
                    if (checked == true) {
                      selected.add(target);
                    } else {
                      selected.remove(target);
                    }
                  }),
          );
        }

        return AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          title: Text(t('清空提示词', 'Clear prompts')),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t(
                    '勾选要清空的内容，下次会沿用本次选择。',
                    'Select what to clear. Your choices will be remembered.',
                  ),
                ),
                const SizedBox(height: 8),
                option(
                  PromptClearTarget.positive,
                  t('正向提示词', 'Positive prompt'),
                  t(
                    '同时清空正向积木，包括已静音的积木。',
                    'Includes all positive blocks, even muted ones.',
                  ),
                ),
                option(
                  PromptClearTarget.negative,
                  t('负面词', 'Negative prompt'),
                  t('保留自动负面预设。', 'Keeps the undesired content preset.'),
                ),
                option(
                  PromptClearTarget.characters,
                  t('角色', 'Characters'),
                  t(
                    '移除全部 $count 张角色卡及其正负面词、积木和站位。',
                    'Removes all character cards ($count), their prompts, blocks and positions.',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: selected.any(c.hasClearablePrompt)
                  ? () => Navigator.pop(dialog, true)
                  : null,
              child: Text(t('确认清空', 'Clear selected')),
            ),
          ],
        );
      },
    ),
  );
  if (!context.mounted || confirmed != true) return;
  if (!identical(c.config, draft)) {
    showStudioFeedback(
      context,
      t('草稿已变更，请重新确认。', 'Draft changed. Please confirm again.'),
    );
    return;
  }
  c.clearStudioPrompts(selected);
  showStudioFeedback(
    context,
    t('已清空所选内容，可在顶栏撤回。', 'Cleared. Use Undo in the top bar to restore.'),
  );
}
