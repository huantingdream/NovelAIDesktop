import 'dart:math' as math;

import 'package:flutter/services.dart';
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

class ChapterTargetField extends StatelessWidget {
  const ChapterTargetField({
    super.key,
    required this.app,
    required this.value,
    required this.onChanged,
    this.allowInheritance = false,
  });
  final AppController app;
  final int? value;
  final ValueChanged<int?> onChanged;
  final bool allowInheritance;
  @override
  Widget build(BuildContext context) {
    final t = app.strings.t;
    final sizes = {0, 1000, 2000, 3000, 5000, 8000, 10000, ?value}.toList()
      ..sort();
    final inherited = app.storyConfig.chapterTarget;
    String label(int n) =>
        n == 0 ? t('不限制', 'Off') : t('约 $n 字', 'About $n characters');
    final title = allowInheritance
        ? t('本章目标字数', 'Target for this chapter')
        : t('每章目标字数', 'Chapter length target');
    return InputDecorator(
      decoration: InputDecoration(
        labelText: title,
        helperText: allowInheritance
            ? null
            : t(
                '分章续写会按剩余字数缩短篇幅，接近目标时留悬念。字数为估算。',
                'In chapter mode, shorten each turn near the target and leave a thread open. Length is approximate.',
              ),
        helperMaxLines: 3,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          isDense: true,
          isExpanded: true,
          value: value ?? -2,
          items: [
            if (allowInheritance)
              DropdownMenuItem(
                value: -2,
                child: Text(
                  t('默认（${label(inherited)}）', 'Default (${label(inherited)})'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (final n in sizes)
              DropdownMenuItem(value: n, child: Text(label(n))),
            DropdownMenuItem(value: -1, child: Text(t('自定义…', 'Custom…'))),
          ],
          onChanged: (n) async {
            if (n == null) return;
            if (n != -1) {
              onChanged(n == -2 ? null : n);
              return;
            }
            final initial = value ?? inherited;
            final field = GlobalKey<FormFieldState<String>>();
            final result = await showDialog<int>(
              context: context,
              builder: (ctx) {
                void save() {
                  final state = field.currentState!;
                  if (state.validate()) {
                    Navigator.pop(ctx, int.parse(state.value!));
                  }
                }

                return AlertDialog(
                  insetPadding: const EdgeInsets.all(16),
                  title: Text(title),
                  content: TextFormField(
                    key: field,
                    validator: (s) {
                      final value = int.tryParse(s ?? '');
                      return value == null || value < 1 || value > 100000
                          ? t(
                              '请输入 1 到 100000 之间的整数。',
                              'Enter a number from 1 to 100000.',
                            )
                          : null;
                    },
                    initialValue: initial == 0 ? '' : '$initial',
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    decoration: InputDecoration(
                      hintText: '3000',
                      suffixText: t('字', 'characters'),
                    ),
                    onFieldSubmitted: (_) => save(),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(t('取消', 'Cancel')),
                    ),
                    FilledButton(onPressed: save, child: Text(t('确定', 'OK'))),
                  ],
                );
              },
            );

            if (context.mounted && result != null) onChanged(result);
          },
        ),
      ),
    );
  }
}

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
  late bool closesVolume = chapter?.closesVolume ?? false;
  late int? targetChars = chapter?.targetChars;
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
    if (c.summary == summary.text &&
        c.memory == m &&
        c.authorsNote == n &&
        c.closesVolume == closesVolume &&
        c.targetChars == targetChars) {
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
          closesVolume: closesVolume,
          targetChars: targetChars,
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
                  '新章会参考上章结尾，并按上下文容量选取之前各章的摘要或正文节选。',
                  'Chapter mode uses the previous ending and as many earlier summaries or excerpts as fit.',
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
              ChapterTargetField(
                key: const ValueKey('chapter-target-override'),
                app: widget.app,
                value: targetChars,
                allowInheritance: true,
                onChanged: (n) => setState(() => targetChars = n),
              ),
              StudioSwitchRow(
                key: const ValueKey('chapter-closes-volume'),
                value: closesVolume,
                label: t('本章收卷', 'Volume finale'),
                subtitle: t(
                  '本章收束当前主线，给下一卷留下伏笔。普通章节保留悬念，交给下一章接续。',
                  'Resolve this arc and leave a thread for the next volume. Ordinary chapters keep the scene open.',
                ),
                onChanged: (v) => setState(() => closesVolume = v),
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
