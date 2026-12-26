import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/theme/app_theme.dart';
import 'studio_controls.dart';

// Wrap a nullable value so dismissing the menu can't be confused with a
// special action (all / new) or selecting Uncategorized ('').
typedef _CategoryChoice = ({String? name});

String _label(String? name, bool zh) => switch (name) {
  null => zh ? '全部分类' : 'All categories',
  '' => zh ? '未分类' : 'Uncategorized',
  _ => name,
};

IconData _icon(String? name) => switch (name) {
  null => Icons.folder_copy_outlined,
  '' => Icons.inbox_outlined,
  _ => Icons.folder_open_outlined,
};

List<PopupMenuEntry<_CategoryChoice>> _choices(
  BuildContext context,
  AppController controller,
  String? current, {
  bool showAll = false,
}) {
  final zh = controller.strings.zh;
  final counts = <String, int>{};
  final presets = controller.presets;
  for (final preset in presets) {
    final category = preset.group?.trim() ?? '';
    counts[category] = (counts[category] ?? 0) + 1;
  }
  final palette = StudioPalette.of(context);
  final primary = Theme.of(context).colorScheme.primary;
  final categories = controller.presetCategories;
  final itemHeight = DesktopPlatform.isMobile ? 48.0 : 38.0;
  return [
    if (!showAll)
      PopupMenuItem(
        value: (name: null),
        height: itemHeight,
        child: Row(
          children: [
            Icon(Icons.create_new_folder_outlined, size: 16, color: primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                zh ? '新建分类' : 'New category',
                style: TextStyle(fontSize: 13, color: primary),
              ),
            ),
          ],
        ),
      ),
    for (final name in <String?>[if (showAll) null, '', ...categories])
      PopupMenuItem(
        value: (name: name),
        height: itemHeight,
        child: Row(
          children: [
            Icon(
              name == current ? Icons.check_rounded : _icon(name),
              size: 16,
              color: name == current ? primary : palette.mutedText,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _label(name, zh),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: name == current ? primary : null,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              (name == null ? presets.length : counts[name] ?? 0).toString(),
              style: StudioFonts.monoStyle(size: 11, color: palette.mutedText),
            ),
          ],
        ),
      ),
  ];
}

/// The same compact filter is used in the studio dock and the library.
class PresetCategoryFilter extends StatelessWidget {
  const PresetCategoryFilter({
    super.key,
    required this.controller,
    required this.value,
    required this.onChanged,
  });

  final AppController controller;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final presets = controller.presets;
    final count = value == null
        ? presets.length
        : presets.where((p) => (p.group?.trim() ?? '') == value).length;
    final active = value != null;
    final fg = active ? primary : palette.mutedText;
    return PopupMenuButton<_CategoryChoice>(
      tooltip: zh ? '筛选预设分类' : 'Filter by preset category',
      onOpened: _hideMobileKeyboard,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(minWidth: 210, maxWidth: 320),
      itemBuilder: (ctx) => _choices(ctx, controller, value, showAll: true),
      onSelected: (choice) => onChanged(choice.name),
      child: Container(
        height: DesktopPlatform.isMobile ? 44 : 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active ? palette.accentSoft : palette.inputBg,
          border: Border.all(
            color: active ? primary.withValues(alpha: 0.43) : palette.hairline,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(_icon(value), size: 16, color: fg),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                _label(value, zh),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: active ? primary : null,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text('$count', style: StudioFonts.monoStyle(size: 11, color: fg)),
            const SizedBox(width: 6),
            Icon(Icons.expand_more_rounded, color: fg, size: 17),
          ],
        ),
      ),
    );
  }
}

// Popup menus are laid out against the entire screen, including the area
// behind the keyboard. Drop text focus before opening a category list.
void _hideMobileKeyboard() {
  if (DesktopPlatform.isMobile) FocusManager.instance.primaryFocus?.unfocus();
}

class PresetCategoryMenuButton extends StatelessWidget {
  const PresetCategoryMenuButton({
    super.key,
    required this.controller,
    required this.onSelected,
    this.current,
    this.tooltip,
    this.icon = Icons.expand_more_rounded,
  });

  final AppController controller;
  final ValueChanged<String> onSelected;
  final String Function()? current;
  final String? tooltip;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    return PopupMenuButton<_CategoryChoice>(
      padding: EdgeInsets.zero,
      tooltip: tooltip ?? (zh ? '选择预设分类' : 'Choose preset category'),
      onOpened: _hideMobileKeyboard,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(minWidth: 210, maxWidth: 320),
      icon: Icon(icon, size: 17),
      itemBuilder: (ctx) => _choices(ctx, controller, current?.call()),
      onSelected: (choice) async {
        final name =
            choice.name ?? await _showCategoryNameDialog(context, controller);
        if (context.mounted && name != null) onSelected(name);
      },
    );
  }
}

/// A category is created with its first preset. Free text keeps old groups
/// editable, and the menu lets users reuse a name without retyping it.
class PresetCategoryField extends StatelessWidget {
  const PresetCategoryField({
    super.key,
    required this.controller,
    required this.textController,
    this.onChanged,
  });

