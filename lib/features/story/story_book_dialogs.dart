part of 'story_book_panel.dart';

typedef _BookName = ({String name, String group});

Future<_BookName?> _editBookName(
  BuildContext context, {
  required bool zh,
  required String title,
  required String initial,
  required bool create,
  required List<StoryVolume> volumes,
  required String initialVolume,
}) async {
  final controller = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  var group = volumes.any((v) => v.id == initialVolume) ? initialVolume : '';
  var invalid = false;
  try {
    return await showEditorDialog<_BookName>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, update) {
          void submit() {
            final name = controller.text.trim();
            if (name.isEmpty) {
              update(() => invalid = true);
              return;
            }
            Navigator.pop<_BookName>(ctx, (name: name, group: group));
          }

          return AlertDialog(
            insetPadding: const EdgeInsets.all(16),
            title: Text(title),
            scrollable: true,
            content: SizedBox(
              width: 350,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const ValueKey('book-name'),
                    controller: controller,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: zh ? '名称' : 'Name',
                      errorText: invalid
                          ? (zh ? '请输入名称' : 'Enter a name')
                          : null,
                    ),
                    onSubmitted: (_) => submit(),
                  ),
                  if (volumes.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('book-destination'),
                      initialValue: group,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: zh ? '分卷' : 'Volume',
                      ),
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text(zh ? '未分卷' : 'Ungrouped'),
                        ),
                        for (final v in volumes)
                          DropdownMenuItem(
                            value: v.id,
                            child: Text(
                              v.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) => group = value ?? '',
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                key: const ValueKey('book-save'),
                onPressed: submit,
                child: Text(
                  create ? (zh ? '新建' : 'Create') : (zh ? '保存' : 'Save'),
                ),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    controller.dispose();
  }
}

Future<String?> _chooseVolume(
  BuildContext context,
  bool zh,
  List<StoryVolume> volumes,
  String current,
) => showDialog<String>(
  context: context,
  builder: (ctx) {
    final palette = StudioPalette.of(ctx);
    return AlertDialog(
      insetPadding: const EdgeInsets.all(16),
      scrollable: true,
      title: Text(zh ? '移至卷末尾' : 'Move to End of Volume'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            if (current.isNotEmpty)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => Navigator.pop(ctx, ''),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: palette.elevatedBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Text(zh ? '未分卷' : 'Ungrouped'),
                ),
              ),
            for (final v in volumes)
              if (v.id != current)
                InkWell(
                  key: ValueKey('book-move-${v.id}'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => Navigator.pop(ctx, v.id),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: palette.elevatedBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: palette.hairline),
                    ),
                    child: Text(v.title),
                  ),
                ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
      ],
    );
  },
);

Future<bool> _confirmBookAction(
  BuildContext context,
  bool zh,
  String title,
  String details,
  bool deleting,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.all(16),
        scrollable: true,
        title: Text(title),
        content: Text(details),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            key: const ValueKey('book-confirm'),
            style: deleting
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              deleting ? (zh ? '删除' : 'Delete') : (zh ? '合并' : 'Merge'),
            ),
          ),
        ],
      ),
    ) ??
    false;
