import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/ai_models.dart';
import '../../core/models/drive_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/google_drive_service.dart';
import '../../core/services/image_archive.dart';
import '../../core/services/network_proxy.dart';
import '../../core/services/novelai_api.dart';
import '../../core/services/novelai_auth.dart';
import '../../core/services/novelai_text_service.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/window_chrome.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/action_menu_region.dart';
import '../../shared/widgets/app_update_dialog.dart';
import '../../shared/widgets/feature_guide_dialog.dart';
import '../../shared/widgets/responsive_pair.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/sidestore_dialog.dart';
import '../../shared/widgets/studio_controls.dart';
import 'credential_card.dart';
import 'drive_sync_action.dart';
import 'drive_history_dialog.dart';
import 'generation_defaults_card.dart';
import 'startup_preferences.dart';
import 'storage_card.dart';
import 'workflow_settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _section = 0;
  late final TextEditingController _dirTemplateCtrl;
  late final TextEditingController _fileTemplateCtrl;
  late final TextEditingController _driveClientIdCtrl;
  late final TextEditingController _driveClientSecretCtrl;
  late final TextEditingController _driveFolderCtrl;
  late final TextEditingController _apiBaseCtrl;
  late final TextEditingController _imageBaseCtrl;
  late final TextEditingController _textBaseCtrl;
  late final TextEditingController _proxyUrlCtrl;
  late final TextEditingController _proxyBypassCtrl;
  bool _testingProxy = false;
  bool _checkingUpdate = false;
  String? _proxyTestResult;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    _section = c.settingsTabIndex;
    _dirTemplateCtrl = TextEditingController(text: c.archive.dirTemplate);
    _fileTemplateCtrl = TextEditingController(text: c.archive.fileTemplate);
    _driveClientIdCtrl = TextEditingController(text: c.drive.clientId);
    _driveClientSecretCtrl = TextEditingController(text: c.drive.clientSecret);
    _driveFolderCtrl = TextEditingController(text: c.drive.rootFolderName);
    _apiBaseCtrl = TextEditingController(text: c.apiBaseUrl);
    _imageBaseCtrl = TextEditingController(text: c.imageBaseUrl);
    _textBaseCtrl = TextEditingController(text: c.textBaseUrl);
    _proxyUrlCtrl = TextEditingController(text: c.proxy.customUrl);
    _proxyBypassCtrl = TextEditingController(text: c.proxy.bypassHosts);
    _lastSyncedFields = _currentFieldValues(c);
    c.addListener(_syncControllerTab);
  }

  Map<String, String> _lastSyncedFields = const {};

  Map<String, String> _currentFieldValues(AppController c) => {
    'dirTemplate': c.archive.dirTemplate,
    'fileTemplate': c.archive.fileTemplate,
    'driveClientId': c.drive.clientId,
    'driveClientSecret': c.drive.clientSecret,
    'driveFolder': c.drive.rootFolderName,
    'apiBase': c.apiBaseUrl,
    'imageBase': c.imageBaseUrl,
    'textBase': c.textBaseUrl,
    'proxyUrl': c.proxy.customUrl,
    'proxyBypass': c.proxy.bypassHosts,
  };

  void _syncExternalFields(AppController c) {
    final next = _currentFieldValues(c);
    final ctrls = <String, TextEditingController>{
      'dirTemplate': _dirTemplateCtrl,
      'fileTemplate': _fileTemplateCtrl,
      'driveClientId': _driveClientIdCtrl,
      'driveClientSecret': _driveClientSecretCtrl,
      'driveFolder': _driveFolderCtrl,
      'apiBase': _apiBaseCtrl,
      'imageBase': _imageBaseCtrl,
      'textBase': _textBaseCtrl,
      'proxyUrl': _proxyUrlCtrl,
      'proxyBypass': _proxyBypassCtrl,
    };
    for (final entry in next.entries) {
      final prev = _lastSyncedFields[entry.key];
      if (prev != null && prev != entry.value) {
        final ctrl = ctrls[entry.key]!;
        if (ctrl.text != entry.value) {
          ctrl.text = entry.value;
        }
      }
    }
    _lastSyncedFields = next;
  }

  void _syncControllerTab() {
    if (!mounted) return;
    _syncExternalFields(widget.controller);
    final target = widget.controller.settingsTabIndex;
    if (_section != target) {
      setState(() => _section = target);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncControllerTab);
    _dirTemplateCtrl.dispose();
    _fileTemplateCtrl.dispose();
    _driveClientIdCtrl.dispose();
    _driveClientSecretCtrl.dispose();
    _driveFolderCtrl.dispose();
    _apiBaseCtrl.dispose();
    _imageBaseCtrl.dispose();
    _textBaseCtrl.dispose();
    _proxyUrlCtrl.dispose();
    _proxyBypassCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickSaveFolder() async {
    final zh = widget.controller.strings.zh;
    final path = await FileTransferService.pickWritableDirectory();
    if (!mounted) return;
    if (path == null) {
      if (DesktopPlatform.isMobile) {
        showStudioFeedback(
          context,
          zh
              ? '移动端固定使用应用安全目录保存图片，无需手动切换目录'
              : 'Mobile uses the app-managed storage folder automatically.',
        );
      }
      return;
    }
    final saved = await widget.controller.chooseArchiveRoot(path);
    if (!saved && mounted) {
      showStudioFeedback(
        context,
        zh ? '无法保留目录授权，请检查权限并重选。' : 'Could not save folder access. Check permissions and select it again.',
      );
    }
  }

  Future<void> _exportBackup({bool stories = false}) async {
    final c = widget.controller;
    final zh = c.strings.zh;
    try {
      final jsonText = stories ? c.exportStoriesJson() : c.exportBackupJson();
      final warning = FileTransferService.exceedsAndroidImportLimit(jsonText)
          ? (zh
                ? '此备份超过 Android 单文件导入上限 96 MiB。请在桌面端导入。\n'
                : 'This backup exceeds the 96 MiB Android import limit. Import on desktop.\n')
          : '';
      final name = stories ? 'Stories' : 'Desktop';
      final fileName =
          'NovelAI-$name-backup-${DateTime.now().millisecondsSinceEpoch}.json';
      final saved = await FileTransferService.saveTextFile(
        suggestedName: fileName,
        acceptedTypeGroups: const [FileTransferService.jsonTypeGroup],
        content: jsonText,
        fallbackRootDir: c.effectiveSaveRootDir,
        mobileSubdir: 'Backups',
      );
      if (saved == null || !mounted) return;
      if (saved.savedToAppStorage) {
        await showSavedExportSheet(
          context,
          title: zh ? '备份 JSON 已导出' : 'Backup JSON Exported',
          savedPath: saved.path,
          content: jsonText,
          shareSubject: fileName,
          zh: zh,
          extraNote: zh
              ? '$warning不包含密码、Token 或 API Key。请将备份文件分享到其他设备或保存到应用外，避免卸载时丢失。'
              : '${warning}Excludes passwords, tokens and API keys. Share or save the file outside the app before uninstalling.',
        );
      } else {
        showStudioFeedback(
          context,
          zh
              ? '$warning备份已导出至 ${saved.path}（不包含任何密码或 API Key）'
              : '${warning}Backup exported to ${saved.path}',
        );
      }
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, e.toString());
    }
  }

  Future<void> _applyImportedBackupJson(String raw) async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final conflicts = c.backupStoryConflicts(raw);
    var copy = false;
    if (conflicts.isNotEmpty) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            zh ? '发现同 ID 的不同故事' : 'Different stories with matching IDs',
          ),
          content: SingleChildScrollView(
            child: Text(
              [
                zh ? '以下备份故事和本地版本不同。保留本地会跳过这些故事，导入副本会同时保留两版。' : 'Keep local skips these stories. Import copies keeps both versions.',
                ...conflicts.map((title) => '• $title'),
              ].join('\n'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(zh ? '保留本地' : 'Keep local'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(zh ? '作为副本导入' : 'Import copies'),
            ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      copy = choice;
    }
    final summary = c.importBackupJson(raw, copyConflictingStories: copy);
    if (!await c.saveNow()) {
      if (mounted) {
        showStudioFeedback(
          context,
          zh
              ? '备份已合并到内存，写入失败，请先重试保存。'
              : 'Merged in memory. Retry saving before closing.',
        );
      }
      return;
    }
    if (!mounted) return;
    showStudioFeedback(
      context,
      zh
          ? '已合并备份（${summary.sourceKind}），保留本地同 ID 项。${copy ? '冲突故事已另存为副本。' : ''}备份中有预设 ${summary.importedPresets} 套、词块 ${summary.importedSnippets} 条、故事 ${summary.importedStories} 篇、画廊分类 ${summary.importedGalleryCollections} 个、统计 ${summary.importedEvents} 批'
          : 'Backup merged, keeping local items with matching IDs. ${copy ? "Conflicting stories imported as copies. " : ""}Backup contained ${summary.importedPresets} presets, ${summary.importedSnippets} snippets, ${summary.importedStories} stories, ${summary.importedGalleryCollections} albums and ${summary.importedEvents} events.',
      duration: const Duration(milliseconds: 3500),
    );
  }

  Future<void> _importBackup() async {
    try {
      final file = await FileTransferService.pickTextFile(
        strictUtf8: true,
        acceptedTypeGroups: const [FileTransferService.jsonTypeGroup],
      );
      if (file == null || !mounted) return;
      await _applyImportedBackupJson(file.content);
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, e.toString());
    }
  }

  Future<void> _importBackupFromPaste() async {
    final zh = widget.controller.strings.zh;
    final raw = await showPasteImportDialog(
      context,
      title: zh ? '粘贴备份 JSON 导入' : 'Import Backup JSON from Text',
      hintText: zh ? '粘贴 NovelAI Studio 或 Chrome 助手导出的完整 JSON 备份文本...' : 'Paste full JSON backup text from NovelAI Studio or Chrome assistant...',
      confirmLabel: zh ? '解析并导入' : 'Import JSON',
      zh: zh,
    );
    if (raw == null || raw.isEmpty || !mounted) return;
    try {
      await _applyImportedBackupJson(raw);
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, e.toString());
    }
  }

  Future<void> _openAiProfileEditor({AiProfile? existing}) async {
    final controller = widget.controller;
    final zh = controller.strings.zh;
    final nameCtrl = TextEditingController(text: existing?.name ?? 'DeepSeek');
    final baseUrlCtrl = TextEditingController(
      text: existing?.baseUrl ?? 'https://api.deepseek.com/v1',
    );
    final modelCtrl = TextEditingController(
      text: existing?.model ?? 'deepseek-chat',
    );
    final keyCtrl = TextEditingController(text: existing?.apiKey ?? '');
    var protocol = existing?.protocol ?? AiProtocol.openai;
    var fetchedModels = <String>[];
    var testing = false;
    var fetching = false;
    var obscureKey = true;
    String? statusMsg;
    var request = 0;

    // Ignore responses for a provider that has since been changed or closed.
    void resetProvider() {
      request++;
      testing = false;
      fetching = false;
      fetchedModels = [];
      statusMsg = null;
    }

    void changeModel() {
      if (testing) {
        request++;
        testing = false;
      }
      statusMsg = null;
    }

    Future<void> probe(
      BuildContext dialog,
      StateSetter update, {
      required bool fetch,
    }) async {
      if (testing || fetching) return;
      final run = ++request;
      final profile = AiProfile(
        id: '',
        name: nameCtrl.text,
        protocol: protocol,
        baseUrl: baseUrlCtrl.text,
        model: modelCtrl.text,
        apiKey: keyCtrl.text,
      );
      update(() {
        fetching = fetch;
        testing = !fetch;
        statusMsg = null;
      });
      List<String>? models;
      String message;
      try {
        if (fetch) {
          models = (await controller.fetchAiModels(profile)).toSet().toList();
          message = zh
              ? '拉取成功：共 ${models.length} 个模型'
              : 'Fetched ${models.length} models';
        } else {
          message = await controller.testAiProfile(profile);
        }
      } catch (e) {
        message = e.toString();
      }
      if (!dialog.mounted || request != run) return;
      update(() {
        fetchedModels = models ?? fetchedModels;
        statusMsg = message;
        fetching = false;
        testing = false;
      });
    }

    final saved = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          title: Text(
            existing == null
                ? (zh ? '新增 AI 接口配置' : 'Add AI Provider Profile')
                : (zh ? '编辑 AI 接口配置' : 'Edit AI Provider Profile'),
          ),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    zh ? '一键服务模板' : 'Quick Provider Templates',
                    style: Theme.of(ctx).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: kAiProviderTemplates
                        .map(
                          (tpl) => ActionChip(
                            label: Text(
                              tpl.label,
                              style: const TextStyle(fontSize: 12),
                            ),
                            onPressed: () {
                              setS(() {
                                nameCtrl.text = tpl.label;
                                protocol = tpl.protocol;
                                baseUrlCtrl.text = tpl.baseUrl;
                                modelCtrl.text = tpl.model;
                                resetProvider();
                              });
                            },
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  ResponsivePair(
                    minRowWidth: 360,
                    spacing: 10,
                    secondFlex: 1,
                    first: TextField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: zh ? '配置名称' : 'Name',
                      ),
                    ),
                    second: DropdownButtonFormField<AiProtocol>(
                      initialValue: protocol,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: zh ? '协议' : 'Protocol',
                      ),
                      items: AiProtocol.values
                          .map(
                            (p) => DropdownMenuItem(
                              value: p,
                              child: Text(
                                zh ? p.zhLabel : p.enLabel,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v == null || v == protocol) return;
                        setS(() {
                          protocol = v;
                          resetProvider();
                        });
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: baseUrlCtrl,
                    onChanged: (_) => setS(resetProvider),
                    decoration: const InputDecoration(
                      labelText: 'Base URL',
                      hintText: 'https://api.openai.com/v1',
                    ),
                  ),
                  const SizedBox(height: 10),
                  ResponsivePair(
                    minRowWidth: 340,
                    spacing: 8,
                    first: TextField(
                      controller: modelCtrl,
                      onChanged: (_) => setS(changeModel),
                      decoration: InputDecoration(
                        labelText: zh ? '模型名称' : 'Model',
                      ),
                    ),
                    second: OutlinedButton(
                      onPressed: fetching || testing
                          ? null
                          : () => probe(ctx, setS, fetch: true),
                      child: Text(
                        fetching
                            ? (zh ? '拉取中...' : 'Loading...')
                            : (zh ? '拉取模型' : 'Fetch Models'),
                      ),
                    ),
                  ),
                  if (fetchedModels.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: fetchedModels.contains(modelCtrl.text)
                          ? modelCtrl.text
                          : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: zh ? '从拉取结果中选择模型' : 'Pick Fetched Model',
                      ),
                      items: fetchedModels
                          .map(
                            (m) => DropdownMenuItem(
                              value: m,
                              child: Text(m, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setS(() {
                          modelCtrl.text = v;
                          changeModel();
                        });
                      },
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: keyCtrl,
                    onChanged: (_) => setS(resetProvider),
                    obscureText: obscureKey,
                    decoration: InputDecoration(
                      labelText: 'API Key',
                      hintText: baseUrlCtrl.text.contains('x.ai')
                          ? 'xai-...'
                          : (zh
                                ? 'sk-... (Ollama 可留空)'
                                : 'sk-... (optional for Ollama)'),
                      suffixIcon: IconButton(
                        tooltip: obscureKey
                            ? (zh ? '显示 API Key' : 'Show API Key')
                            : (zh ? '隐藏 API Key' : 'Hide API Key'),
                        onPressed: () => setS(() => obscureKey = !obscureKey),
                        icon: Icon(
                          obscureKey
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: testing || fetching
                            ? null
                            : () => probe(ctx, setS, fetch: false),
                        icon: const Icon(Icons.network_check_rounded, size: 16),
                        label: Text(
                          testing
                              ? (zh ? '测试中...' : 'Testing...')
                              : (zh ? '测试连接' : 'Test Connection'),
                        ),
                      ),
                      if (statusMsg != null)
                        Text(
                          statusMsg!,
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '保存配置' : 'Save'),
            ),
          ],
        ),
      ),
    );

    request++;
    if (saved == true && mounted && identical(controller, widget.controller)) {
      if (existing != null && !controller.aiProfiles.contains(existing)) {
        _showProfileChanged(zh);
      } else {
        controller.upsertAiProfile(
          AiProfile(
            id: existing?.id ?? '',
            name: nameCtrl.text.trim(),
            protocol: protocol,
            baseUrl: baseUrlCtrl.text.trim(),
            model: modelCtrl.text.trim(),
            apiKey: keyCtrl.text.trim(),
            customSystemPrompt: existing?.customSystemPrompt ?? '',
          ),
        );
      }
    }

    nameCtrl.dispose();
    baseUrlCtrl.dispose();
    modelCtrl.dispose();
    keyCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: MediaQuery.sizeOf(context).width < 480 ? 10 : 18,
            vertical: 10,
          ),
          color: StudioPalette.of(context).panelBg,
          child: Align(
            alignment: Alignment.centerLeft,
            child: StudioSegment<int>(
              compact: MediaQuery.sizeOf(context).width < 480,
              items: [
                (
                  value: 0,
                  icon: Icons.palette_outlined,
                  label: zh ? '外观与语言' : 'Appearance',
                ),
                (
                  value: 1,
                  icon: Icons.cloud_upload_outlined,
                  label: zh ? '存图与 Drive' : 'Save & Drive',
                ),
                (
                  value: 2,
                  icon: Icons.smart_toy_outlined,
                  label: zh ? 'AI 接口' : 'AI Providers',
                ),
                (
                  value: 3,
                  icon: Icons.public_rounded,
                  label: zh ? '网络与迁移' : 'Network & Backup',
                ),
                (
                  value: 4,
                  icon: Icons.tune_rounded,
                  label: DesktopPlatform.isMobile
                      ? (zh ? '操作与默认项' : 'Workflow')
                      : (zh ? '操作与快捷键' : 'Workflow & Keys'),
                ),
              ],
              selected: _section,
              onChanged: (v) {
                setState(() => _section = v);
                c.setSettingsTabIndex(v);
              },
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(
              MediaQuery.sizeOf(context).width < 520 ? 12 : 20,
            ),
            child: switch (_section) {
              0 => _buildAppearanceTab(context, c, zh),
              1 => _buildArchiveTab(context, c, zh),
              2 => _buildAiTab(context, c, zh),
              4 => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  GenerationDefaultsCard(controller: c),
                  WorkflowSettings(controller: c),
                ],
              ),
              _ => _buildBackupTab(context, c, zh),
            },
          ),
        ),
      ],
    );
  }

  Future<void> _checkForUpdates() async {
    setState(() => _checkingUpdate = true);
    try {
      await AppUpdateDialog.check(context, widget.controller);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Widget _buildAppearanceTab(BuildContext context, AppController c, bool zh) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;

    return SectionCard(
      title: zh ? '界面主题与语言' : 'Theme & Language',
      trailing: OutlinedButton.icon(
        onPressed: _checkingUpdate ? null : _checkForUpdates,
        icon: const Icon(Icons.system_update_alt_rounded, size: 15),
        label: Text(
          _checkingUpdate
              ? (zh ? '正在检查更新…' : 'Checking for updates…')
              : '${zh ? "检查更新" : "Check for updates"} · v${AppConstants.appVersion}',
        ),
      ),
      subtitle: zh
          ? '内置 5 套现代精调主题（支持深/浅多色域），以及即时中英文切换'
          : '5 curated modern studio themes and instant Chinese / English UI',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (DesktopPlatform.isIOS) ...[
            OutlinedButton.icon(
              onPressed: _checkingUpdate
                  ? null
                  : () => SideStoreDialog.show(context, c),
              icon: const Icon(Icons.add_link_rounded, size: 18),
              label: Text(zh ? '添加 SideStore 源' : 'Add SideStore source'),
            ),
            const SizedBox(height: 8),
          ],
          FeatureGuideButton(zh: zh, shortcuts: c.workflow.shortcuts),
          const SizedBox(height: 8),
          Text(
            zh ? '精选主题（点击实时切换）' : 'Studio Theme Presets',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (ctx, box) {
              final cardW = box.maxWidth < 380
                  ? (box.maxWidth - 10) / 2
                  : 178.0;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: AppThemePreset.values.map((preset) {
                  final selected = c.themePreset == preset;
                  return GestureDetector(
                    onTap: () => c.setThemePreset(preset),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: cardW,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: selected
                            ? palette.accentSoft
                            : palette.elevatedBg,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: selected ? primary : palette.hairline,
                          width: selected ? 1.6 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: preset.previewBg,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: preset.previewAccent,
                                width: 3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  zh ? preset.zhLabel : preset.enLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  zh ? preset.zhDesc : preset.enDesc,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        fontSize: 10.5,
                                        color: palette.mutedText,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 18),
          Text(
            zh ? '界面语言' : 'Interface Language',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          StudioSegment<AppLanguage>(
            items: AppLanguage.values
                .map((l) => (value: l, label: l.label, icon: null))
                .toList(),
            selected: c.language,
            onChanged: c.setLanguage,
          ),
          if (DesktopPlatform.isWindows || DesktopPlatform.isMacOS) ...[
            const SizedBox(height: 14),
            StudioSwitchRow(
              label: zh ? '关闭窗口后继续运行' : 'Keep running when the window closes',
              subtitle: DesktopPlatform.isWindows
                  ? (zh
                        ? '点 × 隐藏到系统托盘。单击托盘图标恢复，右键可退出。'
                        : 'Click × to hide in the system tray. Click the tray icon to restore or right-click to quit.')
                  : (zh
                        ? '点红色关闭按钮隐藏应用。点 Dock 图标恢复，按 ⌘Q 退出。'
                        : 'Click the red close button to hide. Click the Dock icon to restore or press ⌘Q to quit.'),
              value: c.closeToTray,
              onChanged: c.setCloseToTray,
            ),
            StudioSwitchRow(
              label: DesktopPlatform.isWindows
                  ? (zh ? '常驻系统托盘图标' : 'Always show the tray icon')
                  : (zh ? '常驻菜单栏图标' : 'Always show the menu bar icon'),
              subtitle: DesktopPlatform.isWindows
                  ? (zh
                        ? '关闭此项后，仅在窗口隐藏到托盘时显示图标。'
                        : 'When off, the icon only appears while the window is hidden in the tray.')
                  : (zh
                        ? '可从菜单栏显示窗口或退出应用。关闭此项后仍可从 Dock 恢复窗口。'
                        : 'Show the window or quit from the menu bar. The Dock remains available when this is off.'),
              value: c.alwaysShowTrayIcon,
              onChanged: c.setAlwaysShowTrayIcon,
            ),
            StudioSwitchRow(
              label: zh ? '记住窗口位置和大小' : 'Remember window position and size',
              subtitle: zh ? '下次启动时恢复本机上次使用的显示器、窗口大小和最大化状态。' : 'Reopen on the last display with the previous size and maximized state on this device.',
              value: c.rememberWindow,
              onChanged: c.setRememberWindow,
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final ok = await WindowChrome.resetWindow();
                  if (!context.mounted) return;
                  showStudioFeedback(
                    context,
                    ok
                        ? (zh
                              ? '窗口已恢复默认大小并居中'
                              : 'Restored the default size and centered the window')
                        : (zh ? '暂时无法重置窗口' : 'Unable to reset the window'),
                  );
                },
                icon: const Icon(Icons.center_focus_strong_outlined, size: 16),
                label: Text(zh ? '重置窗口并居中' : 'Reset and center window'),
              ),
            ),
            const SizedBox(height: 6),
            StartupPreferences(controller: c),
          ],
          const SizedBox(height: 8),
          StudioSwitchRow(
            label: zh ? '标签自动联想' : 'Tag suggestions',
            subtitle: zh ? '登录后，输入提示词时会将光标所在的标签片段发送到已配置的图片接口。' : 'While signed in, typing a prompt sends the current tag fragment to your configured image endpoint.',
            value: c.tagSuggestionsEnabled,
            onChanged: c.setTagSuggestionsEnabled,
          ),
        ],
      ),
    );
  }

  String _policyLabel(DriveConflictPolicy policy, bool zh) => switch (policy) {
    DriveConflictPolicy.ask => zh ? '每次询问' : 'Ask each time',
    DriveConflictPolicy.merge => zh ? '合并' : 'Merge',
    DriveConflictPolicy.local => zh ? '保留本地' : 'Keep local',
    DriveConflictPolicy.remote => zh ? '接受远端' : 'Use remote',
  };

  Future<Map<String, DriveConflictPolicy>?> _resolveDetails(
    List<DriveConflict> details,
  ) async {
    if (!mounted) return null;
    return reviewDriveConflicts(context, widget.controller, details);
  }

  Widget _buildArchiveTab(BuildContext context, AppController c, bool zh) {
    final preview = ImageArchiveService.buildRelativePath(
      dirTemplate: _dirTemplateCtrl.text,
      fileTemplate: _fileTemplateCtrl.text,
      when: DateTime.now(),
      presetName: c.activePresetName.isEmpty
          ? (zh ? '默认' : 'Default')
          : c.activePresetName,
      batchId: 'a1b2c3d4e5',
      index: 0,
      seed: 1234567890,
    );

    final drive = c.drive;
    final palette = StudioPalette.of(context);
    final accountStyle = Theme.of(context).textTheme.labelLarge
        ?.copyWith(fontWeight: FontWeight.w600);
    final lastSyncStr = drive.lastSyncAtMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(drive.lastSyncAtMs)
              .toLocal()
              .toString()
              .substring(0, 19)
        : (zh ? '尚未同步' : 'Never');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: zh ? '自动本地存图规则' : 'Automatic Local Image Saving',
          subtitle: zh ? '每次生图完成后自动逐字节保留完整 NovelAI PNG 元数据并写入本地磁盘' : 'Saves original PNGs with full NovelAI metadata automatically after each generation',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StudioSwitchRow(
                label: zh ? '生图后自动保存原图到本地' : 'Auto-save generated PNGs',
                value: c.archive.autoSave,
                onChanged: (v) =>
                    c.updateArchiveConfig(c.archive.copyWith(autoSave: v)),
              ),
              const SizedBox(height: 8),
              ResponsivePair(
                minRowWidth: 450,
                first: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(zh ? '本地存图根目录' : 'Save Root Directory'),
                  subtitle: Text(
                    DesktopPlatform.isMobile
                        ? '${c.effectiveSaveRootDir}\n${zh ? "移动端由应用专属安全目录托管，可在系统「文件」App 或画廊中直接管理" : "Managed inside app storage; browse directly in Gallery or Files app"}'
                        : c.effectiveSaveRootDir,
                  ),
                ),
                second: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (!DesktopPlatform.isMobile) ...[
                      OutlinedButton(
                        onPressed: _pickSaveFolder,
                        child: Text(zh ? '选择目录' : 'Choose Folder'),
                      ),
                      TextButton(
                        onPressed: c.effectiveSaveRootDir.isEmpty
                            ? null
                            : () => PlatformOpener.openDirectory(
                                c.effectiveSaveRootDir,
                              ),
                        child: Text(zh ? '打开' : 'Open'),
                      ),
                    ] else ...[
                      OutlinedButton.icon(
                        onPressed: c.effectiveSaveRootDir.isEmpty
                            ? null
                            : () async {
                                await Clipboard.setData(
                                  ClipboardData(text: c.effectiveSaveRootDir),
                                );
                                if (!context.mounted) return;
                                showStudioFeedback(
                                  context,
                                  zh ? '已复制本地存图目录路径' : 'Copied save directory',
                                );
                              },
                        icon: const Icon(Icons.copy_rounded, size: 14),
                        label: Text(zh ? '复制路径' : 'Copy Path'),
                      ),
                      if (c.archive.saveRootDir.trim().isNotEmpty)
                        TextButton(
                          onPressed: () {
                            c.updateArchiveConfig(
                              c.archive.copyWith(saveRootDir: ''),
                            );
                            showStudioFeedback(
                              context,
                              zh ? '已恢复为默认安全目录' : 'Reset to default directory',
                            );
                          },
                          child: Text(zh ? '恢复默认' : 'Reset Default'),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              ResponsivePair(
                minRowWidth: 420,
                spacing: 12,
                secondFlex: 1,
                first: TextField(
                  controller: _dirTemplateCtrl,
                  decoration: InputDecoration(
                    labelText: zh ? '子目录模板' : 'Subfolder Template',
                    helperText: '{date}, {preset}, {id}',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                second: TextField(
                  controller: _fileTemplateCtrl,
                  decoration: InputDecoration(
                    labelText: zh ? '文件名模板' : 'Filename Template',
                    helperText: '{time}, {seed}, {index}, {preset}',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.inputBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: palette.hairline),
                ),
                child: Text(
                  '${zh ? '保存路径预览（本地与 Drive 共用）：' : 'Path preview: '}$preview',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () {
                    c.updateArchiveConfig(
                      c.archive.copyWith(
                        dirTemplate: _dirTemplateCtrl.text.trim(),
                        fileTemplate: _fileTemplateCtrl.text.trim(),
                      ),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(zh ? '存图规则已保存' : 'Archive rules saved'),
                      ),
                    );
                  },
                  child: Text(zh ? '保存模板规则' : 'Save Template Rules'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: zh
              ? 'Google Drive 原图直传与云同步'
              : 'Google Drive Upload & Cloud Sync',
          subtitle: zh
              ? '支持同时直传原图 PNG 到 Google Drive，并跨设备同步预设、词块、故事、画廊分类与统计（使用 appDataFolder + drive.file 最小权限作用域）'
              : 'Direct PNG upload + cross-device sync for presets, snippets, stories, gallery albums & stats (appDataFolder + drive.file)',
          trailing: drive.isConnected
              ? Wrap(
                  spacing: 6,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () =>
                          PlatformOpener.openUrl(drive.folderWebUrl),
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: Text(zh ? '打开云端目录' : 'Open Drive'),
                    ),
                    TextButton(
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(
                              zh
                                  ? '断开 Google Drive？'
                                  : 'Disconnect Google Drive?',
                            ),
                            content: Text(
                              zh ? '断开后本机不再自动同步，云端已有文件不会被删除。' : 'Auto-sync will stop. Existing files in Google Drive are kept.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: Text(zh ? '取消' : 'Cancel'),
                              ),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: Theme.of(ctx)
                                      .colorScheme
                                      .error,
                                  foregroundColor: Theme.of(ctx)
                                      .colorScheme
                                      .onError,
                                ),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: Text(zh ? '断开连接' : 'Disconnect'),
                              ),
                            ],
                          ),
                        );
                        if (ok == true && mounted) {
                          c.disconnectGoogleDrive();
                        }
                      },
                      child: Text(
                        zh ? '断开连接' : 'Disconnect',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                )
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!drive.isConnected) ...[
                if (drive.hasGrant) ...[
                  Container(
                    padding: const EdgeInsets.all(11),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: const Color(0x22F59E0B),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: const Color(0x66F59E0B)),
                    ),
                    child: ResponsivePair(
                      minRowWidth: 520,
                      first: Row(
                        children: [
                          const Icon(
                            Icons.cloud_sync_outlined,
                            size: 18,
                            color: Color(0xFFF59E0B),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              zh
                                  ? '检测到已保存的 Google Drive 授权，但尚未绑定云端根目录。点击「重新绑定目录」即可重试绑定（无需重新浏览器授权）。'
                                  : 'Saved Google Drive authorization found, awaiting root folder binding. Retry binding without re-authorizing.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                      second: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 4,
                        runSpacing: 6,
                        children: [
                          TextButton(
                            onPressed: c.isConnectingDrive
                                ? null
                                : c.disconnectGoogleDrive,
                            child: Text(zh ? '清除旧授权' : 'Clear'),
                          ),
                          FilledButton(
                            onPressed: c.isConnectingDrive
                                ? null
                                : () async {
                                    c.updateDriveConfig(
                                      drive.copyWith(
                                        rootFolderName:
                                            _driveFolderCtrl.text.trim().isEmpty
                                            ? 'NovelAI'
                                            : _driveFolderCtrl.text.trim(),
                                      ),
                                    );
                                    try {
                                      final ok = await c.retryDriveFolderBind(
                                        autoSyncAfter: false,
                                      );
                                      if (!ok || !context.mounted) return;
                                      _driveFolderCtrl.text =
                                          c.drive.rootFolderName;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                zh
                                                    ? '云端根目录绑定成功！'
                                                    : 'Drive folder bound!',
                                              ),
                                            ),
                                          );
                                      if (c.drive.syncConfig ||
                                          c.drive.syncStats) {
                                        await c.syncGoogleDriveNow(
                                          resolveDetails: _resolveDetails,
                                        );
                                      }
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(content: Text(e.toString())),
                                      );
                                    }
                                  },
                            child: Text(zh ? '重新绑定目录' : 'Retry Bind'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (GoogleDriveService.hasBuiltInOAuthClient) ...[
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: palette.accentSoft,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      zh
                          ? '点击下方「登录 Google Drive」完成授权即可使用：生成图片存入可见目录 ${drive.folderPath}/，配置/预设/故事 JSON 自动同步至隐藏目录 appDataFolder，无需额外配置。${DesktopPlatform.isMobile ? "（手机端在浏览器点击同意后若未自动跳转，请切回本应用；也可点「复制授权链接」在常用浏览器打开。）" : ""}'
                          : 'Sign in with Google Drive to get started: images save to ${drive.folderPath}/, while config/presets/stories sync silently in appDataFolder.${DesktopPlatform.isMobile ? " (On mobile, switch back to this app after approving in the browser, or tap Copy Auth Link.)" : ""}',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(height: 1.45),
                    ),
                  ),
                  const SizedBox(height: 10),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      zh ? '高级：自定义 OAuth 客户端' : 'Advanced: Custom OAuth Client',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    children: [
                      const SizedBox(height: 6),
                      TextField(
                        controller: _driveClientIdCtrl,
                        decoration: InputDecoration(
                          labelText: zh
                              ? 'Google OAuth 客户端 ID（留空使用内置）'
                              : 'OAuth Client ID (optional)',
                          hintText: 'xxxxxxxx.apps.googleusercontent.com',
                        ),
                      ),
                      const SizedBox(height: 10),
                      ResponsivePair(
                        minRowWidth: 440,
                        spacing: 10,
                        firstFlex: 2,
                        secondFlex: 1,
                        first: TextField(
                          controller: _driveClientSecretCtrl,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: zh
                                ? '客户端密钥 Client Secret（可选）'
                                : 'Client Secret (optional)',
                            hintText: 'GOCSPX-...',
                          ),
                        ),
                        second: TextField(
                          controller: _driveFolderCtrl,
                          decoration: InputDecoration(
                            labelText: zh ? '云端根目录名' : 'Drive Folder',
                            hintText: 'NovelAI',
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: palette.accentSoft,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      zh
                          ? '配置方法：在 Google Cloud 控制台启用 Google Drive API → 创建类型为「桌面应用 (Desktop app)」的 OAuth 2.0 客户端 → 填入客户端 ID（与密钥）后点击连接即可，使用本机 127.0.0.1 回调，无需配置重定向 URI，授权后自动续期。图片存入 ${drive.folderPath}/，配置同步至隐藏目录 appDataFolder。${DesktopPlatform.isMobile ? "（手机端在浏览器点击同意后若未自动跳转，请切回本应用；也可点「复制授权链接」在常用浏览器打开。）" : ""}'
                          : 'Setup: Enable Google Drive API in Google Cloud Console → Create a Desktop app OAuth 2.0 Client → Paste Client ID (& Secret) and click Connect. Images save to ${drive.folderPath}/ and config syncs in hidden appDataFolder.${DesktopPlatform.isMobile ? " (On mobile, switch back to this app after approving in the browser, or tap Copy Auth Link.)" : ""}',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(height: 1.45),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _driveClientIdCtrl,
                    decoration: InputDecoration(
                      labelText: zh ? 'Google OAuth 客户端 ID' : 'OAuth Client ID',
                      hintText: 'xxxxxxxx.apps.googleusercontent.com',
                    ),
                  ),
                  const SizedBox(height: 10),
                  ResponsivePair(
                    minRowWidth: 440,
                    spacing: 10,
                    firstFlex: 2,
                    secondFlex: 1,
                    first: TextField(
                      controller: _driveClientSecretCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: zh
                            ? '客户端密钥 Client Secret（桌面应用必填）'
                            : 'Client Secret (Desktop OAuth)',
                        hintText: 'GOCSPX-...',
                      ),
                    ),
                    second: TextField(
                      controller: _driveFolderCtrl,
                      decoration: InputDecoration(
                        labelText: zh ? '云端根目录名' : 'Drive Folder',
                        hintText: 'NovelAI',
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (c.isConnectingDrive &&
                          c.pendingDriveAuthUrl != null) ...[
                        OutlinedButton.icon(
                          onPressed: () async {
                            final url = c.pendingDriveAuthUrl;
                            if (url == null) return;
                            await Clipboard.setData(ClipboardData(text: url));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  zh ? '已复制授权链接，请粘贴到浏览器地址栏打开' : 'Authorization URL copied. Open it in your browser.',
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 15),
                          label: Text(zh ? '复制授权链接' : 'Copy Auth Link'),
                        ),
                        TextButton(
                          onPressed: c.cancelDriveConnect,
                          child: Text(zh ? '取消' : 'Cancel'),
                        ),
                      ],
                      FilledButton.icon(
                        onPressed: c.isConnectingDrive
                            ? null
                            : () async {
                                c.updateDriveConfig(
                                  drive.copyWith(
                                    clientId: _driveClientIdCtrl.text.trim(),
                                    clientSecret: _driveClientSecretCtrl.text
                                        .trim(),
                                    rootFolderName:
                                        _driveFolderCtrl.text.trim().isEmpty
                                        ? 'NovelAI'
                                        : _driveFolderCtrl.text.trim(),
                                  ),
                                );
                                try {
                                  final ok = await c.connectGoogleDrive(
                                    autoSyncAfter: false,
                                  );
                                  if (!ok || !context.mounted) return;
                                  _driveFolderCtrl.text =
                                      c.drive.rootFolderName;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        zh
                                            ? 'Google Drive 已连接！'
                                            : 'Google Drive connected!',
                                      ),
                                    ),
                                  );
                                  if (c.drive.syncConfig || c.drive.syncStats) {
                                    await c.syncGoogleDriveNow(
                                      resolveDetails: _resolveDetails,
                                    );
                                  }
                                } catch (e) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())),
                                  );
                                }
                              },
                        icon: c.isConnectingDrive
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cloud_done_outlined, size: 16),
                        label: Text(
                          c.isConnectingDrive
                              ? (zh ? '等待浏览器授权...' : 'Waiting for browser...')
                              : (zh
                                    ? '连接 Google Drive'
                                    : 'Connect Google Drive'),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                if (!drive.hasAppDataScope) ...[
                  Container(
                    padding: const EdgeInsets.all(11),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: const Color(0x22F59E0B),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: const Color(0x66F59E0B)),
                    ),
                    child: ResponsivePair(
                      minRowWidth: 440,
                      first: Row(
                        children: [
                          const Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: Color(0xFFF59E0B),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              zh
                                  ? '当前授权缺少 drive.appdata 权限，无法读写隐藏配置目录（appDataFolder）。点击「重新授权」一次即可启用无感配置同步。'
                                  : 'Current authorization is missing drive.appdata scope required for hidden appDataFolder config sync. Re-authorize once to enable it.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                      second: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          FilledButton(
                            onPressed: c.isConnectingDrive
                                ? null
                                : () async {
                                    try {
                                      final ok = await c.connectGoogleDrive(
                                        autoSyncAfter: false,
                                      );
                                      if (!ok || !context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                zh ? '权限已更新，正在同步隐藏配置目录...' : 'Scope updated & syncing appDataFolder...',
                                              ),
                                            ),
                                          );
                                      if (c.drive.syncConfig ||
                                          c.drive.syncStats) {
                                        await c.syncGoogleDriveNow(
                                          resolveDetails: _resolveDetails,
                                        );
                                      }
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(content: Text(e.toString())),
                                      );
                                    }
                                  },
                            child: Text(zh ? '重新授权' : 'Re-authorize'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (c.isConnectingDrive && c.pendingDriveAuthUrl != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () async {
                                final url = c.pendingDriveAuthUrl;
                                if (url == null) return;
                                await Clipboard.setData(
                                  ClipboardData(text: url),
                                );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      zh
                                          ? '已复制授权链接，请粘贴到浏览器地址栏打开'
                                          : 'Authorization URL copied.',
                                    ),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 15),
                              label: Text(zh ? '复制授权链接' : 'Copy Auth Link'),
                            ),
                            TextButton(
                              onPressed: c.cancelDriveConnect,
                              child: Text(zh ? '取消' : 'Cancel'),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
                if (c.legacyDriveFolders.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(11),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: palette.accentSoft,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primary
                            .withValues(alpha: 0.35),
                      ),
                    ),
                    child: ResponsivePair(
                      minRowWidth: 440,
                      first: Row(
                        children: [
                          Icon(
                            Icons.drive_file_move_outlined,
                            size: 18,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              zh
                                  ? '发现 ${c.legacyDriveFolders.length} 个旧版账号子目录/重复目录（${c.legacyDriveFolders.map((f) => f.name).join('、')}）。可一键将里面的图片与同步文件直接归并到「${drive.folderPath}/」根目录（云端原地移动，不覆盖重名文件，迁移后空目录自动移入 Drive 回收站）。'
                                  : 'Found ${c.legacyDriveFolders.length} legacy folders (${c.legacyDriveFolders.map((f) => f.name).join(', ')}). Consolidate all files & subfolders into "${drive.folderPath}/" safely.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                      second: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          FilledButton.icon(
                            onPressed: c.isMigratingDrive || c.isSyncingDrive
                                ? null
                                : () async {
                                    try {
                                      final r = await c
                                          .migrateLegacyDriveFolders();
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            zh
                                                ? '迁移完成：移动 ${r.movedFiles} 个文件、${r.movedFolders} 个目录，合并 ${r.mergedFolders} 个重名目录'
                                                : 'Migrated ${r.movedFiles} files and ${r.movedFolders} folders (${r.mergedFolders} merged)',
                                          ),
                                        ),
                                      );
                                      if (c.drive.syncConfig ||
                                          c.drive.syncStats) {
                                        await c.syncGoogleDriveNow(
                                          resolveDetails: _resolveDetails,
                                        );
                                      }
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(content: Text(e.toString())),
                                      );
                                    }
                                  },
                            icon: c.isMigratingDrive
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.drive_file_move_rounded,
                                    size: 16,
                                  ),
                            label: Text(
                              c.isMigratingDrive
                                  ? (zh ? '迁移中...' : 'Migrating...')
                                  : (zh
                                        ? '一键迁移到 ${drive.folderPath}/'
                                        : 'Migrate Now'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.elevatedBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: ResponsivePair(
                    minRowWidth: 650,
                    first: Row(
                      children: [
                        const Icon(
                          Icons.cloud_done_rounded,
                          color: Color(0xFF4ADE80),
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 3,
                                children: [
                                  if (drive.accountName.isNotEmpty)
                                    Text(
                                      drive.accountName,
                                      style: accountStyle,
                                    ),
                                  if (drive.accountEmail.isNotEmpty)
                                    Text(
                                      '(${drive.accountEmail})',
                                      style: accountStyle,
                                    ),
                                ],
                              ),
                              Text(
                                '${zh ? '云端目录：' : 'Folder: '}${drive.folderPath}/ · ${zh ? '上次同步：' : 'Last sync: '}$lastSyncStr · ${zh ? '云图' : 'Cloud'} ${c.cloudImages.length}',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: palette.mutedText),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    second: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        OutlinedButton.icon(
                          onPressed:
                              c.isScanningLegacyDrive || c.isMigratingDrive
                              ? null
                              : () async {
                                  try {
                                    final found = await c
                                        .scanLegacyDriveFolders();
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          found.isEmpty
                                              ? (zh
                                                    ? '未发现旧版账号目录，云端目录已整洁'
                                                    : 'No legacy folders found')
                                              : (zh
                                                    ? '扫描到 ${found.length} 个旧目录，请点击上方「一键迁移」合并'
                                                    : 'Found ${found.length} legacy folders to migrate'),
                                        ),
                                      ),
                                    );
                                  } catch (e) {
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(e.toString())),
                                    );
                                  }
                                },
                          icon: c.isScanningLegacyDrive
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.drive_file_move_outlined,
                                  size: 15,
                                ),
                          label: Text(zh ? '检查旧目录' : 'Scan Legacy'),
                        ),
                        OutlinedButton.icon(
                          onPressed:
                              c.isSyncingDrive ||
                                  c.isMigratingDrive ||
                                  c.isConnectingDrive
                              ? null
                              : () async {
                                  final restored = await showDialog<bool>(
                                    context: context,
                                    builder: (_) => DriveHistoryDialog(
                                      controller: c,
                                      zh: zh,
                                    ),
                                  );
                                  if (!context.mounted || restored != true) {
                                    return;
                                  }
                                  showStudioFeedback(
                                    context,
                                    zh ? '已恢复到本地，自动同步已暂停。检查后可手动同步。' : 'Restored locally. Auto-sync is paused. Review the changes, then sync manually.',
                                  );
                                },
                          icon: const Icon(Icons.history_rounded, size: 16),
                          label: Text(zh ? '同步历史' : 'Sync history'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: canSyncDrive(c)
                              ? () => syncDriveNow(context, c)
                              : null,
                          icon: c.isSyncingDrive
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.sync_rounded, size: 16),
                          label: Text(
                            c.isSyncingDrive
                                ? (zh ? '同步中...' : 'Syncing...')
                                : (zh ? '立即同步 Drive' : 'Sync Now'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                StudioSwitchRow(
                  label: zh
                      ? '生图后自动直传原图到 Google Drive'
                      : 'Auto-upload PNGs to Google Drive',
                  subtitle: zh
                      ? '与本地存图独立开关，可同时开启双备份'
                      : 'Runs in background alongside local auto-save',
                  value: drive.uploadImages,
                  onChanged: (v) =>
                      c.updateDriveConfig(drive.copyWith(uploadImages: v)),
                ),
                StudioSwitchRow(
                  label: zh ? '同步词库、预设、故事与画廊分类' : 'Sync library, presets, stories and gallery collections',
                  subtitle: zh
                      ? '故事按章节合并，封面和插图原图随故事同步，无需开启生图直传。含生成默认值、费用确认和快捷键，兼容 Chrome 插件。阅读位置、窗口、自启、缓存、通知、恢复草稿和凭据仅保留在本机。'
                      : 'Stories merge by chapter, including covers and original illustrations even when PNG auto-upload is off. Includes generation defaults, cost confirmation and shortcuts. Reading positions, window, startup, cache, notification, crash recovery and credentials stay local.',
                  value: drive.syncConfig,
                  onChanged: (v) =>
                      c.updateDriveConfig(drive.copyWith(syncConfig: v)),
                ),
                StudioSwitchRow(
                  label: zh ? '跨设备同步生图用量统计' : 'Sync usage statistics',
                  value: drive.syncStats,
                  onChanged: (v) =>
                      c.updateDriveConfig(drive.copyWith(syncStats: v)),
                ),
                StudioSwitchRow(
                  label: zh ? '修改后自动同步配置' : 'Auto-sync changes',
                  subtitle: zh
                      ? '启动或登录时自动拉取，本地修改约 3 秒防抖合并后同步至隐藏目录 appDataFolder'
                      : 'Pulls on launch/sign-in and debounces local changes (~3s) to appDataFolder',
                  value: drive.autoSync,
                  onChanged: (v) =>
                      c.updateDriveConfig(drive.copyWith(autoSync: v)),
                ),
                const SizedBox(height: 10),
                Text(
                  zh ? '同步冲突处理' : 'Sync conflicts',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                StudioSegment<DriveConflictPolicy>(
                  items: DriveConflictPolicy.values
                      .map(
                        (p) =>
                            (value: p, label: _policyLabel(p, zh), icon: null),
                      )
                      .toList(),
                  selected: drive.conflictPolicy,
                  onChanged: (p) => c.updateDriveConfig(
                    c.drive.copyWith(
                      conflictPolicy: p,
                      resolvedConflictHash: '',
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  drive.conflictPolicy == DriveConflictPolicy.ask
                      ? (zh
                            ? '以上次同步为基准，自动合并互不冲突的修改。遇到冲突时暂停，点击「立即同步 Drive」逐条对比并选择。'
                            : 'Non-conflicting changes merge automatically. If sync pauses, choose Sync Now to compare conflicting versions.')
                      : (zh
                            ? '手动与后台同步都按此规则处理。选择「保留本地」时不会导入云端独有的空分类。'
                            : 'This setting applies to manual and automatic sync. Keep local skips remote-only empty categories.'),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: palette.mutedText),
                ),
              ],
              if (c.driveStatusMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  c.driveStatusMessage!,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: palette.mutedText),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  void _showProfileChanged(bool zh) {
    showStudioFeedback(
      context,
      zh
          ? '接口配置已变更或删除，请重新选择'
          : 'The provider changed or was removed. Select it again.',
    );
  }

  Future<void> _confirmDeleteAiProfile(
    AppController c,
    AiProfile profile,
    bool zh,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '删除 AI 接口？' : 'Delete AI provider?'),
        content: Text(
          zh
              ? '将删除「${profile.name}」的本地配置和已保存的 API Key。'
              : 'Remove “${profile.name}” and its saved API key from this device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '确认删除' : 'Delete'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || c != widget.controller) return;
    if (!c.aiProfiles.contains(profile)) {
      _showProfileChanged(zh);
      return;
    }
    c.deleteAiProfile(profile.id);
  }

  Widget _aiProfileRow(AppController c, AiProfile profile, bool zh) {
    void act(String action) {
      if (!mounted || c != widget.controller) return;
      if (!c.aiProfiles.contains(profile)) {
        _showProfileChanged(zh);
        return;
      }
      switch (action) {
        case 'select':
          c.selectAiProfile(profile.id);
        case 'edit':
          _openAiProfileEditor(existing: profile);
        case 'delete':
          _confirmDeleteAiProfile(c, profile, zh);
      }
    }

    return ActionMenuRegion(
      key: ValueKey(profile.id),
      builder: (menuKey) => ResponsivePair(
        minRowWidth: 400,
        spacing: 4,
        first: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Radio<String>(value: profile.id),
          title: Text('${profile.name} (${profile.model})'),
          subtitle: Text(
            '${zh ? profile.protocol.zhLabel : profile.protocol.enLabel} · ${profile.baseUrl}',
          ),
        ),
        second: Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          children: [
            IconButton(
              tooltip: zh ? '编辑接口' : 'Edit provider',
              icon: const Icon(Icons.edit_outlined, size: 18),
              onPressed: () => act('edit'),
            ),
            IconButton(
              tooltip: zh ? '删除接口' : 'Delete provider',
              icon: const Icon(Icons.delete_outline, size: 18),
              onPressed: () => act('delete'),
            ),
            PopupMenuButton<String>(
              key: menuKey,
              tooltip: zh ? '接口操作' : 'Provider actions',
              icon: const Icon(Icons.more_horiz_rounded, size: 18),
              onSelected: act,
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  value: 'select',
                  enabled: c.activeAiProfile?.id != profile.id,
                  child: Text(zh ? '设为当前接口' : 'Set as active provider'),
                ),
                PopupMenuItem(
                  value: 'edit',
                  child: Text(zh ? '编辑接口' : 'Edit provider'),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: Text(
                    zh ? '删除接口' : 'Delete provider',
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAiTab(BuildContext context, AppController c, bool zh) {
    return SectionCard(
      title: zh ? 'AI 自然语言转提示词接口' : 'AI Prompt Converter Providers',
      subtitle: zh
          ? '支持 OpenAI 兼容协议（DeepSeek / OpenAI / Grok / OpenRouter / 硅基流动 / 本地 Ollama）、Gemini 原生与 Claude 原生'
          : 'Supports OpenAI-compatible (DeepSeek, OpenAI, Grok, Ollama), Gemini, and Claude',
      trailing: FilledButton.icon(
        onPressed: () => _openAiProfileEditor(),
        icon: const Icon(Icons.add_rounded, size: 16),
        label: Text(zh ? '新增接口' : 'Add Provider'),
      ),
      child: c.aiProfiles.isEmpty
          ? Text(
              zh
                  ? '尚未添加 AI 接口。点击右上角「新增接口」即可通过一键模板快速配置。'
                  : 'No AI providers configured yet.',
            )
          : RadioGroup<String>(
              groupValue: c.activeAiProfile?.id,
              onChanged: (v) {
                if (v != null) c.selectAiProfile(v);
              },
              child: Column(
                children: [
                  for (final p in c.aiProfiles) ...[
                    _aiProfileRow(c, p, zh),
                    const Divider(),
                  ],
                ],
              ),
            ),
    );
  }

  Future<void> _testProxyConnectivity(AppController c, bool zh) async {
    if (_testingProxy) return;
    if (c.proxy.mode == ProxyMode.custom) {
      try {
        NetworkProxyManager.parseProxyEndpoint(_proxyUrlCtrl.text);
        c.updateProxyConfig(
          c.proxy.copyWith(
            customUrl: _proxyUrlCtrl.text.trim(),
            bypassHosts: _proxyBypassCtrl.text.trim().isEmpty
                ? NetworkProxyConfig.defaultBypassHosts
                : _proxyBypassCtrl.text.trim(),
          ),
        );
      } on FormatException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
        return;
      }
    }
    setState(() {
      _testingProxy = true;
      _proxyTestResult = null;
    });
    final testedConfig = c.proxy;
    final res = await NetworkProxyManager.testConnectivity();
    if (!mounted) return;
    setState(() {
      _testingProxy = false;
      if (!identical(c.proxy, testedConfig)) return;
      _proxyTestResult = res.ok
          ? (zh
                ? '连通成功（${res.elapsedMs}ms · ${res.detail} · 路由：${res.route}）'
                : 'Connected (${res.elapsedMs}ms · ${res.detail} · Route: ${res.route})')
          : (zh
                ? '连接失败（${res.elapsedMs}ms · 路由：${res.route}）：${res.detail}'
                : 'Failed (${res.elapsedMs}ms · Route: ${res.route}): ${res.detail}');
    });
  }

  Widget _buildBackupTab(BuildContext context, AppController c, bool zh) {
    final palette = StudioPalette.of(context);
    final proxy = c.proxy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: zh ? '网络代理（全局生效）' : 'Network Proxy (Global)',
          subtitle: zh
              ? '自动读取 macOS / Windows 系统代理，或手动指定 HTTP/混合代理端口；对 NovelAI、Google Drive、AI 转换与自动更新全局生效'
              : 'Follows macOS / Windows system proxy or a custom HTTP/mixed proxy for NovelAI, Google Drive, AI, and updates',
          trailing: Wrap(
            spacing: 6,
            children: [
              if (proxy.mode == ProxyMode.system)
                OutlinedButton.icon(
                  onPressed: () async {
                    await c.refreshSystemProxy();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          NetworkProxyManager.activeRouteSummary(zh: zh),
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: Text(zh ? '刷新系统代理' : 'Refresh OS Proxy'),
                ),
              FilledButton.tonalIcon(
                onPressed: _testingProxy
                    ? null
                    : () => _testProxyConnectivity(c, zh),
                icon: _testingProxy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.speed_rounded, size: 15),
                label: Text(
                  _testingProxy
                      ? (zh ? '测试中...' : 'Testing...')
                      : (zh ? '测试代理连通' : 'Test Proxy'),
                ),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StudioSegment<ProxyMode>(
                items: [
                  (
                    value: ProxyMode.system,
                    icon: Icons.laptop_mac_rounded,
                    label: zh ? '跟随系统代理' : 'System Proxy',
                  ),
                  (
                    value: ProxyMode.custom,
                    icon: Icons.tune_rounded,
                    label: zh ? '自定义代理' : 'Custom Proxy',
                  ),
                  (
                    value: ProxyMode.direct,
                    icon: Icons.bolt_rounded,
                    label: zh ? '直连（关闭代理）' : 'Direct',
                  ),
                ],
                selected: proxy.mode,
                onChanged: (mode) {
                  setState(() => _proxyTestResult = null);
                  c.updateProxyConfig(proxy.copyWith(mode: mode));
                },
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: palette.elevatedBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: palette.hairline),
                ),
                child: Row(
                  children: [
                    Icon(
                      proxy.mode == ProxyMode.direct
                          ? Icons.link_off_rounded
                          : Icons.vpn_lock_rounded,
                      size: 16,
                      color: palette.mutedText,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${zh ? '当前状态：' : 'Active: '}${NetworkProxyManager.activeRouteSummary(zh: zh)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
              if (proxy.mode == ProxyMode.custom) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _proxyUrlCtrl,
                  decoration: InputDecoration(
                    labelText: zh ? 'HTTP / 混合代理地址' : 'HTTP / Mixed Proxy URL',
                    hintText: 'http://127.0.0.1:7890',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in const [
                      ('Clash 7890', 'http://127.0.0.1:7890'),
                      ('Clash Verge 7897', 'http://127.0.0.1:7897'),
                      ('v2rayN 10809', 'http://127.0.0.1:10809'),
                      ('Surge 6152', 'http://127.0.0.1:6152'),
                    ])
                      ActionChip(
                        label: Text(
                          preset.$1,
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () {
                          setState(() => _proxyUrlCtrl.text = preset.$2);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _proxyBypassCtrl,
                  decoration: InputDecoration(
                    labelText: zh ? '绕过代理的主机（逗号分隔，本机回环始终直连）' : 'Bypass hosts (comma-separated; loopback always direct)',
                    hintText: NetworkProxyConfig.defaultBypassHosts,
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () {
                      try {
                        NetworkProxyManager.parseProxyEndpoint(
                          _proxyUrlCtrl.text,
                        );
                        c.updateProxyConfig(
                          proxy.copyWith(
                            mode: ProxyMode.custom,
                            customUrl: _proxyUrlCtrl.text.trim(),
                            bypassHosts: _proxyBypassCtrl.text.trim().isEmpty
                                ? NetworkProxyConfig.defaultBypassHosts
                                : _proxyBypassCtrl.text.trim(),
                          ),
                        );
                        setState(() => _proxyTestResult = null);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              zh ? '自定义代理已保存并立即生效' : 'Custom proxy saved',
                            ),
                          ),
                        );
                      } on FormatException catch (e) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    },
                    child: Text(zh ? '保存代理配置' : 'Save Proxy'),
                  ),
                ),
              ],
              if (_proxyTestResult != null) ...[
                const SizedBox(height: 8),
                Text(
                  _proxyTestResult!,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: palette.mutedText),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: zh ? '便携备份与 Chrome 助手迁移' : 'Portable Backup & Migration',
          subtitle: zh
              ? '配置和故事分别导出。故事包含章节与快照，不含原图、本机脚本与阅读进度。原图可用 EPUB 携带。仍可导入旧版合并备份和 Chrome 助手 JSON。凭据请单独加密迁移。'
              : 'Export settings and stories separately. Stories include chapters and snapshots, excluding images, local scripts and reading positions. Use EPUB for images. Older combined and Chrome backups still import. Transfer credentials separately.',
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: _importBackup,
                icon: const Icon(Icons.file_upload_outlined, size: 18),
                label: Text(zh ? '导入备份 JSON（文件）' : 'Import Backup JSON'),
              ),
              OutlinedButton.icon(
                onPressed: _importBackupFromPaste,
                icon: const Icon(Icons.content_paste_rounded, size: 17),
                label: Text(zh ? '粘贴 JSON 导入' : 'Paste JSON'),
              ),
              OutlinedButton.icon(
                onPressed: _exportBackup,
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: Text(zh ? '导出配置备份 JSON' : 'Export Settings JSON'),
              ),
              OutlinedButton.icon(
                onPressed: () => _exportBackup(stories: true),
                icon: const Icon(Icons.menu_book_outlined, size: 18),
                label: Text(zh ? '导出故事备份 JSON' : 'Export Stories JSON'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        StorageCard(key: ObjectKey(c), controller: c),
        const SizedBox(height: 16),
        CredentialCard(controller: c),
        const SizedBox(height: 16),
        SectionCard(
          title: zh ? 'NovelAI 接口地址（高级 / 反代）' : 'NovelAI Endpoints (Advanced)',
          subtitle: zh
              ? '默认直连官方接口；如需自定义反代地址可在此覆盖'
              : 'Override API & Image endpoints for custom relays if needed',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _apiBaseCtrl,
                decoration: InputDecoration(
                  labelText: zh
                      ? '认证 / 订阅 API 地址'
                      : 'Auth / Subscription API Base URL',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _imageBaseCtrl,
                decoration: InputDecoration(
                  labelText: zh ? '生图 API 地址' : 'Image Generation API Base URL',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _textBaseCtrl,
                decoration: InputDecoration(
                  labelText: zh ? '写文 API 地址' : 'Text Generation API Base URL',
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _apiBaseCtrl.text =
                            NovelAiAuthService.defaultApiBaseUrl;
                        _imageBaseCtrl.text =
                            NovelAiImageService.defaultImageBaseUrl;
                        _textBaseCtrl.text =
                            NovelAiTextService.defaultTextBaseUrl;
                      });
                    },
                    child: Text(zh ? '恢复官方地址' : 'Restore Defaults'),
                  ),
                  FilledButton.tonal(
                    onPressed: () {
                      for (final raw in [
                        _apiBaseCtrl.text.trim(),
                        _imageBaseCtrl.text.trim(),
                        _textBaseCtrl.text.trim(),
                      ]) {
                        final uri = Uri.tryParse(raw);
                        if (uri == null ||
                            (uri.scheme != 'https' && uri.scheme != 'http') ||
                            uri.host.isEmpty) {
                          showStudioFeedback(
                            context,
                            zh ? '接口地址格式无效，请填写完整的 http/https URL' : 'Invalid endpoint URL. Use a full http/https URL.',
                          );
                          return;
                        }
                      }
                      c.updateEndpoints(
                        apiUrl: _apiBaseCtrl.text,
                        imageUrl: _imageBaseCtrl.text,
                        textUrl: _textBaseCtrl.text,
                      );
                      showStudioFeedback(
                        context,
                        zh ? '接口地址已更新' : 'Endpoints updated',
                      );
                    },
                    child: Text(zh ? '保存接口地址' : 'Save Endpoints'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