  final AppController controller;
  final TextEditingController textController;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    return TextField(
      controller: textController,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: zh ? '预设分类' : 'Category',
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: zh ? '未分类' : 'Uncategorized',
        suffixIconConstraints: BoxConstraints.tightFor(
          width: DesktopPlatform.isMobile ? 44 : 34,
          height: DesktopPlatform.isMobile ? 44 : 34,
        ),
        suffixIcon: PresetCategoryMenuButton(
          controller: controller,
          current: () => textController.text.trim(),
          onSelected: (name) {
            if (name == textController.text) return;
            textController.value = TextEditingValue(
              text: name,
              selection: TextSelection.collapsed(offset: name.length),
            );
            onChanged?.call(name);
          },
        ),
      ),
    );
  }
}

Future<Preset?> showSaveStudioPresetDialog(
  BuildContext context,
  AppController controller,
) async {
  final zh = controller.strings.zh;
  final initialCategory = controller.libraryTabIndex == 2
      ? controller.studioPresetCategory
      : null;
  final name = TextEditingController(
    text: controller.activePresetName.isNotEmpty
        ? controller.activePresetName
        : '${zh ? '预设' : 'Preset'} ${controller.presets.length + 1}',
  );
  final group = TextEditingController(text: initialCategory);
  try {
    final save = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(zh ? '保存当前工坊为整套预设' : 'Save Current Studio as Preset'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: zh ? '预设名称' : 'Preset name',
                ),
              ),
              const SizedBox(height: 14),
              PresetCategoryField(
                controller: controller,
                textController: group,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '保存' : 'Save'),
          ),
        ],
      ),
    );
    if (save != true) return null;
    final saved = controller.createPresetFromStudio(
      name: name.text,
      group: group.text,
    );
    if (controller.libraryTabIndex == 2 &&
        (initialCategory != null || saved.group != null)) {
      controller.setStudioPresetCategory(saved.group ?? '');
    }
    return saved;
  } finally {
    name.dispose();
    group.dispose();
  }
}

Future<String?> showMovePresetsDialog(
  BuildContext context,
  AppController controller, {
  required int count,
  String? initialCategory,
}) async {
  final zh = controller.strings.zh;
  final group = TextEditingController(text: initialCategory);
  try {
    return await showEditorDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(zh ? '移至分类' : 'Move to category'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                zh
                    ? '为 $count 个预设选择已有分类，或输入新分类名。留空移至「未分类」。'
                    : 'Choose or type a category for $count preset(s). Leave blank to uncategorize.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              PresetCategoryField(
                controller: controller,
                textController: group,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, group.text.trim()),
            child: Text(zh ? '移动' : 'Move'),
          ),
        ],
      ),
    );
  } finally {
    group.dispose();
  }
}

Future<String?> showRenamePresetCategoryDialog(
  BuildContext context,
  AppController controller,
  String name,
) => _showCategoryNameDialog(context, controller, name: name);

Future<String?> _showCategoryNameDialog(
  BuildContext context,
  AppController controller, {
  String name = '',
}) async {
  final zh = controller.strings.zh;
  final isNew = name.isEmpty;
  final text = TextEditingController(text: name)
    ..selection = TextSelection(baseOffset: 0, extentOffset: name.length);
  try {
    return await showEditorDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, update) {
          final next = text.text.trim();
          final duplicate =
              next != name && controller.presetCategories.contains(next);
          final canSave = next.isNotEmpty && next != name && !duplicate;
          void save() {
            if (canSave) Navigator.pop(ctx, next);
          }

          return AlertDialog(
            scrollable: true,
            title: Text(
              isNew
                  ? (zh ? '新建分类' : 'New category')
                  : (zh ? '重命名分类' : 'Rename category'),
            ),
            content: SizedBox(
              width: 360,
              child: TextField(
                controller: text,
                autofocus: true,
                onChanged: (_) => update(() {}),
                onSubmitted: (_) => save(),
                decoration: InputDecoration(
                  labelText: zh ? '分类名称' : 'Category name',
                  errorText: duplicate
                      ? (zh ? '分类名称已存在' : 'Category already exists')
                      : null,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                onPressed: canSave ? save : null,
                child: Text(isNew ? (zh ? '确定' : 'OK') : (zh ? '保存' : 'Save')),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    text.dispose();
  }
}

Future<bool> confirmDeletePresetCategory(
  BuildContext context,
  AppController controller,
  String name,
) async {
  final zh = controller.strings.zh;
  final count = controller.presets.where((p) => p.group?.trim() == name).length;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(zh ? '删除分类「$name」？' : 'Delete category “$name”?'),
          content: Text(
            zh
                ? '分类下的 $count 个预设会移到「未分类」，预设内容和星标都会保留。'
                : 'Move all $count presets to Uncategorized and preserve their contents and stars.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '删除分类' : 'Delete category'),
            ),
          ],
        ),
      ) ??
      false;
}
