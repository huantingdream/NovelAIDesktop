import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/story_models.dart';
import '../../core/services/platform_opener.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';
import 'story_context_meter.dart';

class StoryAdvancedSettings extends StatefulWidget {
  const StoryAdvancedSettings({super.key, required this.controller});
  final AppController controller;

  @override
  State<StoryAdvancedSettings> createState() => _StoryAdvancedSettingsState();
}

class _StoryAdvancedSettingsState extends State<StoryAdvancedSettings> {
  AppController get c => widget.controller;
  late final _model = c.storyConfig.model;
  late final _options = c.storyConfig.modelOptions;
  late int _limit = _options.contextTokens > 0 ? _options.limitFor(_model) : 0;
  late int _depth = _options.noteDepth;
  late int _scan = _options.scanChars;
  late final _system = TextEditingController(text: _options.systemPrompt);
  late final _rules = List.of(_options.rules);

  @override
  void dispose() {
    _system.dispose();
    super.dispose();
  }

  void _save() {
    final options = StoryModelOptions(
      contextTokens: _limit,
      noteDepth: _depth,
      scanChars: _scan,
      systemPrompt: _system.text.trim(),
      rules: List.unmodifiable(_rules),
    );
    c.updateStoryConfig(
      c.storyConfig.copyWith(
        optionsByModel: {...c.storyConfig.optionsByModel, _model: options},
      ),
    );
    Navigator.pop(context);
  }

