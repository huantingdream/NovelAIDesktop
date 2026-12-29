import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/category_browser_dialog.dart';
import 'studio_controls.dart';

// Keep level names separate. Existing categories may themselves contain '/'.
typedef _CategoryChoice = ({String? name, String? subgroup});
typedef PresetDestination = ({String category, String subgroup});

String presetCategoryPath(Preset p) {
  final group = p.group?.trim() ?? '';
  final child = p.subgroup;
  return child == null ? group : '$group / $child';
}

String _label(String? name, bool zh, [String? subgroup]) => switch (name) {
  null => zh ? '全部分类' : 'All categories',
  '' => zh ? '未分类' : 'Uncategorized',
  _ when subgroup == null => name,
  _ =>
    "$name / ${subgroup.isEmpty ? (zh ? '直属预设' : 'Direct presets') : subgroup}",
};

IconData _icon(String? name) => switch (name) {
  null => Icons.folder_copy_outlined,
  '' => Icons.inbox_outlined,
  _ => Icons.folder_open_outlined,
};

// A menu can show a single level for editing, or the whole tree for filtering
// and saving from the gallery. Count each preset once even for large libraries.
List<PopupMenuEntry<_CategoryChoice>> _choices(
  BuildContext context,
  AppController controller,
  String? current, {
  String? currentSubgroup,
  String? parent,
  bool showAll = false,
  bool tree = false,
}) {
  final zh = controller.strings.zh;
  final counts = <String, int>{};
  final direct = <String, Map<String, int>>{};
  final presets = controller.presets;
  for (final preset in presets) {
    final category = preset.group?.trim() ?? '';
    final subgroup = preset.subgroup ?? '';
    counts[category] = (counts[category] ?? 0) + 1;
    final children = direct[category] ??= {};
    children[subgroup] = (children[subgroup] ?? 0) + 1;
  }
  final palette = StudioPalette.of(context);
  final primary = Theme.of(context).colorScheme.primary;
  final itemHeight = DesktopPlatform.isMobile ? 48.0 : 38.0;
  final childOnly = parent != null;
  final categories = childOnly
      ? [parent]
      : (counts.keys.where((s) => s.isNotEmpty).toList()..sort());
  final directLabel = zh ? '直属预设' : 'Direct presets';

  PopupMenuItem<_CategoryChoice> item(
    String? group,
    String? child,
    String label,
    int? count, {
    bool action = false,
  }) {
    final active = !action && group == current && child == currentSubgroup;
    final indented = tree && child != null;
    return PopupMenuItem<_CategoryChoice>(
      value: (name: group, subgroup: child),
      height: itemHeight,
      child: Padding(
        padding: EdgeInsets.only(left: indented ? 17 : 0),
        child: Row(
          children: [
            Icon(
              action
                  ? Icons.create_new_folder_outlined
                  : active
                  ? Icons.check_rounded
                  : child != null
                  ? Icons.subdirectory_arrow_right_rounded
                  : _icon(group),
              size: 16,
              color: active || action ? primary : palette.mutedText,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: active || action ? primary : null,
                ),
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 10),
              Text(
                '$count',
                style: StudioFonts.monoStyle(
                  size: 11,
                  color: palette.mutedText,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  final rows = <PopupMenuEntry<_CategoryChoice>>[];
  if (showAll) {
    rows.add(item(null, null, _label(null, zh), presets.length));
  } else {
    rows.add(
      item(
        null,
        null,
        childOnly
            ? (zh ? '新建子分类' : 'New subcategory')
            : (zh ? '新建分类' : 'New category'),
        null,
        action: true,
      ),
    );
    // In the gallery one menu covers both levels. The second action opens
    // the same pair of editable fields as the Studio and Library.
    if (tree) {
      rows.add(
        item(null, '', zh ? '新建子分类' : 'New subcategory', null, action: true),
      );
    }
  }
  if (!childOnly) rows.add(item('', null, _label('', zh), counts[''] ?? 0));
  for (final group in categories) {
    final nested = direct[group] ?? const <String, int>{};
    if (!childOnly) rows.add(item(group, null, group, counts[group]));
    if (!tree && !childOnly) continue;
    final children = nested.keys.where((s) => s.isNotEmpty).toList()..sort();
    final directSelected = current == group && currentSubgroup == '';
    if (childOnly ||
        (showAll &&
            (children.isNotEmpty || directSelected) &&
            nested.containsKey(''))) {
      rows.add(item(group, '', directLabel, nested[''] ?? 0));
    }
    for (final child in children) {
      rows.add(item(group, child, child, nested[child]));
    }
  }
  return rows;
}

/// The same compact filter is used in the studio dock and the library.
class PresetCategoryFilter extends StatelessWidget {
  const PresetCategoryFilter({
    super.key,
    required this.controller,
    required this.value,
    this.subgroup,
    required this.onChanged,
  });

  final AppController controller;
  final String? value;
  final String? subgroup;
  final void Function(String? category, String? subgroup) onChanged;

  static Future<void> openBrowser({
    required BuildContext context,
    required AppController controller,
    required String? value,
    String? subgroup,
    required void Function(String? category, String? subgroup) onChanged,
  }) async {
    _hideMobileKeyboard();
    final zh = controller.strings.zh;
    final presets = controller.presets;
    final counts = <String, int>{};
    final direct = <String, Map<String, int>>{};
    for (final preset in presets) {
      final category = preset.group?.trim() ?? '';
      final child = preset.subgroup ?? '';
      counts[category] = (counts[category] ?? 0) + 1;
      final nested = direct[category] ??= {};
      nested[child] = (nested[child] ?? 0) + 1;
    }
    final categories = counts.keys.where((s) => s.isNotEmpty).toList()..sort();
    final directLabel = zh ? '直属预设' : 'Direct presets';
    final entries = <CategoryBrowserEntry<_CategoryChoice>>[
      CategoryBrowserEntry<_CategoryChoice>(
        value: (name: null, subgroup: null),
        label: _label(null, zh),
        count: presets.length,
        icon: Icons.folder_copy_outlined,
        selected: value == null && subgroup == null,
      ),
      CategoryBrowserEntry<_CategoryChoice>(
        value: (name: '', subgroup: null),
        label: _label('', zh),
        count: counts[''] ?? 0,
        icon: Icons.inbox_outlined,
        selected: value == '' && subgroup == null,
      ),
    ];
    for (final group in categories) {
      final nested = direct[group] ?? const <String, int>{};
      final children = nested.keys.where((s) => s.isNotEmpty).toList()..sort();
      final directSelected = value == group && subgroup == '';
      final childEntries = <CategoryBrowserEntry<_CategoryChoice>>[
        if ((children.isNotEmpty || directSelected) && nested.containsKey(''))
          CategoryBrowserEntry<_CategoryChoice>(
            value: (name: group, subgroup: ''),
            label: directLabel,
            searchLabel: '$group / $directLabel',
            searchText: '$group $directLabel',
            count: nested[''] ?? 0,
            indented: true,
            selected: directSelected,
          ),
        for (final child in children)
          CategoryBrowserEntry<_CategoryChoice>(
            value: (name: group, subgroup: child),
            label: child,
            searchLabel: '$group / $child',
            searchText: '$group $child $group / $child',
            count: nested[child] ?? 0,
            indented: true,
            selected: value == group && subgroup == child,
          ),
      ];
      entries.add(
        CategoryBrowserEntry<_CategoryChoice>(
          value: (name: group, subgroup: null),
          label: group,
          count: counts[group] ?? 0,
          icon: Icons.folder_open_outlined,
          selected: value == group && subgroup == null,
          children: childEntries,
        ),
      );
    }
    final choice = await showCategoryBrowserDialog<_CategoryChoice>(
      context: context,
      title: zh
          ? '选择预设分类 (${categories.length})'
          : 'Preset categories (${categories.length})',
      searchHint: zh ? '搜索预设分类或子分类' : 'Find preset category or subcategory',
      emptyLabel: zh ? '没有匹配的预设分类' : 'No matching preset categories',
      zh: zh,
      entries: entries,
    );
    if (choice != null) onChanged(choice.name, choice.subgroup);
  }

  Future<void> _openBrowser(BuildContext context) => openBrowser(
    context: context,
    controller: controller,
    value: value,
    subgroup: subgroup,
    onChanged: onChanged,
  );

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final presets = controller.presets;
    final count = value == null
        ? presets.length
        : presets
              .where(
                (p) =>
                    (p.group?.trim() ?? '') == value &&
                    (subgroup == null || (p.subgroup ?? '') == subgroup),
              )
              .length;
    final active = value != null;
    final fg = active ? primary : palette.mutedText;
    return Tooltip(
      message: zh ? '筛选预设分类' : 'Filter by preset category',
      child: Material(
        color: active ? palette.accentSoft : palette.inputBg,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          hoverColor: palette.hoverBg,
          splashFactory: NoSplash.splashFactory,
          onTap: () => _openBrowser(context),
          child: Container(
            height: DesktopPlatform.isMobile ? 40 : 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border.all(
                color: active
                    ? primary.withValues(alpha: 0.43)
                    : palette.hairline,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(_icon(value), size: 15, color: fg),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    _label(value, zh, subgroup),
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
                Text(
                  '$count',
                  style: StudioFonts.monoStyle(size: 11, color: fg),
                ),
                if (active) ...[
                  const SizedBox(width: 4),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(null, null),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(Icons.close_rounded, color: fg, size: 14),
                    ),
                  ),
                ] else ...[
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more_rounded, color: fg, size: 17),
                ],
              ],
            ),
          ),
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
    this.parent,
    this.includeSubgroups = false,
    this.current,
    this.tooltip,
    this.icon = Icons.expand_more_rounded,
  });

  final AppController controller;
  final void Function(String category, String? subgroup) onSelected;
  final String? parent;
  final bool includeSubgroups;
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
      itemBuilder: (ctx) => _choices(
        ctx,
        controller,
        parent ?? current?.call(),
        currentSubgroup: parent != null ? current?.call() : null,
        parent: parent,
        tree: includeSubgroups,
      ),
      onSelected: (choice) async {
        if (includeSubgroups && choice.name == null && choice.subgroup == '') {
          final target = await _showDestinationDialog(
            context,
            controller,
            count: null,
          );
          if (context.mounted && target != null) {
            onSelected(target.category, target.subgroup);
          }
          return;
        }
        if (choice.name != null) {
          onSelected(choice.name!, choice.subgroup);
          return;
        }
        final name = await _showCategoryNameDialog(
          context,
          controller,
          parent: parent,
        );
        if (!context.mounted || name == null) return;
        onSelected(parent ?? name, parent == null ? null : name);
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
          onSelected: (name, _) {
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

/// Create the first child by typing, or choose a sibling of the selected parent.
class PresetSubgroupField extends StatelessWidget {
  const PresetSubgroupField({
    super.key,
    required this.controller,
    required this.parent,
    required this.textController,
    this.onChanged,
  });

  final AppController controller;
  final String parent;
  final TextEditingController textController;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = controller.strings.t;
    final size = DesktopPlatform.isMobile ? 44.0 : 34.0;
    final hasParent = parent.trim().isNotEmpty;
    return TextField(
      controller: textController,
      enabled: hasParent,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: t('预设子分类', 'Subcategory'),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: hasParent
            ? t('留空归入主分类', 'Leave blank for direct presets')
            : t('先填写主分类', 'Enter a category first'),
        suffixIconConstraints: BoxConstraints.tightFor(
          width: size,
          height: size,
        ),
        suffixIcon: hasParent
            ? PresetCategoryMenuButton(
                controller: controller,
                parent: parent,
                tooltip: t('选择预设子分类', 'Choose preset subcategory'),
                current: () => textController.text.trim(),
                onSelected: (group, child) {
                  if (parent != group ||
                      child == null ||
                      child == textController.text) {
                    return;
                  }
                  textController.value = TextEditingValue(
                    text: child,
                    selection: TextSelection.collapsed(offset: child.length),
                  );
                  onChanged?.call(child);
                },
              )
            : null,
      ),
    );
  }
}

class PresetCategoryFields extends StatelessWidget {
  const PresetCategoryFields({
    super.key,
    required this.controller,
    required this.textController,
    required this.subgroupController,
    this.onChanged,
  });
  final AppController controller;
  final TextEditingController textController;
  final TextEditingController subgroupController;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: textController,
      builder: (ctx, value, _) {
        final parent = value.text.trim();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            PresetCategoryField(
              controller: controller,
              textController: textController,
              onChanged: (text) {
                if (text.trim() != parent) subgroupController.clear();
                onChanged?.call(text);
              },
            ),
            if (parent.isNotEmpty) ...[
              const SizedBox(height: 14),
              PresetSubgroupField(
                controller: controller,
                parent: parent,
                textController: subgroupController,
                onChanged: onChanged,
              ),
            ],
          ],
        );
      },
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
  final subgroup = TextEditingController(
    text: initialCategory == null ? null : controller.studioPresetSubgroup,
  );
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
              PresetCategoryFields(
                controller: controller,
                textController: group,
                subgroupController: subgroup,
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
      subgroup: subgroup.text,
    );
    if (controller.libraryTabIndex == 2 &&
        (initialCategory != null || saved.group != null)) {
      controller.setStudioPresetCategory(
        saved.group ?? '',
        saved.subgroup ??
            (initialCategory == saved.group &&
                    controller.studioPresetSubgroup == ''
                ? ''
                : null),
      );
    }
    return saved;
  } finally {
    name.dispose();
    group.dispose();
    subgroup.dispose();
  }
}

