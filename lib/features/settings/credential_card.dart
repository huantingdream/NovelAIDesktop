import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/services/credential_vault.dart';
import '../../core/services/file_transfer_service.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/studio_controls.dart';

class CredentialCard extends StatefulWidget {
  const CredentialCard({super.key, required this.controller});
  final AppController controller;
  @override
  State<CredentialCard> createState() => _CredentialCardState();
}

class _CredentialCardState extends State<CredentialCard> {
  bool busy = false;

  Future<void> transfer({required bool upload, required bool cloud}) async {
    if (busy) return;
    final c = widget.controller;
    final t = c.strings.t;
    final target = c.drive;
    setState(() => busy = true);
    try {
      String? file;
      if (!upload && !cloud) {
        final picked = await FileTransferService.pickBinaryFile(
          acceptedTypeGroups: const [FileTransferService.jsonTypeGroup],
          maxBytes: CredentialVault.maxLength,
        );
        if (picked == null || !mounted) return;
        file = utf8.decode(picked.bytes);
      }
      final password = await showDialog<String>(
        context: context,
        builder: (context) =>
            _PasswordDialog(controller: c, upload: upload, cloud: cloud),
      );
      if (!mounted || password == null) return;
      if (cloud && !c.isCurrentDrive(target)) throw const VaultUnavailable();
      if (upload) {
        final encrypted = await c.exportCredentials(password, toDrive: cloud);
        if (!mounted) return;
        if (cloud) {
          showStudioFeedback(
            context,
            t('已将加密配置同步到 Drive。', 'Encrypted configuration saved to Drive.'),
          );
          return;
        }
        final saved = await FileTransferService.saveTextFile(
          suggestedName:
              'NovelAI-credentials-${DateTime.now().millisecondsSinceEpoch}.json',
          acceptedTypeGroups: const [FileTransferService.jsonTypeGroup],
          content: encrypted,
          fallbackRootDir: c.effectiveSaveRootDir,
          mobileSubdir: 'Backups',
        );
        if (saved == null || !mounted) return;
        if (saved.savedToAppStorage &&
            await FileTransferService.shareExport(saved.path)) {
          return;
        }
        if (mounted) {
          showStudioFeedback(
            context,
            t(
              '加密配置已保存到 ${saved.path}',
              'Encrypted file saved to ${saved.path}',
            ),
          );
        }
      } else {
        final preview = await c.previewCredentials(password, file: file);
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(t('确认导入凭据', 'Confirm credential import')),
            content: SingleChildScrollView(
              child: Text(
                [
                  if (preview.replacesLogin)
                    t(
                      '将使用导入的 NovelAI Token 替换当前登录。请核对本机的接口地址。',
                      'The imported NovelAI token will replace your login. Verify the local endpoints.',
                    ),
                  if (preview.replacesLogin) ...{
                    c.apiBaseUrl,
                    c.imageBaseUrl,
                    c.textBaseUrl,
                  },
                  if (preview.replacesLogin && c.studioImages.items.isNotEmpty)
                    t(
                      '更换登录会清空创作页的底图和参考图，包括未另存的画布。请先取消并保存需要的图片。',
                      'Changing the login clears the studio’s base and reference images, including unsaved canvas work. Cancel to save any images you need first.',
                    ),
                  if (!preview.replacesLogin && preview.profileCount == 0)
                    t(
                      'NovelAI Token 与当前登录相同，将保留当前登录。',
                      'The NovelAI token matches your current login. You will stay signed in.',
                    ),
                  if (preview.profileCount > 0)
                    t(
                      '将导入 ${preview.profileCount} 个 AI 配置。同 ID、同接口和协议的配置会更新密钥。',
                      'Import ${preview.profileCount} AI profiles. Matching IDs, endpoints and protocols will have their keys updated.',
                    ),
                  ...preview.providers,
                ].join('\n'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(t('确认导入', 'Import')),
              ),
            ],
          ),
        );
        if (!mounted || ok != true) return;
        await c.applyCredentials(preview);
        if (mounted) {
          showStudioFeedback(
            context,
            t(
              '已导入凭据并使用本机密钥保存。',
              'Credentials imported and secured on this device.',
            ),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        showStudioFeedback(
          context,
          cloud
              ? t(
                  '同步未完成。请检查 Drive 连接、加密文件和口令。更新云端文件需使用原口令。',
                  'Check the Drive connection, file and passphrase. Use the existing passphrase to replace a cloud file.',
                )
              : t(
                  '操作未完成。请检查加密文件、口令和本机存储权限。',
                  'Check the encrypted file, passphrase and local storage access.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = c.strings.t;
    Widget button(bool upload, bool cloud, String title) => OutlinedButton.icon(
      onPressed:
          busy ||
              (upload && !c.hasCredentials) ||
              (cloud && !c.drive.isConnected)
          ? null
          : () => transfer(upload: upload, cloud: cloud),
      icon: Icon(
        cloud
            ? (upload
                  ? Icons.cloud_upload_outlined
                  : Icons.cloud_download_outlined)
            : (upload
                  ? Icons.file_download_outlined
                  : Icons.file_upload_outlined),
        size: 17,
      ),
      label: Text(title),
    );
    return SectionCard(
      title: t('加密凭据迁移', 'Encrypted credentials'),
      subtitle: t(
        '单独传输 NovelAI Token 和 AI 服务密钥。普通备份和自动同步不含凭据。使用 Drive 前请在每台设备分别授权。',
        'Transfer your NovelAI token and AI provider keys separately. Regular backups and auto-sync exclude credentials. Connect Drive on each device first.',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (busy) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 10),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              button(true, false, t('导出加密配置', 'Export encrypted file')),
              button(false, false, t('导入加密配置', 'Import encrypted file')),
              button(true, true, t('加密上传 Drive', 'Upload to Drive')),
              button(false, true, t('从 Drive 导入', 'Import from Drive')),
            ],
          ),
        ],
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({
    required this.controller,
    required this.upload,
    required this.cloud,
  });
  final AppController controller;
  final bool upload;
  final bool cloud;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final first = TextEditingController();
  final second = TextEditingController();
  bool obscure = true;
  @override
  void dispose() {
    first.dispose();
    second.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = c.strings.t;
    final trimmedLen = first.text.trim().length;
    final tooShort = first.text.isNotEmpty && trimmedLen < 12;
    final tooLong = first.text.length > 1024;
    final mismatch =
        widget.upload && second.text.isNotEmpty && first.text != second.text;
    final valid =
        trimmedLen >= 12 &&
        !tooLong &&
        (!widget.upload || first.text == second.text);
    void submit() {
      if (valid) Navigator.pop(context, first.text);
    }

    Widget field(
      TextEditingController controller,
      String hint, {
      bool autofocus = false,
      String? errorText,
      TextInputAction action = TextInputAction.done,
      VoidCallback? onSubmitted,
    }) => TextField(
      controller: controller,
      autofocus: autofocus,
      obscureText: obscure,
      enableSuggestions: false,
      autocorrect: false,
      textInputAction: action,
      onChanged: (_) => setState(() {}),
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
      decoration: InputDecoration(
        labelText: hint,
        errorText: errorText,
        suffixIcon: IconButton(
          tooltip: obscure
              ? t('显示口令', 'Show passphrase')
              : t('隐藏口令', 'Hide passphrase'),
          icon: Icon(
            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
            size: 18,
          ),
          onPressed: () => setState(() => obscure = !obscure),
        ),
      ),
    );
    return AlertDialog(
      title: Text(t('凭据加密口令', 'Credential passphrase')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.cloud) ...[
              Text(
                'Google Drive · ${c.drive.accountEmail} / ${c.drive.folderPath}',
              ),
              const SizedBox(height: 6),
            ],
            if (widget.cloud && widget.upload) ...[
              Text(
                t(
                  '上传将替换该目录中的加密配置，其他设备需手动导入；若云端已有文件，必须使用原口令才能覆盖更新。',
                  'This replaces the encrypted file in this folder. Import it manually on other devices. Updating an existing cloud file requires the original passphrase.',
                ),
              ),
              const SizedBox(height: 6),
            ],
            Text(
              t(
                '请使用至少 12 个字符的独立口令。口令不会保存，遗忘后无法解密。',
                'Use a unique passphrase of at least 12 characters. It is never saved and cannot be recovered.',
              ),
            ),
            const SizedBox(height: 12),
            field(
              first,
              t('口令', 'Passphrase'),
              autofocus: true,
              errorText: tooShort
                  ? t(
                      '至少需要 12 个字符（当前 $trimmedLen）',
                      'At least 12 characters required ($trimmedLen)',
                    )
                  : tooLong
                  ? t('口令过长（最多 1024 字符）', 'Too long (max 1024 characters)')
                  : null,
              action: widget.upload
                  ? TextInputAction.next
                  : TextInputAction.done,
              onSubmitted: widget.upload ? null : submit,
            ),
            if (widget.upload) ...[
              const SizedBox(height: 10),
              field(
                second,
                t('再次输入', 'Confirm passphrase'),
                errorText: mismatch
                    ? t('两次输入的口令不一致', 'Passphrases do not match')
                    : null,
                onSubmitted: submit,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: valid ? submit : null,
          child: Text(
            widget.upload
                ? t('加密并保存', 'Encrypt and save')
                : t('解密预览', 'Decrypt and review'),
          ),
        ),
      ],
    );
  }
}
