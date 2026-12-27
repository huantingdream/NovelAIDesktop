import 'package:material_ui/material_ui.dart';

import '../../core/services/platform_opener.dart';
import '../../shared/widgets/studio_controls.dart';

/// Always use the official origin. Browser sign-in is independent of the
/// desktop session, including when a custom generation endpoint is configured.
class OfficialAccountLinks extends StatelessWidget {
  const OfficialAccountLinks({
    super.key,
    required this.zh,
    required this.signedIn,
    this.onBillingVisit,
  });

  final bool zh;
  final bool signedIn;
  final ValueChanged<bool>? onBillingVisit;

  Future<void> _open(
    BuildContext context,
    String path, {
    bool changeLogin = false,
    bool billing = false,
  }) async {
    if (path == 'reset' || changeLogin) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(
            changeLogin
                ? (zh ? '修改前请先备份故事' : 'Back up your stories first')
                : (zh ? '前往官网重置密码？' : 'Open password reset on NovelAI?'),
          ),
          content: Text(
            changeLogin
                ? (zh
                      ? '修改邮箱或密码可能导致云端故事丢失。请先在官网导出备份，然后进入「用户设置 → 账号」，用原邮箱和密码验证身份并修改。'
                      : 'Changing your email or password may cause the loss of stored stories. Export backups on the website, then open User Settings → Account and verify your current email and password.')
                : (zh
                      ? '重置密码会永久失去对云端加密故事、预设和词块等内容的访问权限。如果还能登录，请先在官网导出备份。'
                      : 'Resetting your password permanently removes access to encrypted stories, presets, prompt chunks and other remote content. Export backups first if you can still sign in.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(zh ? '打开官网' : 'Open website'),
            ),
          ],
        ),
      );
      if (proceed != true || !context.mounted) return;
    }
    if (billing) onBillingVisit?.call(true);
    try {
      if (await PlatformOpener.openUrl('https://novelai.net/$path')) return;
    } catch (_) {
      // Keep OS errors and potentially identifying paths out of the UI.
    }
    if (billing) onBillingVisit?.call(false);
    if (context.mounted) {
      showStudioFeedback(
        context,
        zh ? '无法打开浏览器，请访问 novelai.net' : 'Open novelai.net in your browser.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget link(
      String label,
      String path, {
      bool changeLogin = false,
      bool billing = false,
    }) => TextButton.icon(
      onPressed: () =>
          _open(context, path, changeLogin: changeLogin, billing: billing),
      icon: const Icon(Icons.open_in_new_rounded, size: 14),
      label: Text(label),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          children: [
            if (signedIn) ...[
              link(
                zh ? '管理订阅' : 'Manage subscription',
                'stories',
                billing: true,
              ),
              link(zh ? '购买 Anlas' : 'Buy Anlas', 'image', billing: true),
              link(
                zh ? '修改邮箱或密码' : 'Change email or password',
                'stories',
                changeLogin: true,
              ),
            ],
            link(zh ? '注册账号' : 'Create account', 'register'),
            link(zh ? '重置密码' : 'Reset password', 'reset'),
          ],
        ),
        Text(
          signedIn
              ? (zh
                    ? '进入官网后，请确认登录的是目标账号。通过「用户设置 → 账号 → 管理」调整订阅，或点击绘图页 Anlas 余额旁的「+」购买。'
                    : 'Check the account in your browser. Use User Settings → Account → Manage for subscriptions, or click + beside the Anlas balance on the Image page.')
              : (zh
                    ? '注册和密码重置将在 NovelAI 官网完成。'
                    : 'Registration and password resets open on the NovelAI website.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
