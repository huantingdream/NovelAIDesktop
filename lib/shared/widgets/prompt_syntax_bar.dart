import 'package:material_ui/material_ui.dart';

import '../../core/services/prompt_tools.dart';

/// Compact NovelAI prompt syntax toolbar: weight +/-0.1, `||a|b||` choice,
/// clean & dedupe, plus live tag count and bracket/weight lint warnings.
class PromptSyntaxBar extends StatelessWidget {
  const PromptSyntaxBar({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.zh,
    this.showCounts = true,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final bool zh;
  final bool showCounts;

  static String counts(PromptLintResult lint, bool zh) => zh
      ? '${lint.tags} 词 · ${lint.chars} 字符'
      : '${lint.tags} tags · ${lint.chars} chars';

  void _transformSelection(String Function(String selected) fn) {
    final text = controller.text;
    final sel = controller.selection;
    if (!sel.isValid || sel.isCollapsed) {
      final replaced = fn(text);
      controller.value = TextEditingValue(
        text: replaced,
        selection: TextSelection.collapsed(offset: replaced.length),
      );
      onChanged(replaced);
      return;
    }
    final before = text.substring(0, sel.start);
    final selected = text.substring(sel.start, sel.end);
    final after = text.substring(sel.end);
    final nextSelected = fn(selected);
    final nextText = '$before$nextSelected$after';
    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection(
        baseOffset: before.length,
        extentOffset: before.length + nextSelected.length,
      ),
    );
    onChanged(nextText);
  }

  @override
  Widget build(BuildContext context) {
    final lint = PromptTools.lintPrompt(controller.text);
    final colorScheme = Theme.of(context).colorScheme;

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _MiniToolButton(
          label: zh ? '加权 +0.1' : 'Weight +0.1',
          icon: Icons.add,
          onTap: () => _transformSelection(
            (s) => PromptTools.stepSelectionWeight(s, 0.1),
          ),
        ),
        _MiniToolButton(
          label: zh ? '减权 -0.1' : 'Weight -0.1',
          icon: Icons.remove,
          onTap: () => _transformSelection(
            (s) => PromptTools.stepSelectionWeight(s, -0.1),
          ),
        ),
        _MiniToolButton(
          label: zh ? '随机 ||a|b||' : 'Choice ||a|b||',
          icon: Icons.casino_outlined,
          onTap: () => _transformSelection(PromptTools.wrapChoice),
        ),
        _MiniToolButton(
          label: zh ? '整理去重' : 'Clean & Dedupe',
          icon: Icons.cleaning_services_outlined,
          onTap: () {
            final cleaned = PromptTools.cleanAndDedupePrompt(controller.text);
            controller.value = TextEditingValue(
              text: cleaned,
              selection: TextSelection.collapsed(offset: cleaned.length),
            );
            onChanged(cleaned);
          },
        ),
        if (showCounts)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              counts(lint, zh),
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ),
        for (final warning in lint.warnings)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              warning,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colorScheme.onErrorContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}

class _MiniToolButton extends StatelessWidget {
  const _MiniToolButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(label, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
      ),
    );
  }
}
