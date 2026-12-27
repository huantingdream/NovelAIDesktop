import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/services/novelai_api.dart';

/// Confirm the whole operation once, before the first image or paid encoding.
Future<bool> confirmGenerationCost(
  BuildContext context,
  AppController app, {
  ImageEditRequest? edit,
}) async {
  final options = app.workflow;
  if (!options.confirmCost) return true;
  final estimate = app.estimateRequestCost(edit);
  if (!options.confirm(estimate)) return true;
  final t = app.strings.t;
  final count = edit == null ? app.config.nSamples : 1;
  final approved = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(t('确认本次费用', 'Confirm estimated cost')),
      content: Text(
        estimate == null
            ? t(
                '暂时无法确定费用。继续处理可能会扣除 Anlas。',
                'The cost is currently unknown. Continuing may spend Anlas.',
              )
            : t(
                '本次预计消耗 $estimate Anlas，超过设置的 ${options.threshold} Anlas。实际费用以服务端结算为准。',
                'This request is estimated at $estimate Anlas, above your ${options.threshold} Anlas threshold. The service determines the final cost.',
              ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(dialog, false),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(
            edit != null
                ? t('继续处理', 'Apply')
                : t('生成 $count 张', 'Generate $count'),
          ),
        ),
      ],
    ),
  );
  if (!context.mounted ||
      approved != true ||
      app.isGenerating ||
      !app.isLoggedIn) {
    return false;
  }
  final latest = app.estimateRequestCost(edit);
  if (estimate != null && (latest == null || latest > estimate)) {
    return confirmGenerationCost(context, app, edit: edit);
  }
  return true;
}
