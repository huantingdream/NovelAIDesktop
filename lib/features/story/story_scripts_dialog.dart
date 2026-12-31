import 'dart:convert';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../app/app_controller.dart';
import '../../core/models/story_script.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/image_archive.dart';
import '../../core/services/story_script_runner.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

const _scriptFiles = XTypeGroup(
  label: 'NovelAI Script',
  extensions: ['naiscript'],
  mimeTypes: [
    'application/octet-stream',
    'text/plain',
    'application/typescript',
  ],
  uniformTypeIdentifiers: ['public.data', 'public.plain-text'],
);
const _example =
    """api.v1.hooks.register('onResponse', ({text}: {text: string[]}) => ({
  text: text.map(t => t.replace(/。。。/g, '……'))
}));""";
const _hooks =
    'onScriptsLoaded · onTextAdventureInput · onGenerationRequested · '
    'onDocumentConvertedToText · onBeforeContextBuild · onContextBuilt · '
    'onResponse · onGenerationEnd';

Future<void> showStoryScripts(BuildContext context, AppController controller) =>
    showDialog<void>(context: context, builder: (_) => _Scripts(controller));

class _Scripts extends StatefulWidget {
  const _Scripts(this.controller);
  final AppController controller;
  @override
  State<_Scripts> createState() => _ScriptsState();
}

class _ScriptsState extends State<_Scripts> {
  AppController get c => widget.controller;
  String t(String zh, String en) => c.strings.t(zh, en);
  String? status;
  bool working = false;

  String scope(String? id) {
    if (id == null) return t('全部故事', 'All stories');
    final title = c.stories.where((s) => s.id == id).firstOrNull?.title;
    if (id == c.activeStory.id) {
      return t('当前故事 · $title', 'Current story · $title');
    }
    return title ?? t('原故事已移除', 'Story removed');
  }

