import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/story_models.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

Future<StoryBook?> showStoryBookSettings(
  BuildContext context,
  AppController app,
  StoryDocument doc,
  String id,
) => showDialog<StoryBook>(
  context: context,
  builder: (_) => _BookSettings(app, doc, id),
);

class _BookSettings extends StatefulWidget {
  const _BookSettings(this.app, this.doc, this.id);
  final AppController app;
  final StoryDocument doc;
  final String id;
  @override
  State<_BookSettings> createState() => _BookSettingsState();
}

class _BookSettingsState extends State<_BookSettings> {
  late final book = widget.doc.book;
  late final chapter = book.chapter(widget.id);
  late final summary = TextEditingController(
    text: chapter?.summary ?? book.outline,
  );
  late final memory = TextEditingController(
    text: chapter?.memory ?? widget.doc.memory,
  );
  late final note = TextEditingController(
    text: chapter?.authorsNote ?? widget.doc.authorsNote,
  );
  late bool ownMemory = chapter?.memory != null;
  late bool ownNote = chapter?.authorsNote != null;
  bool busy = false;
  String? error;
  String? suggestion;

  @override
  void dispose() {
    summary.dispose();
    memory.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> _summarize() async {
    final t = widget.app.strings.t;
    setState(() {
      busy = true;
      error = null;
      suggestion = null;
    });
    try {
      final response = await widget.app.summarizeChapter(chapter!);
      if (!mounted) return;
      if (summary.text.trim().isEmpty) {
        summary.text = response;
      } else {
        suggestion = response;
      }
    } catch (_) {
      if (mounted) {
        error = t(
          '摘要生成失败，请检查 AI 接口、网络和模型设置。',
          'Summary failed. Check your AI provider, network and model.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _save() {
    final c = chapter;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (c == null) {
      if (book.outline == summary.text) {
        Navigator.pop(context);
        return;
      }
      Navigator.pop(
        context,
        book.copyWith(
          outline: summary.text,
          metadataUpdatedAtMs: math.max(now, book.metadataUpdatedAtMs + 1),
        ),
      );
      return;
    }
    final m = ownMemory ? memory.text : null;
    final n = ownNote ? note.text : null;
    if (c.summary == summary.text && c.memory == m && c.authorsNote == n) {
      Navigator.pop(context);
      return;
    }
    Navigator.pop(
      context,
      book.replaceChapter(
        c.copyWith(
          summary: summary.text,
          memory: m,
          authorsNote: n,
          updatedAtMs: math.max(c.updatedAtMs + 1, now),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.app.strings.t;
    final c = chapter;
    final profile = widget.app.activeAiProfile;
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: StudioPalette.of(context).mutedText);
    Widget field(
      TextEditingController ctrl,
      String label, {
      int min = 3,
      int max = 7,
      String? hint,
    }) => TextField(
      controller: ctrl,
      minLines: min,
      maxLines: max,
      enabled: !busy,
      decoration: InputDecoration(
        labelText: label,
        alignLabelWithHint: true,
        hintText: hint,
      ),
    );
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      title: Text(
        c == null
            ? t('全书大纲', 'Book outline')
            : t('章节摘要与设置', 'Chapter summary and settings'),
      ),
      scrollable: true,
      content: SizedBox(
        width: 490,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              c == null || c.title.isEmpty ? widget.doc.title : c.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (c == null) ...[
              Text(
                t(
                  '续写时会参考大纲。共用的核心记忆、作者注和人物设定集仍可在右侧面板中编辑。',
                  'The outline informs continuations. Edit shared memory, author’s note and character lore in the inspector.',
                ),
                style: muted,
              ),
              field(summary, t('剧情大纲', 'Plot outline'), min: 7, max: 16),
            ] else ...[
              Text(
                t(
                  '续写后续章节时会引用最近四章的可用摘要。留空时，下一章会参考本章末尾。',
                  'Later chapters use up to four recent summaries. If blank, the next chapter uses this chapter’s ending.',
                ),
                style: muted,
              ),
              field(summary, t('本章摘要', 'Chapter summary'), min: 4, max: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: busy || profile == null || c.text.trim().isEmpty
                        ? null
                        : _summarize,
                    icon: busy
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_outlined, size: 15),
                    label: Text(t('AI 总结本章', 'Summarize with AI')),
                  ),
                  Text(
                    profile == null
                        ? t(
                            '请先在设置中配置 AI 接口。',
                            'Configure an AI provider in Settings first.',
                          )
                        : t(
                            '使用 ${profile.name} 总结本章（长章节自动分段）',
                            'Uses ${profile.name} to summarize this chapter (long chapters split automatically).',
                          ),
                    style: muted,
                  ),
                ],
              ),
              if (error != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.error
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.error
                          .withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    error!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (suggestion != null)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: StudioPalette.of(context).elevatedBg,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: StudioPalette.of(context).hairline,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Text(
                        t('AI 生成的摘要建议', 'Suggested summary'),
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      SelectableText(suggestion!),
                      Wrap(
                        spacing: 6,
                        children: [
                          FilledButton.tonal(
                            onPressed: () => setState(() {
                              summary.text = suggestion!;
                              suggestion = null;
                            }),
                            child: Text(t('采用新摘要', 'Use new summary')),
                          ),
                          TextButton(
                            onPressed: () => setState(() => suggestion = null),
                            child: Text(t('保留原摘要', 'Keep existing')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              const Divider(height: 1),
              Text(
                t(
                  '默认继承全书设置。开启后只覆盖本章，留空可停用该项。',
                  'Inherits from the book. Override for this chapter or leave an override blank to disable it.',
                ),
                style: muted,
              ),
              StudioSwitchRow(
                value: ownMemory,
                label: t('独立核心记忆', 'Override memory'),
                onChanged: (v) => setState(() => ownMemory = v),
              ),
              if (ownMemory) field(memory, t('本章记忆', 'Chapter memory')),
              StudioSwitchRow(
                value: ownNote,
                label: t('独立作者注', 'Override author’s note'),
                onChanged: (v) => setState(() => ownNote = v),
              ),
              if (ownNote) field(note, t('本章作者注', 'Chapter author’s note')),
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
          onPressed: busy || suggestion != null ? null : _save,
          child: Text(t('保存', 'Save')),
        ),
      ],
    );
  }
}
