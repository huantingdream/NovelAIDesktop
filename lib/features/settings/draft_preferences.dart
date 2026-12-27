import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../shared/widgets/studio_controls.dart';

class DraftPreferences extends StatelessWidget {
  const DraftPreferences({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final t = controller.strings.t;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StudioSwitchRow(
          label: t(
            '意外退出后恢复生图草稿',
            'Recover the image draft after an unexpected exit',
          ),
          subtitle: t(
            '仅在本机暂存提示词、积木、角色和参数，下次启动时先询问。图片需重新选择。正常退出或关闭此项时清除暂存。',
            'Keep prompts, blocks, characters and settings locally. Ask before restoring at startup. Reattach images manually. A normal exit or turning this off clears the checkpoint.',
          ),
          value: controller.draftRecoveryEnabled,
          onChanged: controller.setDraftRecoveryEnabled,
        ),
        if (controller.draftRecoveryFailed)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              t(
                '无法读写暂存文件，请检查可用空间和权限。',
                'Cannot access the draft file. Check free space and permissions.',
              ),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}