  Future<void> _edit([int? index]) async {
    final rule = await showDialog<StoryTokenRule>(
      context: context,
      builder: (_) => _RuleDialog(
        controller: c,
        model: _model,
        initial: index == null ? null : _rules[index],
        others: [
          for (int i = 0; i < _rules.length; i++)
            if (i != index) _rules[i],
        ],
      ),
    );
    if (!mounted || rule == null) return;
    setState(() {
      if (index == null) {
        _rules.add(rule);
      } else {
        _rules[index] = rule;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final zh = c.strings.zh;
    final budget = StoryContextBudget.forSubscription(
      c.storyConfig.copyWith(
        model: _model,
        optionsByModel: {_model: StoryModelOptions(contextTokens: _limit)},
      ),
      c.subscription,
    );
    final plan = storyWindowSummary(c, _model, detailed: true);
    final planWindow = StoryContextBudget.modelWindow(_model, c.subscription);
    final sliderCeiling =
        (planWindow != null &&
            planWindow.base >= 1024 &&
            planWindow.base <= _model.maxContextTokens)
        ? planWindow.base
        : _model.maxContextTokens;
    final automatic = _limit == 0;
    final selected = (automatic ? budget.effectiveLimit : _limit).clamp(
      1024,
      sliderCeiling,
    );
    final divisions = ((sliderCeiling - 1024) ~/ 512).clamp(1, 200);
    final mode = automatic
        ? c.strings.t('自动', 'Auto')
        : c.strings.t('手动', 'Manual');
    final oa = _model.usesOpenAiEndpoint;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      scrollable: true,
      title: Text(_model.label(zh)),
      content: SizedBox(
        width: 540,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  zh ? '上下文与指令' : 'Context and instructions',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (!automatic)
                  TextButton(
                    key: const ValueKey('story-context-auto'),
                    onPressed: () => setState(() => _limit = 0),
                    child: Text(zh ? '恢复自动' : 'Use automatic limit'),
                  ),
              ],
            ),
            StudioParamSlider(
              label: zh ? '上下文上限（含续写）' : 'Context incl. output',
              valueText: '$mode · ${tokenCount(selected)}',
              value: selected.toDouble(),
              min: 1024,
              max: sliderCeiling.toDouble(),
              divisions: divisions,
              onChanged: (v) {
                final next = v.round();
                setState(() => _limit = next >= sliderCeiling ? 0 : next);
              },
            ),
            Text(
              key: const ValueKey('story-context-limits'),
              zh
                  ? '$plan\n有效上限 ${tokenCount(budget.effectiveLimit)} tokens，预留续写 ${tokenCount(budget.reservedOutput)}，输入最多 ${tokenCount(budget.inputLimit)}。'
                  : '$plan\nEffective limit ${tokenCount(budget.effectiveLimit)} tokens, with ${tokenCount(budget.reservedOutput)} reserved for output and ${tokenCount(budget.inputLimit)} for input.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              zh ? '自动按当前模型和订阅档位计算。可拖动滑块限制总用量。正文、记忆、设定与指令共用输入空间。' : 'Auto uses the model and plan. Drag to set a smaller limit. Prose, memory, lore and instructions share the input.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: StudioPalette.of(context).mutedText),
            ),
            StudioParamSlider(
              label: zh ? '作者注距末尾的行数' : 'Author’s note depth in lines',
              valueText: '$_depth',
              value: _depth.toDouble(),
              min: 0,
              max: 24,
              divisions: 24,
              onChanged: (v) => setState(() => _depth = v.round()),
            ),
            StudioParamSlider(
              label: zh ? '设定集回溯字符数' : 'Lorebook search range in characters',
              valueText: '$_scan',
              value: _scan.toDouble(),
              min: 500,
              max: 16000,
              divisions: 31,
              onChanged: (v) => setState(() => _scan = v.round()),
            ),
            if (oa)
              TextField(
                controller: _system,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: zh ? '系统提示词' : 'System prompt',
                  hintText: zh
                      ? '留空使用客户端默认指令'
                      : 'Leave blank for the app default',
                ),
              ),
            const Divider(),
            Text(
              oa
                  ? (zh ? '单词元偏置' : 'Token bias')
                  : (zh ? '短语偏置与禁词' : 'Phrase bias and banned tokens'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              oa
                  ? (zh
                        ? '该接口仅支持调整单个词元的概率，不支持序列偏置或禁词。'
                        : 'This endpoint supports individual token weights. Sequence biases and bans are unavailable.')
                  : (zh
                        ? '使用该模型的词元 ID。正值提高出现概率，负值降低。禁词会阻止整个序列出现。'
                        : 'Use token IDs for this model. Positive weights favor a phrase, negative weights discourage it. Bans block the sequence.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (int i = 0; i < _rules.length; i++)
              Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                decoration: BoxDecoration(
                  color: StudioPalette.of(context).elevatedBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: StudioPalette.of(context).hairline),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: !_rules[i].enabled
                            ? StudioPalette.of(context).hairline
                            : (_rules[i].banned
                                  ? Theme.of(context).colorScheme.error
                                        .withValues(alpha: 0.16)
                                  : StudioPalette.of(context).accentSoft),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        !_rules[i].enabled
                            ? (zh ? '停用' : 'Off')
                            : (_rules[i].banned
                                  ? (zh ? '禁词' : 'Ban')
                                  : '${_rules[i].bias}'),
                        style: StudioFonts.monoStyle(
                          size: 10.5,
                          weight: FontWeight.w600,
                          color: !_rules[i].enabled
                              ? StudioPalette.of(context).mutedText
                              : (_rules[i].banned
                                    ? Theme.of(context).colorScheme.error
                                    : Theme.of(context).colorScheme.primary),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => _edit(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            _rules[i].label.isEmpty
                                ? '${_rules[i].ids}'
                                : _rules[i].label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _rules.removeAt(i)),
                      tooltip: zh ? '删除规则' : 'Remove rule',
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    ),
                  ],
                ),
              ),
            OutlinedButton.icon(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(zh ? '添加词元规则' : 'Add token rule'),
            ),
            Text(
              zh
                  ? '以上设置仅用于这个模型，切换模型后单独保存。'
                  : 'These settings are saved separately for each model.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(onPressed: _save, child: Text(zh ? '保存' : 'Save')),
      ],
    );
  }
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({
    required this.controller,
    required this.model,
    required this.initial,
    required this.others,
  });
  final AppController controller;
  final NaiTextModel model;
  final StoryTokenRule? initial;
  final List<StoryTokenRule> others;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  bool get zh => widget.controller.strings.zh;
  bool get oa => widget.model.usesOpenAiEndpoint;
  late final _label = TextEditingController(text: widget.initial?.label);
  late final _ids = TextEditingController(text: widget.initial?.ids.join(', '));
  late final _bias = TextEditingController(
    text: widget.initial?.bias?.toString() ?? '1',
  );
  late bool _ban = widget.initial?.banned ?? false;
  late bool _enabled = widget.initial?.enabled ?? true;
  late bool _ensure = widget.initial?.ensureCompletion ?? false;
  late bool _once = widget.initial?.generateOnce ?? false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _ids.dispose();
    _bias.dispose();
    super.dispose();
  }

  Future<void> _encode() async {
    if (_label.text.isEmpty || !widget.controller.isLoggedIn) {
      setState(
        () => _error = zh ? '请先登录并输入要分词的原文。' : 'Sign in and enter text first.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ids = await widget.controller.encodeStoryText(
        widget.model,
        _label.text,
      );
      if (!mounted) return;
      _ids.text = ids.join(', ');
      if (ids.length != 1) {
        _error = zh
            ? '原文包含多个词元，请仅保留一个要调整的 ID。'
            : 'Multiple tokens found. Keep one ID to adjust.';
      }
    } catch (_) {
      if (mounted) {
        _error = zh
            ? '分词失败，请检查账号与文本接口。'
            : 'Tokenization failed. Check the account and text endpoint.';
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    final ids = StoryTokenRule.parseIds(_ids.text);
    final bias = double.tryParse(_bias.text.trim());
    if (ids == null || (oa && ids.length != 1)) {
      setState(
        () => _error = oa
            ? (zh ? '请输入单个词元 ID。' : 'Enter one token ID.')
            : (zh
                  ? '请输入逗号分隔的非负整数。'
                  : 'Enter nonnegative integers separated by commas.'),
      );
      return;
    }
    if (!_ban && (bias == null || !bias.isFinite || bias.abs() > 100)) {
      setState(
        () => _error = zh
            ? '偏置应为 -100 至 100。'
            : 'Bias must be between -100 and 100.',
      );
      return;
    }
    if (widget.others.any((r) => r.ids.join(',') == ids.join(','))) {
      setState(
        () => _error = zh
            ? '该序列已有规则，请修改原规则。'
            : 'This sequence already has a rule. Edit it instead.',
      );
      return;
    }
    if (widget.others.where((r) => r.banned == _ban).length >=
        (_ban ? 2048 : 1024)) {
      setState(
        () =>
            _error = zh ? '该类型的规则数量已达上限。' : 'Rule limit reached for this type.',
      );
      return;
    }
    Navigator.pop(
      context,
      StoryTokenRule(
        ids: ids,
        label: _label.text,
        bias: _ban ? null : bias,
        enabled: _enabled,
        ensureCompletion: _ensure,
        generateOnce: _once,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      title: Text(zh ? '词元规则' : 'Token rule'),
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            TextField(
              controller: _label,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: zh ? '原文或备注（可选）' : 'Text or label (optional)',
              ),
            ),
            if (oa)
              OutlinedButton(
                onPressed: _busy ? null : _encode,
                child: Text(zh ? '在线获取 Token ID' : 'Fetch token IDs'),
              )
            else
              TextButton.icon(
                onPressed: () =>
                    PlatformOpener.openUrl('https://novelai.net/tokenizer'),
                icon: const Icon(Icons.open_in_new, size: 15),
                label: Text(
                  zh
                      ? '打开官方分词器（选择 ${widget.model.enLabel}）'
                      : 'Open tokenizer (${widget.model.enLabel})',
                ),
              ),
            TextField(
              controller: _ids,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: oa ? 'Token ID' : 'Token IDs',
                hintText: oa ? '123' : '[123, 456]',
              ),
            ),
            if (!oa)
              StudioSwitchRow(
                label: zh ? '禁用此序列' : 'Ban this sequence',
                value: _ban,
                onChanged: (v) => setState(() => _ban = v),
              ),
            if (!_ban) ...[
              TextField(
                controller: _bias,
                decoration: InputDecoration(labelText: zh ? '偏置值' : 'Bias'),
              ),
              if (!oa) ...[
                StudioSwitchRow(
                  label: zh ? '强制补全已开始的短语' : 'Ensure completion after start',
                  value: _ensure,
                  onChanged: (v) => setState(() => _ensure = v),
                ),
                StudioSwitchRow(
                  label: zh ? '生成后取消偏置' : 'Remove bias once generated',
                  value: _once,
                  onChanged: (v) => setState(() => _once = v),
                ),
              ],
            ],
            StudioSwitchRow(
              label: zh ? '启用规则' : 'Enable rule',
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(zh ? '确定' : 'Done'),
        ),
      ],
    );
  }
}