  Future<void> _edit(StoryScript script, {bool create = false}) async {
    final initialStory = c.activeStory.id;
    final updated = await showDialog<StoryScript>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ScriptEditor(
        script: script,
        zh: c.strings.zh,
        create: create,
        currentId: initialStory,
        priorLabel: scope(script.storyId),
      ),
    );
    if (!mounted || updated == null) return;
    try {
      c.saveStoryScript(updated);
      setState(
        () => status = t('已保存，脚本保持停用。', 'Saved. The script is disabled.'),
      );
    } on FormatException {
      setState(
        () => status = t(
          '最多 20 个脚本，每个不超过 256 KiB。',
          'Keep up to 20 scripts of at most 256 KiB each.',
        ),
      );
    }
  }

  Future<void> _import() async {
    if (working) return;
    setState(() {
      working = true;
      status = null;
    });
    try {
      final file = await FileTransferService.pickBinaryFile(
        acceptedTypeGroups: const [_scriptFiles],
        maxBytes: StoryScript.maxBytes,
      );
      if (file == null || !mounted) return;
      final draft = StoryScript.fromFile(
        utf8.decode(file.bytes),
        id: const Uuid().v4(),
        fallbackName: p.basenameWithoutExtension(file.name),
        storyId: c.activeStory.id,
      );
      await _edit(draft, create: true);
    } catch (_) {
      if (mounted) {
        setState(
          () => status = t(
            '无法导入。请选择 256 KiB 以内的 UTF-8 .naiscript 文件。',
            'Choose a readable UTF-8 .naiscript file up to 256 KiB.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> _export(StoryScript script) async {
    if (working) return;
    setState(() {
      working = true;
      status = null;
    });
    try {
      final raw = script.exportFile();
      final saved = await FileTransferService.saveTextFile(
        suggestedName:
            '${ImageArchiveService.safeSegment(script.name)}.naiscript',
        acceptedTypeGroups: const [_scriptFiles],
        content: raw,
        fallbackRootDir: c.effectiveSaveRootDir,
        mobileSubdir: 'Scripts',
      );
      if (saved == null || !mounted) return;
      if (saved.savedToAppStorage) {
        await showSavedExportSheet(
          context,
          title: t('脚本已导出', 'Script exported'),
          savedPath: saved.path,
          content: raw,
          shareSubject: script.name,
          zh: c.strings.zh,
        );
      } else {
        setState(
          () => status = t('已导出至 ${saved.path}', 'Exported to ${saved.path}'),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => status = t(
            '导出失败，请检查目标目录与可用空间。',
            'Export failed. Check the folder and available space.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> _confirm(StoryScript script, {required bool remove}) async {
    if (!remove) {
      final targets = script.storyId == null
          ? {c.activeStory.id, for (final story in c.stories) story.id}
          : {script.storyId!};
      if (targets.any(
        (id) =>
            c.storyScripts.where((item) => item.appliesTo(id)).length >=
            StoryScript.maxActive,
      )) {
        setState(
          () => status = t(
            '每篇故事最多同时启用 ${StoryScript.maxActive} 个脚本，请先停用一个。',
            'Each story can run up to ${StoryScript.maxActive} scripts. Disable one first.',
          ),
        );
        return;
      }
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(
          remove
              ? t('删除本地脚本？', 'Delete local script?')
              : t('信任并启用脚本？', 'Trust and enable this script?'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(script.name, style: Theme.of(ctx).textTheme.titleSmall),
            Text(scope(script.storyId)),
            const SizedBox(height: 12),
            Text(
              remove
                  ? t(
                      '此操作无法撤销，故事正文会保留。',
                      'This cannot be undone. Story text is preserved.',
                    )
                  : t(
                      '脚本能读取故事正文、标题、记忆、作者注、设定集与系统提示，修改冒险输入、发给模型的内容和模型响应。请先检查代码，只启用来源可信的脚本。',
                      'Scripts can read story text, title, memory, author’s note, lore and system prompt. They can change adventure input, model requests and responses. Review the code and only enable trusted scripts.',
                    ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            key: const ValueKey('script-confirm'),
            style: remove
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              remove ? t('删除', 'Delete') : t('信任并启用', 'Trust and enable'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || !c.storyScripts.contains(script)) return;
    if (remove) {
      c.removeStoryScript(script.id);
    } else {
      c.saveStoryScript(script.copyWith(enabled: true));
    }
    setState(() => status = null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final scripts = c.storyScripts;
      final canAdd = !working && scripts.length < StoryScript.maxScripts;
      final palette = StudioPalette.of(context);
      return Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
        child: SizedBox(
          width: 690,
          height: math.min(600.0, MediaQuery.sizeOf(context).height * 0.88),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 6, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('本地故事脚本', 'Local story scripts'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    Text(
                      '${scripts.length}/${StoryScript.maxScripts}',
                      style: StudioFonts.monoStyle(size: 11),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, size: 19),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (status != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                  child: Text(
                    status!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    Text(
                      t(
                        '脚本只保存在本机。仅支持 QuickJS 运行的 TypeScript 生成钩子，不支持自定义窗口、读写文件或联网。',
                        'Scripts stay on this device. QuickJS supports TypeScript generation hooks only. Custom windows, file access and networking are unavailable.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _hooks,
                      style: StudioFonts.monoStyle(
                        size: 11,
                        color: palette.mutedText,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('script-create'),
                          icon: const Icon(Icons.add, size: 16),
                          onPressed: !canAdd
                              ? null
                              : () => _edit(
                                  StoryScript(
                                    id: const Uuid().v4(),
                                    name: t('整理省略号', 'Normalize ellipses'),
                                    source: _example,
                                    storyId: c.activeStory.id,
                                  ),
                                  create: true,
                                ),
                          label: Text(t('新建脚本', 'New script')),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('script-import'),
                          icon: const Icon(Icons.file_open_outlined, size: 16),
                          onPressed: canAdd ? _import : null,
                          label: Text(t('导入 .naiscript', 'Import .naiscript')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (scripts.isEmpty)
                      Text(
                        t(
                          '新建或导入的脚本默认停用，每个最多 256 KiB。',
                          'New and imported scripts start disabled. Limit 256 KiB per script.',
                        ),
                      ),
                    for (final script in scripts) _item(script),
                    if (StoryScriptRunner.recentLogs.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _recentLogsCard(),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _recentLogsCard() {
    final palette = StudioPalette.of(context);
    final logs = StoryScriptRunner.recentLogs.reversed.take(20).toList();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.panelBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.terminal_rounded, size: 15, color: palette.mutedText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  t(
                    '最近脚本日志 (${StoryScriptRunner.recentLogs.length})',
                    'Recent Script Logs (${StoryScriptRunner.recentLogs.length})',
                  ),
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                onPressed: () {
                  StoryScriptRunner.clearRecentLogs();
                  setState(() {});
                },
                child: Text(t('清空', 'Clear')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final entry in logs)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                '[${entry.level.toUpperCase()}] ${entry.scriptName}: ${entry.message}',
                style: StudioFonts.monoStyle(
                  size: 11,
                  color: entry.level == 'error'
                      ? Theme.of(context).colorScheme.error
                      : entry.level == 'warn'
                      ? const Color(0xFFF59E0B)
                      : palette.mutedText,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _item(StoryScript script) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
    decoration: BoxDecoration(
      color: StudioPalette.of(context).elevatedBg,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: StudioPalette.of(context).hairline),
    ),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                script.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: t('启用脚本', 'Enable script'),
              child: StudioSwitch(
                key: ValueKey('script-enabled-${script.id}'),
                value: script.enabled,
                onChanged: (enabled) {
                  if (enabled) {
                    _confirm(script, remove: false);
                  } else {
                    c.saveStoryScript(script.copyWith(enabled: false));
                    setState(() => status = null);
                  }
                },
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                scope(script.storyId),
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              tooltip: t('查看与编辑', 'Review and edit'),
              icon: const Icon(Icons.edit_outlined, size: 17),
              onPressed: () => _edit(script),
            ),
            IconButton(
              tooltip: t('导出脚本', 'Export script'),
              icon: const Icon(Icons.file_download_outlined, size: 17),
              onPressed: working ? null : () => _export(script),
            ),
            IconButton(
              tooltip: t('删除脚本', 'Delete script'),
              icon: const Icon(Icons.delete_outline, size: 17),
              onPressed: () => _confirm(script, remove: true),
            ),
          ],
        ),
      ],
    ),
  );
}

class _ScriptEditor extends StatefulWidget {
  const _ScriptEditor({
    required this.script,
    required this.zh,
    required this.create,
    required this.currentId,
    required this.priorLabel,
  });
  final StoryScript script;
  final bool zh, create;
  final String currentId, priorLabel;
  @override
  State<_ScriptEditor> createState() => _ScriptEditorState();
}

class _ScriptEditorState extends State<_ScriptEditor> {
  late String name = widget.script.name;
  late String source = widget.script.source;
  late String story = widget.script.storyId ?? '';
  String t(String zh, String en) => widget.zh ? zh : en;

  @override
  Widget build(BuildContext context) {
    final prior = widget.script.storyId;
    final count = utf8.encode(source).length;
    final valid =
        name.trim().isNotEmpty &&
        source.trim().isNotEmpty &&
        count <= StoryScript.maxBytes;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      child: SizedBox(
        width: 750,
        height: math.min(670.0, MediaQuery.sizeOf(context).height * 0.88),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.create
                    ? t('添加脚本', 'Add script')
                    : t('编辑脚本', 'Edit script'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('script-name'),
                initialValue: name,
                decoration: InputDecoration(labelText: t('脚本名', 'Script name')),
                onChanged: (v) => setState(() => name = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const ValueKey('script-scope'),
                initialValue: story,
                isExpanded: true,
                decoration: InputDecoration(labelText: t('适用范围', 'Scope')),
                items: [
                  DropdownMenuItem(
                    value: widget.currentId,
                    child: Text(t('仅当前故事', 'Current story only')),
                  ),
                  DropdownMenuItem(
                    value: '',
                    child: Text(t('全部故事', 'All stories')),
                  ),
                  if (prior != null &&
                      prior.isNotEmpty &&
                      prior != widget.currentId)
                    DropdownMenuItem(
                      value: prior,
                      child: Text(
                        widget.priorLabel,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => story = v ?? story),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('script-source'),
                initialValue: source,
                minLines: 10,
                maxLines: 18,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                style: StudioFonts.monoStyle(size: 12),
                decoration: InputDecoration(
                  labelText: 'TypeScript',
                  alignLabelWithHint: true,
                  errorText: count > StoryScript.maxBytes
                      ? t('脚本超过 256 KiB', 'Script exceeds 256 KiB')
                      : null,
                ),
                onChanged: (v) => setState(() => source = v),
              ),
              const SizedBox(height: 10),
              Text(
                t(
                  '保存后脚本将停用。请检查代码后再手动启用。',
                  'Saving disables the script. Review the code before enabling it.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(t('取消', 'Cancel')),
                  ),
                  FilledButton(
                    key: const ValueKey('script-save'),
                    onPressed: valid
                        ? () => Navigator.pop(
                            context,
                            StoryScript(
                              id: widget.script.id,
                              name: name.trim(),
                              source: source,
                              storyId: story.isEmpty ? null : story,
                            ),
                          )
                        : null,
                    child: Text(t('保存', 'Save')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