Future<PresetDestination?> showMovePresetsDialog(
  BuildContext context,
  AppController controller, {
  required int count,
  String? initialCategory,
  String? initialSubgroup,
}) => _showDestinationDialog(
  context,
  controller,
  count: count,
  initialCategory: initialCategory,
  initialSubgroup: initialSubgroup,
);

Future<PresetDestination?> _showDestinationDialog(
  BuildContext context,
  AppController controller, {
  required int? count,
  String? initialCategory,
  String? initialSubgroup,
}) async {
  final t = controller.strings.t;
  final group = TextEditingController(text: initialCategory);
  final subgroup = TextEditingController(text: initialSubgroup);
  final moving = count != null;
  try {
    return await showEditorDialog<PresetDestination>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          PresetDestination destination() => (
            category: group.text.trim(),
            subgroup: group.text.trim().isEmpty ? '' : subgroup.text.trim(),
          );
          return AlertDialog(
            scrollable: true,
            title: Text(
              moving
                  ? t('移至分类', 'Move to category')
                  : t('新建子分类', 'New subcategory'),
            ),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    moving
                        ? t(
                            '为 $count 个预设选择或输入分类和子分类。主分类留空时移至「未分类」。',
                            'Choose or type a category and optional subcategory for $count preset(s). Leave the category blank to uncategorize.',
                          )
                        : t(
                            '先选择或输入主分类，再输入子分类名称。',
                            'Choose or type a category, then enter a subcategory.',
                          ),
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  PresetCategoryFields(
                    controller: controller,
                    textController: group,
                    subgroupController: subgroup,
                    onChanged: (_) => update(() {}),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: moving || destination().subgroup.isNotEmpty
                    ? () => Navigator.pop(ctx, destination())
                    : null,
                child: Text(moving ? t('移动', 'Move') : t('保存', 'Save')),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    group.dispose();
    subgroup.dispose();
  }
}

Future<String?> showRenamePresetCategoryDialog(
  BuildContext context,
  AppController controller,
  String name, {
  String? parent,
}) => _showCategoryNameDialog(context, controller, name: name, parent: parent);

Future<String?> _showCategoryNameDialog(
  BuildContext context,
  AppController controller, {
  String name = '',
  String? parent,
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
          bool isDuplicate(String value) =>
              value != name &&
              (parent == null
                      ? controller.presetCategories
                      : controller.presetSubgroups(parent))
                  .contains(value);
          final duplicate = isDuplicate(next);
          final canSave = next.isNotEmpty && next != name && !duplicate;
          void save() {
            final value = text.text.trim();
            if (value.isNotEmpty && value != name && !isDuplicate(value)) {
              Navigator.pop(ctx, value);
            }
          }

          return AlertDialog(
            scrollable: true,
            title: Text(
              parent != null
                  ? (isNew
                        ? (zh ? '新建子分类' : 'New subcategory')
                        : (zh ? '重命名子分类' : 'Rename subcategory'))
                  : isNew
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
                  labelText: parent == null
                      ? (zh ? '分类名称' : 'Category name')
                      : (zh ? '子分类名称' : 'Subcategory name'),
                  helperText: parent,
                  errorText: duplicate
                      ? (parent == null
                            ? (zh ? '分类名称已存在' : 'Category already exists')
                            : (zh ? '子分类名称已存在' : 'Subcategory already exists'))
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
  String name, {
  String? parent,
}) async {
  final zh = controller.strings.zh;
  final count = controller
      .filterPresets(
        category: parent ?? name,
        subgroup: parent == null ? null : name,
      )
      .length;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(
            parent == null
                ? (zh ? '删除分类「$name」？' : 'Delete category “$name”?')
                : (zh ? '删除子分类「$name」？' : 'Delete subcategory “$name”?'),
          ),
          content: Text(
            parent != null
                ? (zh
                      ? '将 $count 个预设移回「$parent」，保留内容和星标。'
                      : 'Move $count presets back to “$parent” and keep their contents and stars.')
                : zh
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
              child: Text(
                parent == null
                    ? (zh ? '删除分类' : 'Delete category')
                    : (zh ? '删除子分类' : 'Delete subcategory'),
              ),
            ),
          ],
        ),
      ) ??
      false;
}
