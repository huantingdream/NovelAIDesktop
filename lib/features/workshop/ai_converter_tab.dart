import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/ai_models.dart';
import '../../core/models/prompt_models.dart';

class AiConverterTab extends StatefulWidget {
  const AiConverterTab({super.key, required this.controller});

  final AppController controller;

  @override
  State<AiConverterTab> createState() => _AiConverterTabState();
}

class _AiConverterTabState extends State<AiConverterTab> {
  final TextEditingController _inputCtrl = TextEditingController();
  final TextEditingController _posResultCtrl = TextEditingController();
  final TextEditingController _negResultCtrl = TextEditingController();

  AiConvertMode _mode = AiConvertMode.generate;
  AiStyle _style = AiStyle.auto;
  AiSyntax _syntax = AiSyntax.naiV4;
  bool _includeNegative = true;
  bool _splitCharacters = true;
  AiConvertResult? _latest;
  String? _error;

  @override
  void dispose() {
    _inputCtrl.dispose();
    _posResultCtrl.dispose();
    _negResultCtrl.dispose();
    super.dispose();
  }

  Future<void> _runConvert() async {
    final zh = widget.controller.strings.zh;
    if (_mode == AiConvertMode.generate && _inputCtrl.text.trim().isEmpty) {
      setState(() => _error = zh ? '请先输入中文画面描述' : 'Please enter a description');
      return;
    }
    setState(() => _error = null);
    try {
      final result = await widget.controller.convertWithAi(
        input: _inputCtrl.text,
        mode: _mode,
        style: _style,
        syntax: _syntax,
        includeNegative: _includeNegative,
        splitCharacters: _splitCharacters,
      );
      if (!mounted) return;
      setState(() {
        _latest = result;
        _posResultCtrl.text = result.positive;
        _negResultCtrl.text = result.negative;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  void _applyResult({required bool replace}) {
    final res = _latest;
    if (res == null) return;
    final edited = AiConvertResult(
      positive: _posResultCtrl.text.trim(),
      negative: _negResultCtrl.text.trim(),
      roles: res.roles,
      summary: res.summary,
      model: res.model,
      elapsedMs: res.elapsedMs,
      sourceInput: res.sourceInput,
      createdAt: res.createdAt,
    );
    widget.controller.applyAiResultToStudio(edited, replace: replace);
    final zh = widget.controller.strings.zh;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          zh
              ? '已${replace ? '覆盖' : '追加'}写入创作工坊（含多角色提示词）'
              : 'Applied AI result to Studio',
        ),
        action: SnackBarAction(
          label: zh ? '前往工坊' : 'Open Studio',
          onPressed: () =>
              widget.controller.selectDestination(AppDestination.studio),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final colorScheme = Theme.of(context).colorScheme;
    final profiles = c.aiProfiles;
    final active = c.activeAiProfile;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Profile bar
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.smart_toy_outlined,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      if (profiles.isEmpty)
                        Text(
                          zh
                              ? '尚未配置 AI 接口（支持 DeepSeek / OpenAI / Gemini / Claude / Grok / Ollama）'
                              : 'No AI provider configured yet',
                        )
                      else
                        DropdownButton<String>(
                          value: active?.id,
                          items: profiles
                              .map(
                                (p) => DropdownMenuItem(
                                  value: p.id,
                                  child: Text('${p.name} · ${p.model}'),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) c.selectAiProfile(v);
                          },
                        ),
                    ],
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        c.selectDestination(AppDestination.settings),
                    icon: const Icon(Icons.settings_outlined, size: 16),
                    label: Text(zh ? '前往配置 AI 接口' : 'Configure AI Providers'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Input & options
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SegmentedButton<AiConvertMode>(
                        showSelectedIcon: false,
                        segments: AiConvertMode.values
                            .map(
                              (m) => ButtonSegment(
                                value: m,
                                label: Text(zh ? m.zhLabel : m.enLabel),
                              ),
                            )
                            .toList(),
                        selected: {_mode},
                        onSelectionChanged: (s) =>
                            setState(() => _mode = s.first),
                      ),
                      SizedBox(
                        width: 220,
                        child: DropdownButtonFormField<AiSyntax>(
                          initialValue: _syntax,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: zh ? '提示词语法' : 'Syntax',
                          ),
                          items: AiSyntax.values
                              .map(
                                (s) => DropdownMenuItem(
                                  value: s,
                                  child: Text(
                                    zh ? s.zhLabel : s.enLabel,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _syntax = v);
                          },
                        ),
                      ),
                      SizedBox(
                        width: 180,
                        child: DropdownButtonFormField<AiStyle>(
                          initialValue: _style,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: zh ? '画风倾向' : 'Style',
                          ),
                          items: AiStyle.values
                              .map(
                                (s) => DropdownMenuItem(
                                  value: s,
                                  child: Text(zh ? s.zhLabel : s.enLabel),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _style = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    children: [
                      FilterChip(
                        selected: _includeNegative,
                        label: Text(zh ? '生成反向词' : 'Include Negative'),
                        onSelected: (v) => setState(() => _includeNegative = v),
                      ),
                      FilterChip(
                        selected: _splitCharacters,
                        label: Text(zh ? '自动拆分多角色' : 'Split Multi-Character'),
                        onSelected: (v) => setState(() => _splitCharacters = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _inputCtrl,
                    minLines: 3,
                    maxLines: 6,
                    decoration: InputDecoration(
                      labelText: _mode == AiConvertMode.generate
                          ? (zh ? '输入中文画面描述' : 'Describe your scene')
                          : (zh
                                ? '输入对当前工坊草稿的改写/扩写指令'
                                : 'Refinement instructions for current Studio draft'),
                      hintText: _mode == AiConvertMode.generate
                          ? (zh
                                ? '例如：黄昏的海边天台，银发蓝眼少女靠在栏杆上回头微笑，微风吹起白色连衣裙，电影感暖色逆光...'
                                : 'e.g. A silver-haired girl smiling on a seaside rooftop at sunset...')
                          : (zh
                                ? '例如：把背景改成雨夜霓虹街道，增加景深与雨滴反光细节'
                                : 'e.g. Change background to rainy neon street at night...'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_error != null) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _error!,
                        style: TextStyle(color: colorScheme.onErrorContainer),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: c.isConvertingAi ? null : _runConvert,
                      icon: c.isConvertingAi
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_fix_high_rounded, size: 18),
                      label: Text(
                        c.isConvertingAi
                            ? (zh ? 'AI 正在转换...' : 'Converting...')
                            : (zh
                                  ? '生成 NovelAI 提示词'
                                  : 'Convert to NovelAI Prompt'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_latest != null) ...[
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          zh ? '转换结果（可自由微调）' : 'Conversion Result',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          '${_latest!.model} · ${_latest!.elapsedMs}ms',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                    if (_latest!.summary.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        _latest!.summary,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colorScheme.primary),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: _posResultCtrl,
                      minLines: 3,
                      maxLines: 6,
                      decoration: InputDecoration(
                        labelText: zh ? '主正向提示词' : 'Positive Prompt',
                      ),
                    ),
                    if (_negResultCtrl.text.isNotEmpty || _includeNegative) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _negResultCtrl,
                        minLines: 2,
                        maxLines: 4,
                        decoration: InputDecoration(
                          labelText: zh ? '反向提示词' : 'Negative Prompt',
                        ),
                      ),
                    ],
                    if (_latest!.roles.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        zh
                            ? '拆分出的角色 (${_latest!.roles.length})'
                            : 'Split Characters (${_latest!.roles.length})',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      for (final r in _latest!.roles)
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: colorScheme.outlineVariant,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                r.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                r.prompt,
                                style: const TextStyle(fontSize: 12),
                              ),
                              if (r.negative.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'UC: ${r.negative}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: colorScheme.error,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: _posResultCtrl.text),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: Text(zh ? '复制正向词' : 'Copy Positive'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            widget.controller.upsertSnippet(
                              Snippet(
                                id: '',
                                name: _inputCtrl.text.trim().isEmpty
                                    ? 'AI 词块'
                                    : _inputCtrl.text.trim().substring(
                                        0,
                                        _inputCtrl.text.trim().length > 18
                                            ? 18
                                            : _inputCtrl.text.trim().length,
                                      ),
                                category: '主体',
                                target: SnippetTarget.positive,
                                content: _posResultCtrl.text.trim(),
                              ),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  zh ? '已保存为词块' : 'Saved to Snippets',
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.save_alt_rounded, size: 16),
                          label: Text(zh ? '存为词块' : 'Save Snippet'),
                        ),
                        FilledButton.tonal(
                          onPressed: () => _applyResult(replace: false),
                          child: Text(zh ? '追加到工坊' : 'Append to Studio'),
                        ),
                        FilledButton(
                          onPressed: () => _applyResult(replace: true),
                          child: Text(zh ? '覆盖写入工坊' : 'Replace in Studio'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (c.aiHistory.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              zh ? '最近转换历史 (${c.aiHistory.length})' : 'Recent History',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            for (final h in c.aiHistory)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  dense: true,
                  title: Text(
                    h.sourceInput.isEmpty ? h.summary : h.sourceInput,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    h.positive,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: TextButton(
                    onPressed: () => setState(() {
                      _latest = h;
                      _posResultCtrl.text = h.positive;
                      _negResultCtrl.text = h.negative;
                    }),
                    child: Text(zh ? '载入' : 'Load'),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
