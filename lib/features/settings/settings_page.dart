import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/ai_models.dart';
import '../../core/services/image_archive.dart';
import '../../core/services/platform_opener.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/section_card.dart';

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
  late final TextEditingController _apiBaseCtrl;
  late final TextEditingController _imageBaseCtrl;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    _dirTemplateCtrl = TextEditingController(text: c.archive.dirTemplate);
    _fileTemplateCtrl = TextEditingController(text: c.archive.fileTemplate);
    _apiBaseCtrl = TextEditingController(text: c.apiBaseUrl);
    _imageBaseCtrl = TextEditingController(text: c.imageBaseUrl);
  }

  @override
  void dispose() {
    _dirTemplateCtrl.dispose();
    _fileTemplateCtrl.dispose();
    _apiBaseCtrl.dispose();
    _imageBaseCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickSaveFolder() async {
    final path = await getDirectoryPath();
    if (path == null) return;
    widget.controller.updateArchiveConfig(
      widget.controller.archive.copyWith(saveRootDir: path),
    );
  }

  Future<void> _exportBackup() async {
    final zh = widget.controller.strings.zh;
    final location = await getSaveLocation(
      suggestedName:
          'NovelAI-Desktop-backup-${DateTime.now().millisecondsSinceEpoch}.json',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'JSON', extensions: ['json']),
      ],
    );
    if (location == null) return;
    final jsonText = widget.controller.exportBackupJson();
    await File(location.path).writeAsString(jsonText, flush: true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          zh
              ? '备份已导出至 ${location.path}（不包含任何密码或 API Key）'
              : 'Backup exported to ${location.path}',
        ),
      ),
    );
  }

  Future<void> _importBackup() async {
    final zh = widget.controller.strings.zh;
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'JSON', extensions: ['json']),
      ],
    );
    if (file == null) return;
    try {
      final raw = await File(file.path).readAsString();
      final summary = widget.controller.importBackupJson(raw);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '导入成功（来源 ${summary.sourceKind}）：预设 ${summary.importedPresets} 套，词块 ${summary.importedSnippets} 条，统计 ${summary.importedEvents} 批'
                : 'Imported ${summary.importedPresets} presets, ${summary.importedSnippets} snippets, ${summary.importedEvents} events',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _openAiProfileEditor({AiProfile? existing}) async {
    final zh = widget.controller.strings.zh;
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
    String? statusMsg;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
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
                                statusMsg = null;
                              });
                            },
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: nameCtrl,
                          decoration: InputDecoration(
                            labelText: zh ? '配置名称' : 'Name',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<AiProtocol>(
                          initialValue: protocol,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: zh ? '协议' : 'Protocol',
                          ),
                          items: AiProtocol.values
                              .map(
                                (p) => DropdownMenuItem(
                                  value: p,
                                  child: Text(zh ? p.zhLabel : p.enLabel),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setS(() => protocol = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: baseUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Base URL',
                      hintText: 'https://api.openai.com/v1',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: modelCtrl,
                          decoration: InputDecoration(
                            labelText: zh ? '模型名称' : 'Model',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: fetching
                            ? null
                            : () async {
                                setS(() {
                                  fetching = true;
                                  statusMsg = null;
                                });
                                try {
                                  final tmp = AiProfile(
                                    id: '',
                                    name: nameCtrl.text,
                                    protocol: protocol,
                                    baseUrl: baseUrlCtrl.text,
                                    model: modelCtrl.text,
                                    apiKey: keyCtrl.text,
                                  );
                                  final list = await widget.controller
                                      .fetchAiModels(tmp);
                                  setS(() {
                                    fetchedModels = list;
                                    statusMsg = zh
                                        ? '拉取成功：共 ${list.length} 个模型'
                                        : 'Fetched ${list.length} models';
                                  });
                                } catch (e) {
                                  setS(() => statusMsg = e.toString());
                                } finally {
                                  setS(() => fetching = false);
                                }
                              },
                        child: Text(
                          fetching
                              ? (zh ? '拉取中...' : 'Loading...')
                              : (zh ? '拉取模型' : 'Fetch Models'),
                        ),
                      ),
                    ],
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
                          .take(80)
                          .map(
                            (m) => DropdownMenuItem(value: m, child: Text(m)),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setS(() => modelCtrl.text = v);
                      },
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: keyCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'API Key',
                      hintText: baseUrlCtrl.text.contains('x.ai')
                          ? 'xai-...'
                          : 'sk-... (Ollama 可留空)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: testing
                            ? null
                            : () async {
                                setS(() {
                                  testing = true;
                                  statusMsg = null;
                                });
                                try {
                                  final tmp = AiProfile(
                                    id: '',
                                    name: nameCtrl.text,
                                    protocol: protocol,
                                    baseUrl: baseUrlCtrl.text,
                                    model: modelCtrl.text,
                                    apiKey: keyCtrl.text,
                                  );
                                  final msg = await widget.controller
                                      .testAiProfile(tmp);
                                  setS(() => statusMsg = msg);
                                } catch (e) {
                                  setS(() => statusMsg = e.toString());
                                } finally {
                                  setS(() => testing = false);
                                }
                              },
                        icon: const Icon(Icons.network_check_rounded, size: 16),
                        label: Text(
                          testing
                              ? (zh ? '测试中...' : 'Testing...')
                              : (zh ? '测试连接' : 'Test Connection'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (statusMsg != null)
                        Expanded(
                          child: Text(
                            statusMsg!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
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

    if (saved == true) {
      widget.controller.upsertAiProfile(
        AiProfile(
          id: existing?.id ?? '',
          name: nameCtrl.text.trim(),
          protocol: protocol,
          baseUrl: baseUrlCtrl.text.trim(),
          model: modelCtrl.text.trim(),
          apiKey: keyCtrl.text.trim(),
        ),
      );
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
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: colorScheme.surfaceContainerLow,
          child: SegmentedButton<int>(
            segments: [
              ButtonSegment(
                value: 0,
                icon: const Icon(Icons.palette_outlined, size: 16),
                label: Text(zh ? '外观与语言' : 'Appearance'),
              ),
              ButtonSegment(
                value: 1,
                icon: const Icon(Icons.save_alt_rounded, size: 16),
                label: Text(zh ? '自动存图' : 'Auto-Save'),
              ),
              ButtonSegment(
                value: 2,
                icon: const Icon(Icons.smart_toy_outlined, size: 16),
                label: Text(zh ? 'AI 接口' : 'AI Providers'),
              ),
              ButtonSegment(
                value: 3,
                icon: const Icon(Icons.import_export_rounded, size: 16),
                label: Text(zh ? '接口与迁移' : 'Endpoints & Backup'),
              ),
            ],
            selected: {_section},
            onSelectionChanged: (s) => setState(() => _section = s.first),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: switch (_section) {
              0 => _buildAppearanceTab(context, c, zh),
              1 => _buildArchiveTab(context, c, zh),
              2 => _buildAiTab(context, c, zh),
              _ => _buildBackupTab(context, c, zh),
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAppearanceTab(BuildContext context, AppController c, bool zh) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;

    return SectionCard(
      title: zh ? '界面主题与语言' : 'Theme & Language',
      subtitle: zh
          ? '内置 5 套现代精调主题（支持深/浅多色域），以及即时中英文切换'
          : '5 curated modern studio themes and instant Chinese / English UI',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            zh ? '精选主题（点击实时切换）' : 'Studio Theme Presets',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: AppThemePreset.values.map((preset) {
              final selected = c.themePreset == preset;
              return GestureDetector(
                onTap: () => c.setThemePreset(preset),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 178,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: selected ? palette.accentSoft : palette.elevatedBg,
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
          ),
          const SizedBox(height: 18),
          Text(
            zh ? '界面语言' : 'Interface Language',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          SegmentedButton<AppLanguage>(
            segments: AppLanguage.values
                .map((l) => ButtonSegment(value: l, label: Text(l.label)))
                .toList(),
            selected: {c.language},
            onSelectionChanged: (s) => c.setLanguage(s.first),
          ),
          const SizedBox(height: 14),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(zh ? '宽屏下展开左侧导航栏' : 'Expand sidebar on wide windows'),
            value: c.sidebarExpanded,
            onChanged: c.setSidebarExpanded,
          ),
        ],
      ),
    );
  }

  Widget _buildArchiveTab(BuildContext context, AppController c, bool zh) {
    final preview = ImageArchiveService.buildRelativePath(
      dirTemplate: _dirTemplateCtrl.text,
      fileTemplate: _fileTemplateCtrl.text,
      when: DateTime.now(),
      presetName: c.activePresetName.isEmpty ? '默认' : c.activePresetName,
      batchId: 'a1b2c3d4e5',
      index: 0,
      seed: 1234567890,
    );

    return SectionCard(
      title: zh ? '自动本地存图规则' : 'Automatic Local Image Saving',
      subtitle: zh ? '每次生图完成后自动逐字节保留完整 NovelAI PNG 元数据并写入本地磁盘' : 'Saves original PNGs with full NovelAI metadata automatically after each generation',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(zh ? '生图后自动保存原图到本地' : 'Auto-save generated PNGs'),
            value: c.archive.autoSave,
            onChanged: (v) =>
                c.updateArchiveConfig(c.archive.copyWith(autoSave: v)),
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.folder_outlined),
            title: Text(zh ? '本地存图根目录' : 'Save Root Directory'),
            subtitle: Text(c.effectiveSaveRootDir),
            trailing: Wrap(
              spacing: 8,
              children: [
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
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _dirTemplateCtrl,
                  decoration: InputDecoration(
                    labelText: zh ? '子目录模板' : 'Subfolder Template',
                    helperText: '{date}, {preset}, {id}',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _fileTemplateCtrl,
                  decoration: InputDecoration(
                    labelText: zh ? '文件名模板' : 'Filename Template',
                    helperText: '{time}, {seed}, {index}, {preset}',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${zh ? '保存路径预览：' : 'Path preview: '}$preview',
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
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Radio<String>(value: p.id),
                      title: Text('${p.name} (${p.model})'),
                      subtitle: Text(
                        '${zh ? p.protocol.zhLabel : p.protocol.enLabel} · ${p.baseUrl}',
                      ),
                      trailing: Wrap(
                        spacing: 4,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            onPressed: () => _openAiProfileEditor(existing: p),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () => c.deleteAiProfile(p.id),
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildBackupTab(BuildContext context, AppController c, bool zh) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: zh ? '便携备份与 Chrome 助手迁移' : 'Portable Backup & Migration',
          subtitle: zh
              ? '完全兼容 novelai-chrome-assistant 导出的 JSON 备份，可一键将 Chrome 插件里的预设、词块与统计迁移到桌面端（导出不含任何密码或 API Key）'
              : 'Compatible with novelai-chrome-assistant JSON backups. Exports never include secrets.',
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: _importBackup,
                icon: const Icon(Icons.file_upload_outlined, size: 18),
                label: Text(
                  zh ? '导入备份 JSON（支持 Chrome 插件）' : 'Import Backup JSON',
                ),
              ),
              OutlinedButton.icon(
                onPressed: _exportBackup,
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: Text(zh ? '导出当前备份 JSON' : 'Export Backup JSON'),
              ),
            ],
          ),
        ),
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
                decoration: const InputDecoration(
                  labelText: 'Auth / Subscription API Base URL',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _imageBaseCtrl,
                decoration: const InputDecoration(
                  labelText: 'Image Generation API Base URL',
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  onPressed: () {
                    c.updateEndpoints(
                      apiUrl: _apiBaseCtrl.text,
                      imageUrl: _imageBaseCtrl.text,
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(zh ? '接口地址已更新' : 'Endpoints updated'),
                      ),
                    );
                  },
                  child: Text(zh ? '保存接口地址' : 'Save Endpoints'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
