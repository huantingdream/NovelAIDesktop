import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/account_models.dart';
import '../../core/models/story_models.dart';
import '../../core/services/novelai_text_service.dart';
import '../../core/theme/app_theme.dart';

String tokenCount(int n) {
  final negative = n < 0;
  final digits = (negative ? -n : n).toString();
  final buf = StringBuffer(negative ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
    buf.write(digits[i]);
  }
  return buf.toString();
}

/// The account response has one general figure, while the web editor and
/// model-specific plans may expose substantially larger context windows.
String storyWindowSummary(
  AppController controller,
  NaiTextModel model, {
  required bool detailed,
}) {
  final t = controller.strings.t;
  final sub = controller.subscription;
  final general = sub?.perks?.contextTokens;
  final window = StoryContextBudget.modelWindow(model, sub);
  final lines = <String>[];
  if (window == null) {
    final trialLeft = controller.accountInformation?.trialActionsLeft;
    final trial =
        (trialLeft != null && trialLeft > 0) ||
        (sub?.tier == SubscriptionTier.paper && trialLeft == null);
    final reason = trial
        ? t('试用额度未确认，仅作本地估算', 'Trial limit unknown. Local estimate only.')
        : sub?.active == true
        ? t('此档位不含该模型，仅供预览', 'Unavailable on this plan. Preview only.')
        : t('账号上限未知', 'Account limit unknown');
    final ceiling = tokenCount(model.maxContextTokens);
    lines.add(t('模型最高 $ceiling · $reason', 'Model maximum $ceiling · $reason'));
  } else {
    final tier = sub!.tier.enLabel;
    final base = tokenCount(window.base);
    lines.add(t('$tier 模型基础窗口 $base', '$tier model context $base'));
  }
  if (general != null && general > 0 && detailed && general != window?.base) {
    final raw = tokenCount(general);
    lines.add(t('账号通用上下文 $raw', 'General account context $raw'));
  }
  if (window != null && window.rollover > 0) {
    final extra = tokenCount(window.rollover);
    final peak = tokenCount(window.base + window.rollover);
    lines.add(
      detailed
          ? t(
              '网页另有 $extra 滚动窗口，临时可达 $peak，不计入单次请求。',
              'Web rollover adds $extra up to $peak temporarily. It is excluded from this request.',
            )
          : t('网页滚动 +$extra 另计', 'Web rollover +$extra excluded'),
    );
  }
  return lines.join('\n');
}

/// Rendering the meter uses the local estimate only. A remote count is
/// requested explicitly on the read-only preview, never as the author types.
class StoryContextMeter extends StatefulWidget {
  const StoryContextMeter({
    super.key,
    required this.controller,
    required this.assembled,
    required this.config,
    this.preview = false,
  });

  final AppController controller;
  final AssembledStoryContext assembled;
  final StoryGenerationConfig config;
  final bool preview;

  @override
  State<StoryContextMeter> createState() => _StoryContextMeterState();
}

class _StoryContextMeterState extends State<StoryContextMeter> {
  bool _busy = false, _failed = false;
  int? _count;

  @override
  void didUpdateWidget(covariant StoryContextMeter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assembled.promptText != widget.assembled.promptText ||
        oldWidget.config.model != widget.config.model) {
      _count = null;
      _failed = false;
    }
  }

  Future<void> _countPreview() async {
    if (_busy) return;
    final c = widget.controller;
    final model = widget.config.model;
    final prompt = widget.assembled.promptText;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final ids = await c.encodeStoryText(model, prompt);
      if (mounted) setState(() => _count = ids.length);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = c.strings.t;
    final model = widget.config.model;
    final budget = StoryContextBudget.forSubscription(
      widget.config,
      c.subscription,
    );
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final subtle = theme.textTheme.labelSmall?.copyWith(
      color: palette.mutedText,
      height: 1.4,
    );
    final used = _count ?? widget.assembled.estimatedTokens;
    final available = budget.inputLimit;
    final left = available - used;
    final fraction = available > 0 ? (used / available).clamp(0.0, 1.0) : 1.0;
    final percent = '${(fraction * 100).round()}%';
    final label = _count == null
        ? t('预计输入', 'Est. input')
        : t('分词器计数', 'Token count');
    final measured = tokenCount(used);
    final input = tokenCount(available);
    final limit = tokenCount(budget.effectiveLimit);
    final output = tokenCount(budget.reservedOutput);
    final manual = widget.config.modelOptions.contextTokens > 0;
    final mode = manual
        ? t(
            '手动上限 ${tokenCount(budget.userLimit)}',
            'Manual limit ${tokenCount(budget.userLimit)}',
          )
        : t('自动', 'Auto');
    final canCount =
        widget.preview &&
        model.usesOpenAiEndpoint &&
        c.isLoggedIn &&
        widget.assembled.promptText.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.elevatedBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$label $measured / $input tokens',
            style: StudioFonts.monoStyle(
              size: 11.5,
              weight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 7),
          LinearProgressIndicator(
            value: fraction,
            minHeight: 5,
            backgroundColor: palette.hairline,
            semanticsLabel: t('上下文输入占用', 'Input context used'),
            color: left < 0
                ? theme.colorScheme.error
                : (fraction >= 0.85 ? const Color(0xFFF59E0B) : null),
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 6),
          Text(
            '$mode · ${storyWindowSummary(c, model, detailed: widget.preview)}',
            key: const ValueKey('story-context-window'),
            style: subtle,
          ),
          Text(
            t(
              '有效上限 $limit · 预留续写 $output',
              'Limit $limit · Output reserve $output',
            ),
            style: subtle,
          ),
          if (left < 0 || available == 0)
            Text(
              t(
                '超出输入预算，请缩短上下文或减少续写篇幅。',
                'Over budget. Shorten the context or reduce output length.',
              ),
              style: subtle?.copyWith(color: theme.colorScheme.error),
            )
          else
            Text(
              t(
                '占用 $percent · 剩余 ${tokenCount(left)} tokens',
                '$percent used · ${tokenCount(left)} tokens left',
              ),
              style: subtle,
            ),
          if (widget.assembled.trimmedPrefix)
            Text(
              t(
                '已裁剪部分上下文，原文保留。',
                'Some context was trimmed. The manuscript is unchanged.',
              ),
              key: const ValueKey('story-context-trimmed'),
              style: subtle?.copyWith(color: theme.colorScheme.primary),
            ),
          if (widget.preview &&
              c.storyScripts.any((s) => s.appliesTo(c.activeStory.id)))
            Text(
              t('此处为运行写作脚本前的预览。', 'Preview before writing scripts run.'),
              style: subtle,
            ),
          if (canCount && _count == null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('story-count-tokens'),
                icon: const Icon(Icons.calculate_outlined, size: 16),
                onPressed: _busy ? null : _countPreview,
                label: Text(
                  _busy
                      ? t('计数中…', 'Counting…')
                      : t(
                          '发送预览到文本接口并计数',
                          'Send preview to text API to count tokens',
                        ),
                ),
              ),
            ),
          if (_failed)
            Text(
              t(
                '分词器不可用，仍显示本地估算。',
                'Tokenizer unavailable. Showing the local estimate.',
              ),
              style: subtle,
            ),
        ],
      ),
    );
  }
}
