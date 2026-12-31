import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/snippet_tree.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/action_menu_region.dart';
import '../../shared/widgets/category_browser_dialog.dart';
import '../../shared/widgets/preset_categories.dart';
import '../../shared/widgets/prompt_syntax_bar.dart';
import '../../shared/widgets/prompt_tag_field.dart';
import '../../shared/widgets/resizable_split.dart';
import '../../shared/widgets/responsive_pair.dart';
import '../../shared/widgets/studio_controls.dart';

bool _insertStudioSnippet(
  BuildContext context,
  AppController c,
  Snippet snippet,
) =>
    c.applySnippetsToStudio(
      items: [snippet],
      replace: false,
      onRejected: (reason) => showStudioFeedback(context, reason),
    ) >=
    0;

String _categoryLabel(Snippet snippet, bool zh) {
  if (snippet.category.isEmpty) return zh ? '未分类' : 'Uncategorized';
  return (snippet.subgroup ?? '').isEmpty
      ? snippet.category
      : '${snippet.category} / ${snippet.subgroup}';
}

({String shortLabel, Color color}) _targetVisual(SnippetTarget t, bool zh) {
  return switch (t) {
    SnippetTarget.positive => (
      shortLabel: zh ? '基础正向' : 'Base Pos',
      color: const Color(0xFF6B8BFF),
    ),
    SnippetTarget.negative => (
      shortLabel: zh ? '基础反向' : 'Base Neg',
      color: const Color(0xFFFF6B7A),
    ),
    SnippetTarget.character => (
      shortLabel: zh ? '人物正向' : 'Char Pos',
      color: const Color(0xFFA78BFA),
    ),
    SnippetTarget.characterNegative => (
      shortLabel: zh ? '人物反向' : 'Char Neg',
      color: const Color(0xFFF5B041),
    ),
  };
}

/// Dedicated Full-Screen Asset Management Center for Snippets & Presets.
/// Studio's left sidebar stays ultra-fast for inserting/dragging while creating;
/// this page gives full breathing room for organizing categories, subgroups,
/// master-branch outfit trees, batch edits, and detailed preset authoring.
class LibraryManagerPage extends StatelessWidget {
  const LibraryManagerPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    final palette = StudioPalette.of(context);
    final tab = controller.managerTabIndex;
    final width = MediaQuery.sizeOf(context).width;
    final compactTabs =
        width < 380 * MediaQuery.textScalerOf(context).scale(12) / 12;
    String tabLabel(String label, int count) =>
        compactTabs ? label : '$label ($count)';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          color: palette.panelBg,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: StudioSegment<int>(
                  compact: true,
                  items: [
                    (
                      value: 0,
                      icon: Icons.widgets_outlined,
                      label: tabLabel(
                        zh ? '词块管理' : 'Snippets',
                        controller.snippets.length,
                      ),
                    ),
                    (
                      value: 1,
                      icon: Icons.bookmarks_outlined,
                      label: tabLabel(
                        zh ? '预设管理' : 'Presets',
                        controller.presets.length,
                      ),
                    ),
                  ],
                  selected: tab,
                  onChanged: (next) {
                    FocusScope.of(context).unfocus();
                    controller.setManagerTabIndex(next);
                  },
                ),
              ),
              if (width >= 820) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    zh ? '创作页左侧保留速插与拖拽，此页专注批量整理与深度编辑' : 'Full-screen authoring for categories, branches, batch actions & presets',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ],
              StudioTopPill(
                icon: Icons.cleaning_services_outlined,
                label: width >= 720 ? (zh ? '清理重复' : 'Deduplicate') : null,
                tooltip: zh
                    ? '扫描并合并重复词块、预设与相册'
                    : 'Remove duplicate snippets, presets & collections',
                onTap: () {
                  final removed = controller.deduplicateLocalLibrary();
                  showStudioFeedback(
                    context,
                    removed > 0
                        ? (zh
                              ? '已合并清理 $removed 条重复项'
                              : 'Removed $removed duplicate item(s)')
                        : (zh ? '词库、预设与相册均无重复项' : 'No duplicates found'),
                  );
                },
              ),
              const SizedBox(width: 6),
              StudioTopPill(
                icon: Icons.arrow_back_rounded,
                label: width >= 600 ? (zh ? '返回创作台' : 'Back to Studio') : null,
                tooltip: zh ? '返回创作台' : 'Back to Studio',
                onTap: () =>
                    controller.selectDestination(AppDestination.studio),
              ),
            ],
          ),
        ),
        Container(height: 1, color: palette.hairline),
        Expanded(
          child: IndexedStack(
            index: tab,
            children: [
              _SnippetsManagerWorkspace(controller: controller),
              _PresetsManagerWorkspace(controller: controller),
            ],
          ),
        ),
      ],
    );
  }
}

// ===========================================================================
// TAB 0: 3-COLUMN SNIPPETS MANAGER (CATEGORY TREE | LIST | LIVE INSPECTOR)
// ===========================================================================

class _SnippetsManagerWorkspace extends StatefulWidget {
  const _SnippetsManagerWorkspace({required this.controller});
  final AppController controller;

  @override
  State<_SnippetsManagerWorkspace> createState() =>
      _SnippetsManagerWorkspaceState();
}

enum _SnippetSortMode { custom, recent, name }

class _SnippetsManagerWorkspaceState extends State<_SnippetsManagerWorkspace> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _categorySearchCtrl = TextEditingController();
  String _selectedCat = '';
  String _selectedSub = '';
  SnippetTarget? _targetFilter;
  bool _pinnedOnly = false;
  _SnippetSortMode _sortMode = _SnippetSortMode.custom;
  bool _batchMode = false;
  bool _reorderCatsMode = false;
  int _mobilePane = 1; // 0: Categories, 1: List, 2: Editor
  double _categoryWidth = 224;
  double _editorWidth = 416;
  final Set<String> _batchSelectedIds = {};
  final Set<String> _expandedCats = {};
  final Set<String> _collapsedMatches = {};

  String? _editingSnippetId; // null => draft new snippet
  bool _creatingDraft = false;
  String? _draftParentId;
  String? _draftBranchGroup;

  @override
  void didUpdateWidget(covariant _SnippetsManagerWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    final cats = widget.controller.categories;
    if (_selectedCat.isNotEmpty &&
        !cats.any((cat) => cat.name == _selectedCat)) {
      _selectedCat = '';
      _selectedSub = '';
    } else if (_selectedSub.isNotEmpty &&
        _selectedSub != '__ungrouped__' &&
        !cats.any(
          (cat) =>
              cat.name == _selectedCat && cat.subgroups.contains(_selectedSub),
        )) {
      _selectedSub = '';
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _categorySearchCtrl.dispose();
    super.dispose();
  }

  void _selectCategory(String name, [String subgroup = '']) {
    setState(() {
      _selectedCat = name;
      _selectedSub = subgroup;
      _expandedCats.add(name);
      _collapsedMatches.remove(name);
      _mobilePane = 1;
    });
  }

  Future<void> _showCreateCategoryDialog() async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final nameCtrl = TextEditingController();
    var target = SnippetTarget.positive;
    bool? singleCharacter;
    bool? dedicatedCharacterSlot;
    CategorySelectionMode? selectionMode;
    SnippetCategory draft() => SnippetCategory(
      name: nameCtrl.text.trim(),
      target: target,
      singleCharacter: target == SnippetTarget.character
          ? singleCharacter
          : null,
      dedicatedCharacterSlot: target == SnippetTarget.character
          ? dedicatedCharacterSlot
          : null,
      selectionMode: selectionMode,
    );

    final ok = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final clean = nameCtrl.text.trim();
          final duplicate =
              clean.isNotEmpty &&
              c.categories.any(
                (cat) => cat.name.trim().toLowerCase() == clean.toLowerCase(),
              );
          final canCreate = clean.isNotEmpty && !duplicate;
          void submit() {
            if (canCreate) Navigator.pop(ctx, true);
          }

          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 20,
            ),
            title: Text(zh ? '新建词块分类' : 'New Category'),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    onChanged: (_) => setS(() {}),
                    onSubmitted: (_) => submit(),
                    decoration: InputDecoration(
                      labelText: zh ? '分类名称' : 'Category Name',
                      hintText: zh
                          ? '例如：画风 / 角色 / 服装 / 镜头'
                          : 'e.g. Style / Outfits',
                      errorText: duplicate
                          ? (zh ? '该分类名称已存在' : 'Category already exists')
                          : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<SnippetTarget>(
                    initialValue: target,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: zh ? '默认写入归属' : 'Default Target',
                    ),
                    items: SnippetTarget.values
                        .map(
                          (t) => DropdownMenuItem(
                            value: t,
                            child: Text(t.label(zh)),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setS(() => target = v);
                    },
                  ),
                  if (target == SnippetTarget.character) ...[
                    const SizedBox(height: 6),
                    StudioSwitchRow(
                      label: zh ? '角色单选' : 'One character per slot',
                      subtitle: zh ? '同一角色卡内，点击其他人物主词块会替换当前人物，再点同一个可取消。' : 'Pick another character to replace the current one in this slot. Pick the same one again to remove it.',
                      value: draft().singleCharacter,
                      onChanged: (v) => setS(() => singleCharacter = v),
                    ),
                    if (draft().singleCharacter) ...[
                      const SizedBox(height: 6),
                      StudioSwitchRow(
                        label: zh ? '独立角色槽位' : 'Dedicated character slot',
                        subtitle: zh ? '当前角色槽位已有其他角色时，自动写入/新建独立角色卡（如男性角色框）。' : 'Routes to a dedicated role card instead of overwriting the current lead.',
                        value: draft().dedicatedCharacterSlot,
                        onChanged: (v) =>
                            setS(() => dedicatedCharacterSlot = v),
                      ),
                    ],
                  ],
                  if (!draft().singleCharacter) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<CategorySelectionMode>(
                      key: ValueKey('new-cat-mode-${draft().selectionMode}'),
                      initialValue: draft().selectionMode,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: zh ? '插入模式' : 'Selection Mode',
                        helperText: draft().selectionMode.description(zh),
                        helperMaxLines: 2,
                      ),
                      items: CategorySelectionMode.values
                          .map(
                            (m) => DropdownMenuItem(
                              value: m,
                              child: Text(m.label(zh)),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setS(() => selectionMode = v);
                      },
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                onPressed: canCreate ? submit : null,
                child: Text(zh ? '创建' : 'Create'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && ok == true && nameCtrl.text.trim().isNotEmpty) {
      final category = draft();
      c.addCategory(category);
      setState(() {
        _categorySearchCtrl.clear();
        _collapsedMatches.clear();
        _selectedCat = category.name;
        _selectedSub = '';
      });
    }
    nameCtrl.dispose();
  }

  Future<void> _showEmptyCategories(List<SnippetCategory> candidates) async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final selected = <String>{};
    final branchCounts = <String, int>{};
    for (final branches in c.snippetTree.childrenByParent.values) {
      for (final branch in branches) {
        final name = branch.category.trim();
        branchCounts[name] = (branchCounts[name] ?? 0) + 1;
      }
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final all = selected.length == candidates.length;
          return AlertDialog(
            insetPadding: const EdgeInsets.all(16),
            title: Text(zh ? '清理空分类' : 'Clean up empty categories'),
            content: SizedBox(
              width: 420,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: candidates.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          zh
                              ? '以下分类没有主词块。删除分类及其子分组后，分支只会解除分类关联，所有词块和分支链接都会保留。下次同步词库时，其他设备也会删除这些分类。'
                              : 'These categories have no main snippets. Deleting categories and subgroups unassigns their branches. All snippets and branch links stay intact. The next library sync applies these deletions to other devices.',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                        Row(
                          children: [
                            TextButton(
                              onPressed: () => update(() {
                                if (all) {
                                  selected.clear();
                                } else {
                                  selected.addAll(
                                    candidates.map((e) => e.name.trim()),
                                  );
                                }
                              }),
                              child: Text(
                                all
                                    ? (zh ? '取消全选' : 'Clear all')
                                    : (zh ? '全选' : 'Select all'),
                              ),
                            ),
                            const Spacer(),
                            Text('${selected.length} / ${candidates.length}'),
                          ],
                        ),
                        const Divider(height: 1),
                      ],
                    );
                  }
                  final cat = candidates[index - 1];
                  final groups = cat.subgroups.length;
                  final branches = branchCounts[cat.name.trim()] ?? 0;
                  final details = [
                    if (groups > 0)
                      zh
                          ? '$groups 个子分组'
                          : '$groups ${groups == 1 ? 'subgroup' : 'subgroups'}',
                    if (branches > 0)
                      zh
                          ? '$branches 个分支引用'
                          : '$branches ${branches == 1 ? 'branch' : 'branches'}',
                  ];
                  return CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(cat.name),
                    subtitle: details.isEmpty
                        ? null
                        : Text(details.join(' · ')),
                    value: selected.contains(cat.name.trim()),
                    onChanged: (checked) => update(() {
                      if (checked == true) {
                        selected.add(cat.name.trim());
                      } else {
                        selected.remove(cat.name.trim());
                      }
                    }),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                ),
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: Text(zh ? '删除所选' : 'Delete selected'),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || confirmed != true) return;
    final removed = c.deleteEmptyCategories(selected);
    final remaining = c.categories.map((cat) => cat.name).toSet();
    setState(() {
      _expandedCats.retainAll(remaining);
      if (!remaining.contains(_selectedCat)) {
        _selectedCat = '';
        _selectedSub = '';
      }
    });
    showStudioFeedback(
      context,
      zh
          ? '已删除 $removed 个空分类'
          : 'Removed $removed empty ${removed == 1 ? 'category' : 'categories'}',
    );
  }

  Future<void> _showAddSubgroupDialog(String categoryName) async {
    final zh = widget.controller.strings.zh;
    final ctrl = TextEditingController();
    final ok = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          zh ? '为「$categoryName」新增子分组' : 'Add Subgroup to $categoryName',
        ),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: zh ? '子分组名称' : 'Subgroup Name',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '添加' : 'Add'),
          ),
        ],
      ),
    );
    if (mounted && ok == true && ctrl.text.trim().isNotEmpty) {
      widget.controller.addSubgroupToCategory(categoryName, ctrl.text.trim());
      setState(() => _expandedCats.add(categoryName));
    }
    ctrl.dispose();
  }

  Future<void> _showRenameCategoryDialog(String oldName) async {
    final zh = widget.controller.strings.zh;
    final ctrl = TextEditingController(text: oldName);
    final ok = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '重命名分类' : 'Rename Category'),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(labelText: zh ? '新名称' : 'New Name'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '保存' : 'Save'),
          ),
        ],
      ),
    );
    if (mounted && ok == true && ctrl.text.trim().isNotEmpty) {
      final next = ctrl.text.trim();
      final c = widget.controller;
      if (next != oldName &&
          c.categories.any((cat) => cat.name.trim() == next)) {
        showStudioFeedback(context, zh ? '分类名称已存在' : 'Category already exists');
      } else if (c.categories.any((cat) => cat.name == oldName)) {
        c.renameCategory(oldName, next);
        if (_selectedCat == oldName) {
          setState(() => _selectedCat = next);
        }
      }
    }
    ctrl.dispose();
  }

  Future<void> _showBatchMoveDialog() async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final cats = c.categories;
    if (cats.isEmpty || _batchSelectedIds.isEmpty) return;
    var destCat = c.defaultSnippetCategoryName;
    if (destCat.isEmpty) destCat = cats.first.name;
    final subCtrl = TextEditingController();
    final ok = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(
            zh
                ? '批量移动 ${_batchSelectedIds.length} 条词块'
                : 'Move ${_batchSelectedIds.length} Snippets',
          ),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: destCat,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: zh ? '目标分类' : 'Target Category',
                  ),
                  items: cats
                      .map(
                        (x) => DropdownMenuItem(
                          value: x.name,
                          child: Text(x.name, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setS(() => destCat = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: subCtrl,
                  decoration: InputDecoration(
                    labelText: zh ? '子分组（留空清空子分组）' : 'Subgroup (optional)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '确认移动' : 'Move'),
            ),
          ],
        ),
      ),
    );
    if (mounted && ok == true) {
      if (subCtrl.text.trim().isNotEmpty) {
        c.addSubgroupToCategory(destCat, subCtrl.text.trim());
      }
      c.moveSnippetsBatch(
        ids: _batchSelectedIds,
        category: destCat,
        subgroup: subCtrl.text.trim(),
        updateSubgroup: true,
      );
      setState(() {
        _batchSelectedIds.clear();
        _batchMode = false;
      });
    }
    subCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final tree = c.snippetTree;
    final cats = c.categories;
    final q = _searchCtrl.text.trim().toLowerCase();
    final categoryQuery = _categorySearchCtrl.text.trim().toLowerCase();

    final catCounts = <String, int>{};
    final subgroupCounts = <(String, String), int>{};
    final characterCategories = <String>{};
    var starredCount = 0;
    for (final r in tree.roots) {
      if (r.pinned) starredCount++;
      final name = r.category.trim();
      catCounts[name] = (catCounts[name] ?? 0) + 1;
      final group = (name, r.subgroup?.trim() ?? '');
      subgroupCounts[group] = (subgroupCounts[group] ?? 0) + 1;
      if (r.target == SnippetTarget.character) characterCategories.add(name);
    }
    final emptyCats = <SnippetCategory>[];
    final visibleCats = <SnippetCategory>[];
    final matchingSubgroups = <String, List<String>>{};
    for (final cat in cats) {
      if (!catCounts.containsKey(cat.name.trim()) &&
          !c.isFixedCharacterCategory(cat.name)) {
        emptyCats.add(cat);
      }
      if (_reorderCatsMode) continue;
      if (categoryQuery.isNotEmpty) {
        final matches = cat.subgroups
            .where((sub) => sub.toLowerCase().contains(categoryQuery))
            .toList();
        if (matches.isNotEmpty) {
          matchingSubgroups[cat.name] = matches;
        } else if (!cat.name.toLowerCase().contains(categoryQuery)) {
          continue;
        }
      }
      visibleCats.add(cat);
    }

    final visibleRoots =
        tree.roots.where((root) {
          if (_pinnedOnly && !root.pinned) return false;
          if (_targetFilter != null && root.target != _targetFilter) {
            return false;
          }
          if (_selectedCat.isNotEmpty && root.category != _selectedCat) {
            return false;
          }
          if (_selectedCat.isNotEmpty && _selectedSub.isNotEmpty) {
            if (_selectedSub == '__ungrouped__') {
              if ((root.subgroup ?? '').isNotEmpty) return false;
            } else if (root.subgroup != _selectedSub) {
              return false;
            }
          }
          if (q.isEmpty) return true;
          if (root.name.toLowerCase().contains(q) ||
              root.content.toLowerCase().contains(q) ||
              root.category.toLowerCase().contains(q) ||
              (root.subgroup?.toLowerCase().contains(q) ?? false)) {
            return true;
          }
          final kids = tree.childrenByParent[root.id] ?? const [];
          return kids.any(
            (k) =>
                k.name.toLowerCase().contains(q) ||
                k.content.toLowerCase().contains(q) ||
                (k.branchGroup?.toLowerCase().contains(q) ?? false),
          );
        }).toList()..sort((a, b) {
          switch (_sortMode) {
            case _SnippetSortMode.custom:
              return Snippet.compareCustomOrder(a, b);
            case _SnippetSortMode.name:
              if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
              return a.name.compareTo(b.name);
            case _SnippetSortMode.recent:
              if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
              return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
          }
        });

    final selectedSnippet = _creatingDraft
        ? null
        : (_editingSnippetId != null
              ? c.snippets.where((s) => s.id == _editingSnippetId).firstOrNull
              : (visibleRoots.isNotEmpty ? visibleRoots.first : null));

    final categoriesPane = Material(
      color: palette.sidebarBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 8, 8),
            child: Row(
              children: [
                Text(
                  zh ? '分类与子分组' : 'CATEGORIES',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                StudioTopPill(
                  icon: Icons.swap_vert_rounded,
                  tooltip: _reorderCatsMode
                      ? (zh ? '完成分类排序' : 'Finish Sorting')
                      : (zh ? '自定义分类排序' : 'Sort Categories'),
                  active: _reorderCatsMode,
                  onTap: () =>
                      setState(() => _reorderCatsMode = !_reorderCatsMode),
                ),
                const SizedBox(width: 4),
                StudioTopPill(
                  icon: Icons.create_new_folder_outlined,
                  tooltip: zh ? '新建分类' : 'New Category',
                  accent: true,
                  onTap: _showCreateCategoryDialog,
                ),
              ],
            ),
          ),
          if (!_reorderCatsMode)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: TextField(
                key: const ValueKey('library-category-search'),
                controller: _categorySearchCtrl,
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: zh ? '搜索分类或子分组' : 'Find category or group',
                  prefixIcon: const Icon(Icons.search_rounded, size: 15),
                  prefixIconConstraints: const BoxConstraints(minWidth: 30),
                  suffixIconConstraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  suffixIcon: _categorySearchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: zh ? '清空分类搜索' : 'Clear category search',
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.close_rounded, size: 15),
                          onPressed: () => setState(() {
                            _categorySearchCtrl.clear();
                            _collapsedMatches.clear();
                          }),
                        ),
                ),
                onChanged: (_) => setState(_collapsedMatches.clear),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              children: [
                _TreeNavTile(
                  label: zh ? '全部主词块' : 'All Snippets',
                  count: tree.roots.length,
                  icon: Icons.layers_outlined,
                  selected: _selectedCat.isEmpty && !_pinnedOnly,
                  onTap: () => setState(() {
                    _selectedCat = '';
                    _selectedSub = '';
                    _pinnedOnly = false;
                    _mobilePane = 1;
                  }),
                ),
                _TreeNavTile(
                  label: zh ? '星标收藏' : 'Starred',
                  count: starredCount,
                  icon: Icons.star_outline_rounded,
                  selected: _pinnedOnly,
                  onTap: () => setState(() {
                    _pinnedOnly = !_pinnedOnly;
                    _mobilePane = 1;
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Container(height: 1, color: palette.hairline),
          Expanded(
            child: _reorderCatsMode
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        color: palette.accentSoft,
                        child: Text(
                          zh
                              ? '拖拽手柄或点 ↑↓ 调整分类顺序'
                              : 'Drag or tap ↑↓ to sort categories',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: primary,
                          ),
                        ),
                      ),
                      Expanded(
                        child: ReorderableListView.builder(
                          padding: const EdgeInsets.all(8),
                          buildDefaultDragHandles: false,
                          itemCount: cats.length,
                          proxyDecorator: (child, index, animation) => Material(
                            color: Colors.transparent,
                            elevation: 6,
                            borderRadius: BorderRadius.circular(8),
                            child: child,
                          ),
                          onReorderItem: c.reorderCategories,
                          itemBuilder: (_, idx) {
                            final cat = cats[idx];
                            final fixed = c.isFixedCharacterCategory(cat.name);
                            final meta = _targetVisual(cat.target, zh);
                            return Container(
                              key: ValueKey('tree-cat-sort-${cat.name}'),
                              margin: const EdgeInsets.only(bottom: 5),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: palette.panelBg,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: palette.hairline),
                              ),
                              child: Row(
                                children: [
                                  if (fixed)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 5),
                                      child: Icon(
                                        Icons.lock_outline_rounded,
                                        size: 15,
                                        color: palette.mutedText,
                                        semanticLabel: zh
                                            ? '固定分类'
                                            : 'Fixed category',
                                      ),
                                    )
                                  else
                                    ReorderableDragStartListener(
                                      index: idx,
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.grab,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 5,
                                          ),
                                          child: Icon(
                                            Icons.drag_indicator_rounded,
                                            size: 15,
                                            color: palette.mutedText,
                                          ),
                                        ),
                                      ),
                                    ),
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: meta.color,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      cat.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (!fixed) ...[
                                    IconButton(
                                      icon: const Icon(
                                        Icons.arrow_upward_rounded,
                                        size: 13,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 22,
                                        minHeight: 22,
                                      ),
                                      onPressed:
                                          idx == 0 ||
                                              c.isFixedCharacterCategory(
                                                cats[idx - 1].name,
                                              )
                                          ? null
                                          : () => c.reorderCategories(
                                              idx,
                                              idx - 1,
                                            ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.arrow_downward_rounded,
                                        size: 13,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 22,
                                        minHeight: 22,
                                      ),
                                      onPressed: idx == cats.length - 1
                                          ? null
                                          : () => c.reorderCategories(
                                              idx,
                                              idx + 1,
                                            ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      if (visibleCats.isEmpty && categoryQuery.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            zh
                                ? '未找到分类或子分组'
                                : 'No matching categories or groups',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      for (final cat in visibleCats)
                        Builder(
                          key: ValueKey(cat.name),
                          builder: (_) {
                            final fixed = c.isFixedCharacterCategory(cat.name);
                            final matches = matchingSubgroups[cat.name];
                            final subs = matches ?? cat.subgroups;
                            int countIn(String sub) =>
                                subgroupCounts[(cat.name.trim(), sub)] ?? 0;
                            final expanded = matches == null
                                ? _expandedCats.contains(cat.name)
                                : !_collapsedMatches.contains(cat.name);
                            final meta = _targetVisual(cat.target, zh);
                            final modeVis = categoryModeBadge(cat, zh);
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _TreeNavTile(
                                  label: cat.name,
                                  leading: subs.isEmpty
                                      ? SizedBox(
                                          width: DesktopPlatform.isMobile
                                              ? 36
                                              : 20,
                                        )
                                      : IconButton(
                                          tooltip: expanded
                                              ? (zh
                                                    ? '收起「${cat.name}」'
                                                    : 'Collapse ${cat.name}')
                                              : (zh
                                                    ? '展开「${cat.name}」'
                                                    : 'Expand ${cat.name}'),
                                          padding: EdgeInsets.zero,
                                          constraints: BoxConstraints.tightFor(
                                            width: DesktopPlatform.isMobile
                                                ? 36
                                                : 20,
                                            height: DesktopPlatform.isMobile
                                                ? 36
                                                : 26,
                                          ),
                                          icon: Icon(
                                            expanded
                                                ? Icons.expand_more_rounded
                                                : Icons.chevron_right_rounded,
                                            size: 16,
                                          ),
                                          onPressed: () => setState(() {
                                            final toggled = matches == null
                                                ? _expandedCats
                                                : _collapsedMatches;
                                            if (!toggled.add(cat.name)) {
                                              toggled.remove(cat.name);
                                            }
                                          }),
                                        ),
                                  count: catCounts[cat.name.trim()] ?? 0,
                                  dotColor: modeVis.icon == null
                                      ? meta.color
                                      : null,
                                  icon: modeVis.icon,
                                  iconColor: modeVis.color,
                                  badge: modeVis.label,
                                  badgeColor: modeVis.color,
                                  selected:
                                      _selectedCat == cat.name &&
                                      (_selectedSub.isEmpty || !expanded),
                                  trailing: PopupMenuButton<String>(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 24,
                                      minHeight: 26,
                                    ),
                                    iconSize: 14,
                                    icon: Icon(
                                      Icons.more_horiz_rounded,
                                      size: 14,
                                      color: palette.mutedText,
                                    ),
                                    onSelected: (v) async {
                                      if (v == 'sub') {
                                        _showAddSubgroupDialog(cat.name);
                                      } else if (v == 'rename') {
                                        _showRenameCategoryDialog(cat.name);
                                      } else if (v == 'singleCharacter') {
                                        c.setCategorySingleCharacter(
                                          cat.name,
                                          !cat.singleCharacter,
                                        );
                                      } else if (v == 'dedicatedSlot') {
                                        c.setCategoryDedicatedCharacterSlot(
                                          cat.name,
                                          !cat.dedicatedCharacterSlot,
                                        );
                                      } else if (v.startsWith('mode:')) {
                                        final parsed =
                                            CategorySelectionMode.tryParse(
                                              v.substring(5),
                                            );
                                        if (parsed != null) {
                                          c.setCategorySelectionMode(
                                            cat.name,
                                            parsed,
                                          );
                                        }
                                      } else if (v == 'delete') {
                                        final confirmed =
                                            await confirmCategoryRemoval(
                                              context,
                                              name: cat.name,
                                              count: c.snippets
                                                  .where(
                                                    (s) =>
                                                        s.category == cat.name,
                                                  )
                                                  .length,
                                              zh: zh,
                                            );
                                        if (!mounted || !confirmed) return;
                                        c.deleteCategory(cat.name);
                                        if (_selectedCat == cat.name) {
                                          setState(() {
                                            _selectedCat = '';
                                            _selectedSub = '';
                                          });
                                        }
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 'sub',
                                        child: Text(
                                          zh ? '新增子分组' : 'Add Subgroup',
                                        ),
                                      ),
                                      if (!fixed)
                                        PopupMenuItem(
                                          value: 'rename',
                                          child: Text(zh ? '重命名分类' : 'Rename'),
                                        ),
                                      if (cat.target ==
                                              SnippetTarget.character ||
                                          cat.singleCharacter ||
                                          characterCategories.contains(
                                            cat.name,
                                          ))
                                        CheckedPopupMenuItem(
                                          value: 'singleCharacter',
                                          checked: cat.singleCharacter,
                                          child: Text(
                                            zh
                                                ? '角色单选'
                                                : 'One character per slot',
                                          ),
                                        ),
                                      if (cat.singleCharacter)
                                        CheckedPopupMenuItem(
                                          value: 'dedicatedSlot',
                                          checked: cat.dedicatedCharacterSlot,
                                          child: Text(
                                            zh
                                                ? '独立角色槽位'
                                                : 'Dedicated character slot',
                                          ),
                                        ),
                                      if (!cat.singleCharacter) ...[
                                        const PopupMenuDivider(),
                                        for (final mode
                                            in CategorySelectionMode.values)
                                          CheckedPopupMenuItem(
                                            value: 'mode:${mode.name}',
                                            checked: cat.selectionMode == mode,
                                            child: Text(mode.label(zh)),
                                          ),
                                      ],
                                      if (!fixed) ...[
                                        const PopupMenuDivider(),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Text(
                                            zh ? '删除分类' : 'Delete',
                                            style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  onTap: () => _selectCategory(cat.name),
                                ),
                                if (expanded && subs.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: 16,
                                      top: 2,
                                      bottom: 4,
                                    ),
                                    child: Column(
                                      children: [
                                        for (final sub in subs)
                                          _TreeNavTile(
                                            label: sub,
                                            count: countIn(sub),
                                            icon:
                                                Icons.subdirectory_arrow_right,
                                            selected:
                                                _selectedCat == cat.name &&
                                                _selectedSub == sub,
                                            trailing: IconButton(
                                              tooltip: zh
                                                  ? '删除子分组「$sub」'
                                                  : 'Delete subgroup "$sub"',
                                              visualDensity:
                                                  VisualDensity.compact,
                                              padding: EdgeInsets.zero,
                                              constraints:
                                                  const BoxConstraints.tightFor(
                                                    width: 28,
                                                    height: 28,
                                                  ),
                                              onPressed: () async {
                                                final ok = await showDialog<bool>(
                                                  context: context,
                                                  builder: (ctx) => AlertDialog(
                                                    insetPadding:
                                                        const EdgeInsets.all(
                                                          16,
                                                        ),
                                                    title: Text(
                                                      zh
                                                          ? '删除子分组「$sub」？'
                                                          : 'Delete subgroup "$sub"?',
                                                    ),
                                                    content: Text(
                                                      zh
                                                          ? '分组内的词块会保留在「${cat.name}」的未分组下。'
                                                          : 'Snippets inside will be kept under Ungrouped in "${cat.name}".',
                                                    ),
                                                    actions: [
                                                      TextButton(
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                              ctx,
                                                              false,
                                                            ),
                                                        child: Text(
                                                          zh ? '取消' : 'Cancel',
                                                        ),
                                                      ),
                                                      FilledButton(
                                                        style:
                                                            FilledButton.styleFrom(
                                                              backgroundColor:
                                                                  Theme.of(ctx)
                                                                      .colorScheme
                                                                      .error,
                                                            ),
                                                        onPressed: () =>
                                                            Navigator.pop(
                                                              ctx,
                                                              true,
                                                            ),
                                                        child: Text(
                                                          zh ? '删除' : 'Delete',
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                );
                                                if (ok != true || !mounted) {
                                                  return;
                                                }
                                                c.removeSubgroupFromCategory(
                                                  cat.name,
                                                  sub,
                                                );
                                                if (_selectedSub == sub) {
                                                  setState(
                                                    () => _selectedSub = '',
                                                  );
                                                }
                                              },
                                              icon: Icon(
                                                Icons.close_rounded,
                                                size: 14,
                                                color: palette.mutedText,
                                              ),
                                            ),
                                            onTap: () =>
                                                _selectCategory(cat.name, sub),
                                          ),
                                        if (matches == null)
                                          _TreeNavTile(
                                            label: zh ? '未分组' : 'Ungrouped',
                                            count: countIn(''),
                                            icon: Icons.label_off_outlined,
                                            selected:
                                                _selectedCat == cat.name &&
                                                _selectedSub == '__ungrouped__',
                                            onTap: () => _selectCategory(
                                              cat.name,
                                              '__ungrouped__',
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                    ],
                  ),
          ),
          if (emptyCats.isNotEmpty) ...[
            Container(height: 1, color: palette.hairline),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: StudioTopPill(
                    icon: Icons.cleaning_services_outlined,
                    label: zh ? '清理空分类' : 'Clean up empty categories',
                    onTap: () => _showEmptyCategories(emptyCats),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    // 2. Center Snippets List with Search, Target Filters & Batch Toolbar
    final listPane = Material(
      color: palette.canvasBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 9),
            color: palette.panelBg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 160,
                        maxWidth: 320,
                      ),
                      child: TextField(
                        controller: _searchCtrl,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 15,
                          ),
                          hintText: zh
                              ? '搜索标题、提示词、分类或分支...'
                              : 'Search snippets...',
                          suffixIcon: _searchCtrl.text.isNotEmpty
                              ? IconButton(
                                  tooltip: zh ? '清空搜索' : 'Clear search',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 14,
                                  ),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() {});
                                  },
                                )
                              : null,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    StudioTopPill(
                      icon: switch (_sortMode) {
                        _SnippetSortMode.custom => Icons.swap_vert_rounded,
                        _SnippetSortMode.recent => Icons.schedule_rounded,
                        _SnippetSortMode.name => Icons.sort_by_alpha_rounded,
                      },
                      label: switch (_sortMode) {
                        _SnippetSortMode.custom => zh ? '自定义排序' : 'Custom',
                        _SnippetSortMode.recent => zh ? '按修改' : 'Recent',
                        _SnippetSortMode.name => zh ? '按名称' : 'Name',
                      },
                      active: _sortMode == _SnippetSortMode.custom,
                      tooltip: zh
                          ? '点击切换排序方式（自定义排序支持直接拖拽手柄）'
                          : 'Cycle sort mode (Custom supports drag reorder)',
                      onTap: () => setState(() {
                        final vals = _SnippetSortMode.values;
                        _sortMode = vals[(_sortMode.index + 1) % vals.length];
                      }),
                    ),
                    StudioTopPill(
                      icon: Icons.checklist_rounded,
                      label: zh ? '批量整理' : 'Batch',
                      active: _batchMode,
                      onTap: () => setState(() {
                        _batchMode = !_batchMode;
                        _batchSelectedIds.clear();
                      }),
                    ),
                    FilledButton.icon(
                      onPressed: () => setState(() {
                        _creatingDraft = true;
                        _editingSnippetId = null;
                        _draftParentId = null;
                        _draftBranchGroup = null;
                        _mobilePane = 2;
                      }),
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: Text(zh ? '新建词块' : 'New Snippet'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _TargetFilterChip(
                      label: zh ? '全部归属' : 'All Slots',
                      selected: _targetFilter == null,
                      onTap: () => setState(() => _targetFilter = null),
                    ),
                    for (final t in SnippetTarget.values)
                      _TargetFilterChip(
                        label: _targetVisual(t, zh).shortLabel,
                        dotColor: _targetVisual(t, zh).color,
                        selected: _targetFilter == t,
                        onTap: () => setState(() => _targetFilter = t),
                      ),
                    if (_selectedCat.isNotEmpty || _selectedSub.isNotEmpty)
                      InputChip(
                        key: const ValueKey('library-active-filter-chip'),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        avatar: Icon(
                          Icons.folder_open_outlined,
                          size: 13,
                          color: primary,
                        ),
                        label: Text(
                          _selectedSub.isEmpty
                              ? _selectedCat
                              : '$_selectedCat / ${_selectedSub == '__ungrouped__' ? (zh ? '未分组' : 'Ungrouped') : _selectedSub}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: primary,
                          ),
                        ),
                        deleteIconColor: primary,
                        onDeleted: () => setState(() {
                          _selectedCat = '';
                          _selectedSub = '';
                        }),
                      ),
                  ],
                ),
                if (_batchMode) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: palette.accentSoft,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              zh
                                  ? '已选 ${_batchSelectedIds.length} 项'
                                  : '${_batchSelectedIds.length} selected',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: primary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Builder(
                              builder: (_) {
                                final visibleIdSet = visibleRoots
                                    .map((e) => e.id)
                                    .toSet();
                                final allVisibleSelected =
                                    visibleIdSet.isNotEmpty &&
                                    visibleIdSet.every(
                                      _batchSelectedIds.contains,
                                    );
                                return TextButton(
                                  onPressed: () => setState(() {
                                    if (allVisibleSelected) {
                                      _batchSelectedIds.removeAll(visibleIdSet);
                                    } else {
                                      _batchSelectedIds
                                        ..clear()
                                        ..addAll(visibleIdSet);
                                    }
                                  }),
                                  child: Text(
                                    allVisibleSelected
                                        ? (zh ? '取消全选' : 'Clear')
                                        : (zh ? '全选当前' : 'Select All'),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _batchSelectedIds.isEmpty
                                  ? null
                                  : _showBatchMoveDialog,
                              icon: const Icon(
                                Icons.drive_file_move_outlined,
                                size: 14,
                              ),
                              label: Text(zh ? '批量移分类' : 'Move'),
                            ),
                            TextButton.icon(
                              onPressed: _batchSelectedIds.isEmpty
                                  ? null
                                  : () async {
                                      final visibleIdSet = visibleRoots
                                          .map((e) => e.id)
                                          .toSet();
                                      final targets = _batchSelectedIds
                                          .where(visibleIdSet.contains)
                                          .toSet();
                                      if (targets.isEmpty) return;
                                      final ok = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          insetPadding: const EdgeInsets.all(
                                            16,
                                          ),
                                          title: Text(
                                            zh
                                                ? '批量删除 ${targets.length} 条词块？'
                                                : 'Delete ${targets.length} snippets?',
                                          ),
                                          content: Text(
                                            zh ? '删除后将同步移除所选词块，请确认。' : 'This will remove the selected snippets.',
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx, false),
                                              child: Text(zh ? '取消' : 'Cancel'),
                                            ),
                                            FilledButton(
                                              style: FilledButton.styleFrom(
                                                backgroundColor: Theme.of(ctx)
                                                    .colorScheme
                                                    .error,
                                              ),
                                              onPressed: () =>
                                                  Navigator.pop(ctx, true),
                                              child: Text(zh ? '删除' : 'Delete'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (ok != true || !mounted) return;
                                      final n = c.deleteSnippetsBatch(targets);
                                      setState(() {
                                        _batchSelectedIds.clear();
                                        _batchMode = false;
                                      });
                                      showStudioFeedback(
                                        this.context,
                                        zh
                                            ? '已批量删除 $n 条词块'
                                            : 'Deleted $n snippets',
                                      );
                                    },
                              icon: Icon(
                                Icons.delete_outline,
                                size: 14,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              label: Text(
                                zh ? '批量删除' : 'Delete',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          Container(height: 1, color: palette.hairline),
          Expanded(
            child: visibleRoots.isEmpty
                ? Center(
                    child: Text(
                      zh ? '当前筛选下暂无词块，点击右上角「新建词块」创建' : 'No snippets found',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : (_sortMode == _SnippetSortMode.custom && !_batchMode)
                ? ReorderableListView.builder(
                    padding: const EdgeInsets.all(12),
                    buildDefaultDragHandles: false,
                    itemCount: visibleRoots.length,
                    proxyDecorator: (child, index, animation) => Material(
                      color: Colors.transparent,
                      elevation: 6,
                      borderRadius: BorderRadius.circular(9),
                      child: child,
                    ),
                    onReorderItem: (oldIndex, newIndex) {
                      c.reorderSnippets(
                        visibleRoots.map((e) => e.id).toList(),
                        oldIndex,
                        newIndex,
                      );
                    },
                    itemBuilder: (ctx, idx) {
                      final root = visibleRoots[idx];
                      final children =
                          tree.childrenByParent[root.id] ?? const [];
                      final active =
                          !_creatingDraft &&
                          (selectedSnippet?.id == root.id ||
                              selectedSnippet?.parentId == root.id);
                      final meta = _targetVisual(root.target, zh);
                      Widget card(Key menuKey) => Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() {
                            _creatingDraft = false;
                            _editingSnippetId = root.id;
                            if (MediaQuery.sizeOf(context).width < 920) {
                              _mobilePane = 2;
                            }
                          }),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: active
                                  ? palette.accentSoft
                                  : palette.panelBg,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: active ? primary : palette.hairline,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    ReorderableDragStartListener(
                                      index: idx,
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.grab,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 6,
                                          ),
                                          child: Icon(
                                            Icons.drag_indicator_rounded,
                                            size: 16,
                                            color: palette.mutedText,
                                          ),
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () => c.toggleSnippetPin(root.id),
                                      child: Icon(
                                        root.pinned
                                            ? Icons.star_rounded
                                            : Icons.star_border_rounded,
                                        size: 15,
                                        color: root.pinned
                                            ? primary
                                            : palette.mutedText,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        root.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: meta.color.withValues(
                                          alpha: 0.14,
                                        ),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        meta.shortLabel,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: meta.color,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 116,
                                      ),
                                      child: Text(
                                        _categoryLabel(root, zh),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: palette.mutedText,
                                        ),
                                      ),
                                    ),
                                    PopupMenuButton<String>(
                                      key: menuKey,
                                      tooltip: zh ? '词块操作' : 'Actions',
                                      padding: EdgeInsets.zero,
                                      iconSize: 16,
                                      constraints: const BoxConstraints(
                                        minWidth: 26,
                                        minHeight: 26,
                                      ),
                                      icon: Icon(
                                        Icons.more_vert_rounded,
                                        size: 16,
                                        color: palette.mutedText,
                                      ),
                                      onSelected: (v) {
                                        if (v == 'edit') {
                                          setState(() {
                                            _creatingDraft = false;
                                            _editingSnippetId = root.id;
                                            _mobilePane = 2;
                                          });
                                        } else if (v == 'insert') {
                                          if (!_insertStudioSnippet(
                                            context,
                                            c,
                                            root,
                                          )) {
                                            return;
                                          }
                                          showStudioFeedback(
                                            context,
                                            zh
                                                ? '已将「${root.name}」填入创作台'
                                                : 'Inserted "${root.name}"',
                                            actionLabel: zh ? '前往创作' : 'Studio',
                                            onAction: () => c.selectDestination(
                                              AppDestination.studio,
                                            ),
                                          );
                                        } else if (v == 'dup') {
                                          final dup = c.duplicateSnippet(
                                            root.id,
                                          );
                                          if (dup != null) {
                                            showStudioFeedback(
                                              context,
                                              zh
                                                  ? '已复制词块「${dup.name}」'
                                                  : 'Duplicated',
                                            );
                                          }
                                        } else if (v == 'delete') {
                                          final removed = c.deleteSnippet(
                                            root.id,
                                          );
                                          if (removed != null) {
                                            if (_editingSnippetId == root.id) {
                                              setState(
                                                () => _editingSnippetId = null,
                                              );
                                            }
                                            showDeleteUndo(
                                              context,
                                              name: removed.name,
                                              zh: zh,
                                              onUndo: () =>
                                                  c.restoreSnippet(removed),
                                            );
                                          }
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        PopupMenuItem(
                                          value: 'edit',
                                          child: Text(zh ? '编辑详情' : 'Edit'),
                                        ),
                                        PopupMenuItem(
                                          value: 'insert',
                                          child: Text(zh ? '填入创作台' : 'Insert'),
                                        ),
                                        PopupMenuItem(
                                          value: 'dup',
                                          child: Text(
                                            zh ? '复制一份' : 'Duplicate',
                                          ),
                                        ),
                                        const PopupMenuDivider(),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Text(
                                            zh ? '删除词块' : 'Delete',
                                            style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  root.content,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: StudioFonts.monoStyle(
                                    size: 11,
                                    color: palette.mutedText,
                                  ),
                                ),
                                if (children.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.account_tree_outlined,
                                        size: 12,
                                        color: primary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        zh
                                            ? '含 ${children.length} 个换装/配饰分支'
                                            : '${children.length} branch(es)',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: primary,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                      return ActionMenuRegion(
                        key: ValueKey('mgr-${root.id}'),
                        builder: card,
                      );
                    },
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: visibleRoots.length,
                    findItemIndexCallback: listIndexById(
                      visibleRoots.map((root) => root.id),
                    ),
                    separatorBuilder: (_, _) => const SizedBox(height: 7),
                    itemBuilder: (ctx, idx) {
                      final root = visibleRoots[idx];
                      final children =
                          tree.childrenByParent[root.id] ?? const [];
                      final active =
                          !_creatingDraft &&
                          (selectedSnippet?.id == root.id ||
                              selectedSnippet?.parentId == root.id);
                      final meta = _targetVisual(root.target, zh);
                      final checked = _batchSelectedIds.contains(root.id);

                      Widget card(Key menuKey) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (_batchMode) {
                            setState(() {
                              if (checked) {
                                _batchSelectedIds.remove(root.id);
                              } else {
                                _batchSelectedIds.add(root.id);
                              }
                            });
                          } else {
                            setState(() {
                              _creatingDraft = false;
                              _editingSnippetId = root.id;
                              if (MediaQuery.sizeOf(context).width < 920) {
                                _mobilePane = 2;
                              }
                            });
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: active
                                ? palette.accentSoft
                                : palette.panelBg,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: active ? primary : palette.hairline,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (_batchMode) ...[
                                    Checkbox(
                                      value: checked,
                                      visualDensity: VisualDensity.compact,
                                      onChanged: (_) => setState(() {
                                        if (checked) {
                                          _batchSelectedIds.remove(root.id);
                                        } else {
                                          _batchSelectedIds.add(root.id);
                                        }
                                      }),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  GestureDetector(
                                    onTap: () => c.toggleSnippetPin(root.id),
                                    child: Icon(
                                      root.pinned
                                          ? Icons.star_rounded
                                          : Icons.star_border_rounded,
                                      size: 15,
                                      color: root.pinned
                                          ? primary
                                          : palette.mutedText,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      root.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: meta.color.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      meta.shortLabel,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: meta.color,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 116,
                                    ),
                                    child: Text(
                                      _categoryLabel(root, zh),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: palette.mutedText,
                                      ),
                                    ),
                                  ),
                                  if (!_batchMode)
                                    PopupMenuButton<String>(
                                      key: menuKey,
                                      tooltip: zh ? '词块操作' : 'Actions',
                                      padding: EdgeInsets.zero,
                                      iconSize: 16,
                                      constraints: const BoxConstraints(
                                        minWidth: 26,
                                        minHeight: 26,
                                      ),
                                      icon: Icon(
                                        Icons.more_vert_rounded,
                                        size: 16,
                                        color: palette.mutedText,
                                      ),
                                      onSelected: (v) {
                                        if (v == 'edit') {
                                          setState(() {
                                            _creatingDraft = false;
                                            _editingSnippetId = root.id;
                                            _mobilePane = 2;
                                          });
                                        } else if (v == 'insert') {
                                          if (!_insertStudioSnippet(
                                            context,
                                            c,
                                            root,
                                          )) {
                                            return;
                                          }
                                          showStudioFeedback(
                                            context,
                                            zh
                                                ? '已将「${root.name}」填入创作台'
                                                : 'Inserted "${root.name}"',
                                          );
                                        } else if (v == 'delete') {
                                          final removed = c.deleteSnippet(
                                            root.id,
                                          );
                                          if (removed != null) {
                                            showDeleteUndo(
                                              context,
                                              name: removed.name,
                                              zh: zh,
                                              onUndo: () =>
                                                  c.restoreSnippet(removed),
                                            );
                                          }
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        PopupMenuItem(
                                          value: 'edit',
                                          child: Text(zh ? '编辑详情' : 'Edit'),
                                        ),
                                        PopupMenuItem(
                                          value: 'insert',
                                          child: Text(zh ? '填入创作台' : 'Insert'),
                                        ),
                                        const PopupMenuDivider(),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Text(
                                            zh ? '删除词块' : 'Delete',
                                            style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(
                                root.content,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: StudioFonts.monoStyle(
                                  size: 11,
                                  color: palette.mutedText,
                                ),
                              ),
                              if (children.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.account_tree_outlined,
                                      size: 12,
                                      color: primary,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      zh
                                          ? '含 ${children.length} 个换装/配饰分支'
                                          : '${children.length} branch(es)',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: primary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                      return ActionMenuRegion(
                        key: ValueKey(root.id),
                        builder: card,
                      );
                    },
                  ),
          ),
        ],
      ),
    );

    // 3. Right Dedicated Full-Height Snippet & Branch Inspector
    final editorPane = Material(
      color: palette.panelBg,
      child: _SnippetFullEditorPane(
        key: ValueKey(
          _creatingDraft
              ? 'draft-${_draftParentId ?? 'root'}-${_draftBranchGroup ?? ''}'
              : (selectedSnippet?.id ?? 'none'),
        ),
        controller: c,
        snippet: selectedSnippet,
        isNewDraft: _creatingDraft,
        defaultCategory: _selectedCat.isNotEmpty
            ? _selectedCat
            : c.defaultSnippetCategoryName,
        defaultSubgroup:
            _selectedSub.isNotEmpty && _selectedSub != '__ungrouped__'
            ? _selectedSub
            : '',
        draftParentId: _draftParentId,
        draftBranchGroup: _draftBranchGroup,
        onSelectSnippet: (id) => setState(() {
          _creatingDraft = false;
          _editingSnippetId = id;
          _mobilePane = 2;
        }),
        onStartNewBranch: (parent, group) => setState(() {
          _creatingDraft = true;
          _editingSnippetId = null;
          _draftParentId = parent.id;
          _draftBranchGroup = group;
          _mobilePane = 2;
        }),
        onSaved: (savedId) => setState(() {
          _creatingDraft = false;
          _editingSnippetId = savedId;
        }),
        onDeleted: () => setState(() {
          _creatingDraft = false;
          _editingSnippetId = null;
        }),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 920) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                decoration: BoxDecoration(
                  color: palette.sidebarBg,
                  border: Border(bottom: BorderSide(color: palette.hairline)),
                ),
                child: StudioSegment<int>(
                  compact: true,
                  items: [
                    (value: 0, icon: null, label: zh ? '分类' : 'Cats'),
                    (value: 1, icon: null, label: zh ? '词块列表' : 'List'),
                    (value: 2, icon: null, label: zh ? '编辑详情' : 'Editor'),
                  ],
                  selected: _mobilePane,
                  onChanged: (v) => setState(() => _mobilePane = v),
                ),
              ),
              Expanded(
                child: IndexedStack(
                  index: _mobilePane.clamp(0, 2),
                  children: [categoriesPane, listPane, editorPane],
                ),
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _categoryWidth.clamp(180.0, 340.0),
              child: categoriesPane,
            ),
            ResizableSplitHandle(
              onDragDelta: (dx) => setState(
                () =>
                    _categoryWidth = (_categoryWidth + dx).clamp(180.0, 340.0),
              ),
              onDoubleTap: () => setState(() => _categoryWidth = 224),
            ),
            Expanded(child: listPane),
            ResizableSplitHandle(
              onDragDelta: (dx) => setState(
                () => _editorWidth = (_editorWidth - dx).clamp(320.0, 580.0),
              ),
              onDoubleTap: () => setState(() => _editorWidth = 416),
            ),
            SizedBox(
              width: _editorWidth.clamp(320.0, 580.0),
              child: editorPane,
            ),
          ],
        );
      },
    );
  }
}

class _SnippetFullEditorPane extends StatefulWidget {
  const _SnippetFullEditorPane({
    super.key,
    required this.controller,
    required this.snippet,
    required this.isNewDraft,
    required this.defaultCategory,
    required this.defaultSubgroup,
    this.draftParentId,
    this.draftBranchGroup,
    required this.onSelectSnippet,
    required this.onStartNewBranch,
    required this.onSaved,
    required this.onDeleted,
  });

  final AppController controller;
  final Snippet? snippet;
  final bool isNewDraft;
  final String defaultCategory;
  final String defaultSubgroup;
  final String? draftParentId;
  final String? draftBranchGroup;
  final ValueChanged<String> onSelectSnippet;
  final void Function(Snippet parent, String branchGroup) onStartNewBranch;
  final ValueChanged<String> onSaved;
  final VoidCallback onDeleted;

  @override
  State<_SnippetFullEditorPane> createState() => _SnippetFullEditorPaneState();
}

class _SnippetFullEditorPaneState extends State<_SnippetFullEditorPane> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _contentCtrl;
  late final TextEditingController _subCtrl;
  late final TextEditingController _branchGroupCtrl;

  late String _category;
  late SnippetTarget _target;
  late String _parentId;
  late bool _branchDefault;
  late bool _pinned;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    final s = widget.snippet;
    final cats = widget.controller.categories;
    final parent = widget.draftParentId != null
        ? widget.controller.snippets
              .where((x) => x.id == widget.draftParentId)
              .firstOrNull
        : null;

    _nameCtrl = TextEditingController(text: s?.name ?? '');
    _contentCtrl = TextEditingController(text: s?.content ?? '');
    _subCtrl = TextEditingController(
      text: s?.subgroup ?? (widget.isNewDraft ? widget.defaultSubgroup : ''),
    );
    _branchGroupCtrl = TextEditingController(
      text: s?.branchGroup ?? widget.draftBranchGroup ?? '',
    );
    _category = s?.category ?? parent?.category ?? widget.defaultCategory;
    _target =
        s?.target ??
        parent?.target ??
        (cats.where((c) => c.name == _category).firstOrNull?.target ??
            SnippetTarget.positive);
    _parentId = s?.parentId ?? widget.draftParentId ?? '';
    _branchDefault = s?.branchDefault ?? false;
    _pinned = s?.pinned ?? false;
  }

  @override
  void didUpdateWidget(covariant _SnippetFullEditorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Do not recreate a deleted category when saving an already open editor.
    if (_category.isNotEmpty &&
        !widget.controller.categories.any((c) => c.name == _category)) {
      _category = widget.snippet?.category ?? '';
      _subCtrl.text = widget.snippet?.subgroup ?? '';
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _contentCtrl.dispose();
    _subCtrl.dispose();
    _branchGroupCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final c = widget.controller;
    final zh = c.strings.zh;
    if (_nameCtrl.text.trim().isEmpty || _contentCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh ? '请填写词块标题与英文提示词内容' : 'Name and content are required',
          ),
        ),
      );
      return;
    }
    final cleanSub = _subCtrl.text.trim();
    if (cleanSub.isNotEmpty) {
      c.addSubgroupToCategory(_category, cleanSub);
    }
    final base =
        widget.snippet ??
        Snippet(
          id: '',
          name: _nameCtrl.text.trim(),
          category: _category,
          target: _target,
          content: _contentCtrl.text.trim(),
        );
    final updated = base.copyWith(
      name: _nameCtrl.text.trim(),
      category: _category,
      subgroup: cleanSub.isEmpty ? null : cleanSub,
      clearSubgroup: cleanSub.isEmpty,
      target: _target,
      content: _contentCtrl.text.trim(),
      pinned: _pinned,
      parentId: _parentId.isEmpty ? null : _parentId,
      clearParent: _parentId.isEmpty,
      branchGroup: _parentId.isEmpty ? null : _branchGroupCtrl.text.trim(),
      clearBranchGroup:
          _parentId.isEmpty || _branchGroupCtrl.text.trim().isEmpty,
      branchDefault: _parentId.isNotEmpty && _branchDefault,
    );
    final saved = c.upsertSnippet(updated);
    setState(() => _dirty = false);
    widget.onSaved(saved.id);
    showStudioFeedback(
      context,
      zh ? '词块已保存' : 'Snippet saved',
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final cats = c.categories;
    final tree = c.snippetTree;

    if (!widget.isNewDraft && widget.snippet == null) {
      return Center(
        child: Text(
          zh
              ? '选择左侧任意词块开始编辑，或新建词块'
              : 'Select a snippet to edit or create a new one',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }

    final s = widget.snippet;
    final masters = tree.roots.where((r) => r.id != s?.id).toList();
    final parentMaster = _parentId.isNotEmpty
        ? c.snippets.where((x) => x.id == _parentId).firstOrNull
        : null;
    final ownGroups = s != null
        ? (tree.groupsByParent[s.id] ?? const <BranchGroupBucket>[])
        : const <BranchGroupBucket>[];
    final existingSubs = SnippetTreeHelper.subgroupsForCategory(
      _category,
      c.snippets,
      cats,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header
        Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.hairline)),
          ),
          child: Row(
            children: [
              if (parentMaster != null) ...[
                GestureDetector(
                  onTap: () => widget.onSelectSnippet(parentMaster.id),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.arrow_back_rounded, size: 14, color: primary),
                      const SizedBox(width: 4),
                      Text(
                        parentMaster.name,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Text('/', style: TextStyle(color: palette.mutedText)),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  widget.isNewDraft
                      ? (parentMaster != null
                            ? (zh ? '新建分支词块' : 'New Branch')
                            : (zh ? '新建词块' : 'New Snippet'))
                      : (zh ? '编辑词块' : 'Edit Snippet'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 17,
                tooltip: zh ? '星标收藏' : 'Star',
                onPressed: () => setState(() {
                  _pinned = !_pinned;
                  _dirty = true;
                }),
                icon: Icon(
                  _pinned ? Icons.star_rounded : Icons.star_border_rounded,
                  color: _pinned ? primary : palette.mutedText,
                ),
              ),
            ],
          ),
        ),
        // Body
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _nameCtrl,
                  decoration: InputDecoration(
                    labelText: zh
                        ? '词块标题（仅本地展示，绝不发给 AI）'
                        : 'Title (local only)',
                  ),
                  onChanged: (_) => setState(() => _dirty = true),
                ),
                const SizedBox(height: 10),
                ResponsivePair(
                  minRowWidth: 360,
                  spacing: 8,
                  secondFlex: 1,
                  first: DropdownButtonFormField<String>(
                    key: ValueKey('ed-sn-cat-$_category-${cats.length}'),
                    initialValue: cats.any((x) => x.name == _category)
                        ? _category
                        : null,
                    isExpanded: true,
                    hint: Text(
                      zh ? '未分类' : 'Uncategorized',
                      overflow: TextOverflow.ellipsis,
                    ),
                    decoration: InputDecoration(
                      labelText: zh ? '一级分类' : 'Category',
                    ),
                    items: cats
                        .map(
                          (x) => DropdownMenuItem(
                            value: x.name,
                            child: Text(
                              x.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        _category = v;
                        _dirty = true;
                      });
                    },
                  ),
                  second: TextField(
                    controller: _subCtrl,
                    decoration: InputDecoration(
                      labelText: zh ? '二级子分组（可选）' : 'Subgroup',
                    ),
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                ),
                if (existingSubs.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: existingSubs
                        .map(
                          (sub) => ActionChip(
                            label: Text(sub),
                            onPressed: () => setState(() {
                              _subCtrl.text = sub;
                              _dirty = true;
                            }),
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  zh ? '目标写入归属（单击/拖拽时自动路由）' : 'Target Slot (Auto-routed)',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: SnippetTarget.values.map((t) {
                    final meta = _targetVisual(t, zh);
                    final sel = _target == t;
                    return GestureDetector(
                      onTap: () => setState(() {
                        _target = t;
                        _dirty = true;
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4.5,
                        ),
                        decoration: BoxDecoration(
                          color: sel
                              ? meta.color.withValues(alpha: 0.16)
                              : palette.inputBg,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: sel ? meta.color : palette.hairline,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: meta.color,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              meta.shortLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: sel
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: sel ? meta.color : palette.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                PromptTagField(
                  app: c,
                  controller: _contentCtrl,
                  minLines: 5,
                  maxLines: 10,
                  style: StudioFonts.monoStyle(
                    size: 12,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    labelText: zh ? '英文提示词内容' : 'Prompt Content',
                    hintText: '1girl, long silver hair, cinematic lighting...',
                  ),
                  onChanged: (_) => setState(() => _dirty = true),
                ),
                const SizedBox(height: 8),
                PromptSyntaxBar(
                  controller: _contentCtrl,
                  zh: zh,
                  onChanged: (_) => setState(() => _dirty = true),
                ),
                const SizedBox(height: 14),
                Container(height: 1, color: palette.hairline),
                const SizedBox(height: 12),

                // Parent Master selector (make this a branch OR standalone)
                DropdownButtonFormField<String>(
                  key: ValueKey('ed-sn-parent-$_parentId-${masters.length}'),
                  initialValue: masters.any((m) => m.id == _parentId)
                      ? _parentId
                      : '',
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: zh
                        ? '主词块归属（用于角色换装/配件分支）'
                        : 'Parent Master (for outfit branches)',
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(zh ? '作为独立主词块' : 'Standalone Master'),
                    ),
                    ...masters.map(
                      (m) => DropdownMenuItem(
                        value: m.id,
                        child: Text(
                          '${m.name} (${m.category})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) => setState(() {
                    _parentId = v ?? '';
                    _dirty = true;
                  }),
                ),
                if (_parentId.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _branchGroupCtrl,
                    decoration: InputDecoration(
                      labelText: zh
                          ? '分支分组（如 服装 / 发型 / 配饰 / 专属反向）'
                          : 'Branch Group',
                    ),
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: SnippetTreeHelper.suggestedBranchGroups
                        .map(
                          (g) => ActionChip(
                            label: Text(g.name),
                            onPressed: () => setState(() {
                              _branchGroupCtrl.text = g.name;
                              if (g.negative && parentMaster != null) {
                                _target =
                                    SnippetTreeHelper.negativeTargetForMaster(
                                      parentMaster.target,
                                    );
                              }
                              _dirty = true;
                            }),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 6),
                  StudioSwitchRow(
                    label: zh ? '设为该分组默认搭配' : 'Default in branch group',
                    value: _branchDefault,
                    onChanged: (v) => setState(() {
                      _branchDefault = v;
                      _dirty = true;
                    }),
                  ),
                ] else if (s != null) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        Icons.account_tree_outlined,
                        size: 14,
                        color: primary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        zh ? '下属换装 / 配饰分支' : 'Child Branches',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const Spacer(),
                      OutlinedButton.icon(
                        onPressed: () =>
                            widget.onStartNewBranch(s, zh ? '服装' : 'Outfit'),
                        icon: const Icon(Icons.add_rounded, size: 14),
                        label: Text(zh ? '添加分支' : 'Add Branch'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (ownGroups.isEmpty)
                    Text(
                      zh ? '暂无子分支。点击右侧「添加分支」即可为主词块挂接多套服装、发型或专属反向词。' : 'No branches yet. Add outfit, hairstyle, or negative branches.',
                      style: Theme.of(context).textTheme.bodySmall,
                    )
                  else
                    for (final grp in ownGroups) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 7),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: palette.inputBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: palette.hairline),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  grp.name,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () =>
                                      c.toggleBranchGroupMode(s.id, grp.name),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.accentSoft,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      grp.mode == BranchMode.single
                                          ? (zh ? '单选互换' : 'Single')
                                          : (zh ? '多选叠加' : 'Multi'),
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: primary,
                                      ),
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                TextButton(
                                  onPressed: () =>
                                      widget.onStartNewBranch(s, grp.name),
                                  child: Text(zh ? '+ 新建' : '+ Add'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 5,
                              runSpacing: 5,
                              children: grp.items
                                  .map(
                                    (b) => ActionChip(
                                      avatar: b.branchDefault
                                          ? Icon(
                                              Icons.check_circle_rounded,
                                              size: 13,
                                              color: primary,
                                            )
                                          : null,
                                      label: Text(b.name),
                                      onPressed: () =>
                                          widget.onSelectSnippet(b.id),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],
                        ),
                      ),
                    ],
                ],
              ],
            ),
          ),
        ),
        // Sticky Action Bar
        Container(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
          decoration: BoxDecoration(
            color: palette.sidebarBg,
            border: Border(top: BorderSide(color: palette.hairline)),
          ),
          child: OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            children: [
              if (s == null)
                const SizedBox.shrink()
              else
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: zh ? '删除词块' : 'Delete',
                      onPressed: () {
                        final removed = c.deleteSnippet(s.id);
                        widget.onDeleted();
                        if (removed != null) {
                          showDeleteUndo(
                            context,
                            name: removed.name,
                            zh: zh,
                            onUndo: () => c.restoreSnippet(removed),
                          );
                        }
                      },
                      icon: Icon(
                        Icons.delete_outline,
                        size: 17,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    IconButton(
                      tooltip: zh ? '复制一份' : 'Duplicate',
                      onPressed: () {
                        final dup = c.duplicateSnippet(s.id);
                        if (dup != null) widget.onSelectSnippet(dup.id);
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        if (!_insertStudioSnippet(context, c, s)) return;
                        c.selectDestination(AppDestination.studio);
                      },
                      child: Text(zh ? '填入创作台' : 'Insert'),
                    ),
                  ],
                ),
              FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.check_rounded, size: 15),
                label: Text(
                  _dirty ? (zh ? '保存修改 *' : 'Save *') : (zh ? '保存词块' : 'Save'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ===========================================================================
// TAB 1: 2-COLUMN PRESETS MANAGER (LIST | LIVE FULL PRESET EDITOR)
// ===========================================================================

// Apply a local rename or removal to the filter and any open draft, including
// destinations typed into the editor before the change.
class _PresetCategoryEdit {
  const _PresetCategoryEdit(this.category, this.subgroup, this.next);

  final String category;
  final String? subgroup;
  final String next;

  (String?, String?) apply(String? group, String? child) {
    if (group?.trim() != category) return (group, child);
    if (subgroup == null) return (next, next.isEmpty ? null : child);
    return (group, child?.trim() == subgroup ? next : child);
  }
}

class _PresetsManagerWorkspace extends StatefulWidget {
  const _PresetsManagerWorkspace({required this.controller});
  final AppController controller;

  @override
  State<_PresetsManagerWorkspace> createState() =>
      _PresetsManagerWorkspaceState();
}

class _PresetsManagerWorkspaceState extends State<_PresetsManagerWorkspace> {
  final TextEditingController _searchCtrl = TextEditingController();
  final _editorHostKey = GlobalKey();
  String? _category;
  String? _subgroup;
  String? _draftCategory;
  String? _draftSubgroup;
  _PresetCategoryEdit? _categoryEdit;
  final _selectedIds = <String>{};
  bool _batchMode = false;
  bool _pinnedOnly = false;
  String? _editingPresetId;
  Preset? _dirtyPreset;
  String? get _dirtyPresetId => _dirtyPreset?.id;
  Preset? _recoveredDraft;
  Key? _draftKey;
  bool _draftEdited = false;
  bool get _creatingDraft => _draftKey != null;
  int _mobilePane = 0; // 0: List, 1: Editor
  double _presetEditorWidth = 460;

  List<Preset> get _visible => widget.controller.filterPresets(
    category: _category,
    subgroup: _subgroup,
    query: _searchCtrl.text,
    pinnedOnly: _pinnedOnly,
  );

  @override
  void didUpdateWidget(covariant _PresetsManagerWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    final c = widget.controller;
    if (_category != null && _category!.isNotEmpty) {
      final members = c.presets.where((p) => p.group?.trim() == _category);
      if (members.isEmpty) {
        _category = null;
        _subgroup = null;
      } else if (_subgroup != null &&
          !members.any((p) => (p.subgroup ?? '') == _subgroup)) {
        _subgroup = null;
      }
    }
    final edited = _dirtyPreset;
    if (edited != null) {
      _dirtyPreset = c.presets.where((p) => p.id == edited.id).firstOrNull;
      if (_dirtyPreset == null) {
        // A sync deleted the preset. Retain the editor's key and unsaved
        // inputs, but remove the ID so saving cannot undo the deletion.
        _draftKey = ValueKey<String?>(edited.id);
        _recoveredDraft = edited.copyWith(id: '');
        _draftCategory = edited.group;
        _draftSubgroup = edited.subgroup;
        _draftEdited = true;
        _editingPresetId = null;
      }
    }
    if (_selectedIds.isNotEmpty) {
      _selectedIds.retainAll(_visible.map((p) => p.id));
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<bool> _allowEditorChange() async {
    if (_dirtyPresetId == null && !_draftEdited) return true;
    final zh = widget.controller.strings.zh;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(zh ? '放弃未保存的修改？' : 'Discard unsaved changes?'),
        content: Text(
          zh
              ? '继续操作会关闭正在编辑的预设。'
              : 'Continuing will close the current preset editor.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(zh ? '继续编辑' : 'Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(zh ? '放弃修改' : 'Discard'),
          ),
        ],
      ),
    );
    return mounted && discard == true;
  }

  Future<void> _edit(String? id) async {
    if ((id == null || id != _dirtyPresetId) && !await _allowEditorChange()) {
      return;
    }
    if (!mounted ||
        (id != null && !widget.controller.presets.any((p) => p.id == id))) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      if (id != _dirtyPresetId) _dirtyPreset = null;
      _recoveredDraft = null;
      _draftEdited = false;
      _draftKey = id == null ? UniqueKey() : null;
      if (_creatingDraft) {
        _draftCategory = _category;
        _draftSubgroup = _subgroup;
      }
      _editingPresetId = id;
      _mobilePane = 1;
    });
  }

  void _followDestination(String? group, String? subgroup) {
    if (_category == null) return; // Keep an unfiltered list unfiltered.
    final category = group?.trim() ?? '';
    final child = subgroup?.trim() ?? '';
    _category = category;
    _subgroup = category.isEmpty || (child.isEmpty && _subgroup == null)
        ? null
        : child;
  }

  void _reveal(Preset saved) {
    if (DesktopPlatform.isMobile) FocusScope.of(context).unfocus();
    setState(() {
      _batchMode = false;
      _selectedIds.clear();
      _draftEdited = false;
      _draftKey = null;
      _dirtyPreset = null;
      _recoveredDraft = null;
      _editingPresetId = saved.id;
      _followDestination(saved.group, saved.subgroup);
      if (!saved.pinned) _pinnedOnly = false;
      if (_searchCtrl.text.isNotEmpty &&
          !_visible.any((p) => p.id == saved.id)) {
        _searchCtrl.clear();
      }
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selectedIds.add(id)) _selectedIds.remove(id);
    });
  }

  Future<void> _delete(Preset preset, {bool fromEditor = false}) async {
    final c = widget.controller;
    if (_dirtyPresetId == preset.id && !await _allowEditorChange()) return;
    if (!mounted || !identical(c, widget.controller)) return;
    final removed = c.deletePreset(preset.id);
    if (removed == null) return;
    if (fromEditor ||
        _dirtyPresetId == preset.id ||
        _editingPresetId == preset.id) {
      setState(() {
        if (_dirtyPresetId == preset.id) _dirtyPreset = null;
        _editingPresetId = null;
        _mobilePane = 0;
      });
    }
    showDeleteUndo(
      context,
      name: removed.name,
      zh: c.strings.zh,
      onUndo: () => c.restorePreset(removed),
    );
  }

  Future<void> _move(Set<String> ids) async {
    final c = widget.controller;
    final targets = c.presets.where((p) => ids.contains(p.id)).toList();
    if (targets.isEmpty) return;
    final groups = targets.map((p) => p.group?.trim() ?? '').toSet();
    final subgroups = targets.map((p) => p.subgroup?.trim() ?? '').toSet();
    final next = await showMovePresetsDialog(
      context,
      c,
      count: targets.length,
      initialCategory: groups.length == 1 ? groups.single : null,
      initialSubgroup: groups.length == 1 && subgroups.length == 1
          ? subgroups.single
          : null,
    );
    if (next == null || !mounted || !identical(c, widget.controller)) return;
    final count = c.movePresetsToCategory(
      targets.map((p) => p.id),
      next.category,
      subgroup: next.subgroup,
    );
    final t = c.strings.t;
    setState(() {
      _selectedIds.clear();
      _batchMode = false;
      if (count > 0) {
        _followDestination(next.category, next.subgroup);
        if (_searchCtrl.text.isNotEmpty &&
            !_visible.any((p) => ids.contains(p.id))) {
          _searchCtrl.clear();
        }
      }
    });
    // Floating feedback covers the editor's Save button. A dirty editor
    // already shows the new category immediately.
    if (count > 0 && (_dirtyPresetId != null || _creatingDraft)) return;
    showStudioFeedback(
      context,
      count == 0
          ? t('预设分类未更改', 'No categories changed')
          : t('已更新 $count 个预设的分类', 'Updated categories for $count presets'),
    );
  }

  Future<void> _manageCategory(
    String category,
    String? subgroup, {
    required bool delete,
  }) async {
    // Direct presets are a filter, not a category that can be renamed.
    if (category.isEmpty || subgroup == '') return;
    final c = widget.controller;
    final parent = subgroup == null ? null : category;
    final name = subgroup ?? category;
    final String next;
    if (delete) {
      if (!await confirmDeletePresetCategory(
        context,
        c,
        name,
        parent: parent,
      )) {
        return;
      }
      next = '';
    } else {
      final renamed = await showRenamePresetCategoryDialog(
        context,
        c,
        name,
        parent: parent,
      );
      if (renamed == null) return;
      next = renamed.trim();
    }
    if (!mounted || !identical(c, widget.controller)) return;
    final changed = switch ((parent, delete)) {
      (null, true) => c.deletePresetCategory(name),
      (null, false) => c.renamePresetCategory(name, next),
      (final String group, true) => c.deletePresetSubgroup(group, name),
      (final String group, false) => c.renamePresetSubgroup(group, name, next),
    };
    final t = c.strings.t;
    if (!changed) {
      showStudioFeedback(context, t('预设分类未更改', 'No categories changed'));
      return;
    }
    final edit = _PresetCategoryEdit(category, subgroup, next);
    setState(() {
      _categoryEdit = edit;
      final (group, child) = edit.apply(_category, _subgroup);
      _category = group;
      _subgroup = child;
      final (draftGroup, draftChild) = edit.apply(
        _draftCategory,
        _draftSubgroup,
      );
      _draftCategory = draftGroup;
      _draftSubgroup = draftChild;
      if (_searchCtrl.text.isNotEmpty && _visible.isEmpty) _searchCtrl.clear();
    });
    if (_dirtyPresetId != null || _creatingDraft) return;
    showStudioFeedback(context, switch ((parent, delete)) {
      (null, true) => t(
        '分类已删除，预设已移至未分类',
        'Category removed. Presets are now uncategorized.',
      ),
      (null, false) => t('分类已重命名', 'Category renamed'),
      (_, true) => t(
        '子分类已删除，预设已移回上级分类',
        'Subcategory removed. Presets moved back to the parent category.',
      ),
      (_, false) => t('子分类已重命名', 'Subcategory renamed'),
    });
  }

  Future<void> _importFromPng() async {
    final c = widget.controller;
    final zh = c.strings.zh;
    try {
      final file = await FileTransferService.pickBinaryFile(
        acceptedTypeGroups: const [FileTransferService.pngTypeGroup],
      );
      if (!mounted || file == null || !identical(c, widget.controller)) return;
      final meta = PngMetadataParser.parse(file.bytes);
      if (!await _allowEditorChange() || !mounted) return;
      _reveal(
        c.createPresetFromPng(
          meta,
          fileName: file.name,
          group: _category,
          subgroup: _subgroup,
        ),
      );
      showStudioFeedback(
        context,
        zh ? '已从 PNG 解析并创建预设' : 'Preset created from PNG',
      );
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final visible = _visible;
    final category = _category;
    final subgroup = _subgroup;
    final allSelected =
        visible.isNotEmpty && _selectedIds.length == visible.length;
    // Keep the active draft even when filtering or reordering the list.
    final selected = _creatingDraft
        ? _recoveredDraft
        : _dirtyPreset ??
              visible.where((p) => p.id == _editingPresetId).firstOrNull ??
              visible.firstOrNull;

    final toolbar = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 9),
          color: palette.panelBg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              ResponsivePair(
                minRowWidth: 592, // 620 including the list padding
                firstFlex: 3,
                secondFlex: 2,
                first: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 15,
                          ),
                          hintText: zh
                              ? '搜索预设名称、分类或提示词...'
                              : 'Search presets...',
                          suffixIcon: _searchCtrl.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: zh ? '清空搜索' : 'Clear search',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 15,
                                  ),
                                  onPressed: () => setState(() {
                                    _searchCtrl.clear();
                                    _selectedIds.clear();
                                  }),
                                ),
                        ),
                        onChanged: (_) => setState(_selectedIds.clear),
                      ),
                    ),
                    const SizedBox(width: 6),
                    StudioTopPill(
                      icon: _pinnedOnly
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      label: zh ? '仅看星标' : 'Starred',
                      active: _pinnedOnly,
                      onTap: () => setState(() {
                        _pinnedOnly = !_pinnedOnly;
                        _selectedIds.clear();
                      }),
                    ),
                  ],
                ),
                second: Row(
                  children: [
                    Expanded(
                      child: PresetCategoryFilter(
                        controller: c,
                        value: category,
                        subgroup: subgroup,
                        onChanged: (next, child) => setState(() {
                          _category = next;
                          _subgroup = child;
                          _selectedIds.clear();
                        }),
                      ),
                    ),
                    if (category != null &&
                        category.isNotEmpty &&
                        subgroup != '' &&
                        !_batchMode) ...[
                      IconButton(
                        tooltip: subgroup == null
                            ? (zh ? '重命名分类' : 'Rename category')
                            : (zh ? '重命名子分类' : 'Rename subcategory'),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        onPressed: () =>
                            _manageCategory(category, subgroup, delete: false),
                      ),
                      IconButton(
                        tooltip: subgroup == null
                            ? (zh ? '删除分类' : 'Delete category')
                            : (zh ? '删除子分类' : 'Delete subcategory'),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 17,
                        ),
                        onPressed: () =>
                            _manageCategory(category, subgroup, delete: true),
                      ),
                    ],
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StudioTopPill(
                    icon: Icons.checklist_rounded,
                    label: _batchMode
                        ? (zh ? '退出多选' : 'Done')
                        : (zh ? '批量归类' : 'Organize'),
                    active: _batchMode,
                    onTap: () => setState(() {
                      _batchMode = !_batchMode;
                      _selectedIds.clear();
                    }),
                  ),
                  if (_batchMode) ...[
                    TextButton(
                      onPressed: visible.isEmpty
                          ? null
                          : () => setState(() {
                              _selectedIds.clear();
                              if (!allSelected) {
                                _selectedIds.addAll(visible.map((p) => p.id));
                              }
                            }),
                      child: Text(
                        allSelected
                            ? (zh ? '取消全选' : 'Deselect all')
                            : (zh ? '全选当前' : 'Select all'),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _selectedIds.isEmpty
                          ? null
                          : () => _move(
                              _selectedIds.intersection(
                                visible.map((p) => p.id).toSet(),
                              ),
                            ),
                      icon: const Icon(
                        Icons.drive_file_move_outlined,
                        size: 15,
                      ),
                      label: Text(
                        zh
                            ? '移至分类 (${_selectedIds.length})'
                            : 'Move (${_selectedIds.length})',
                      ),
                    ),
                  ] else ...[
                    OutlinedButton.icon(
                      onPressed: _importFromPng,
                      icon: const Icon(Icons.image_search_outlined, size: 14),
                      label: Text(zh ? '从 PNG 建预设' : 'From PNG'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        if (!await _allowEditorChange() || !mounted) return;
                        _reveal(
                          c.createPresetFromStudio(
                            name: zh
                                ? '当前工坊预设 ${c.presets.length + 1}'
                                : 'Studio Preset ${c.presets.length + 1}',
                            group: category,
                            subgroup: subgroup,
                          ),
                        );
                      },
                      icon: const Icon(Icons.bookmark_add_outlined, size: 14),
                      label: Text(zh ? '抓取当前创作台' : 'Save Studio'),
                    ),
                    FilledButton.icon(
                      onPressed: () => _edit(null),
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: Text(zh ? '新建空白预设' : 'New Preset'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        Container(height: 1, color: palette.hairline),
      ],
    );
    final results = visible.isEmpty
        ? SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                _searchCtrl.text.trim().isNotEmpty ||
                        _category != null ||
                        _pinnedOnly
                    ? (zh ? '没有匹配的预设' : 'No matching presets')
                    : (zh ? '暂无预设' : 'No presets yet'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          )
        : SliverPadding(
            padding: const EdgeInsets.all(14),
            sliver: SliverList.separated(
              itemCount: visible.length,
              findItemIndexCallback: listIndexById(visible.map((p) => p.id)),
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final p = visible[idx];
                final path = presetCategoryPath(p);
                final active = _batchMode
                    ? _selectedIds.contains(p.id)
                    : !_creatingDraft && selected?.id == p.id;
                Widget card(Key menuKey) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _batchMode ? _toggleSelected(p.id) : _edit(p.id),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: active ? palette.accentSoft : palette.panelBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: active ? primary : palette.hairline,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (_batchMode)
                              Checkbox(
                                value: active,
                                visualDensity: VisualDensity.compact,
                                onChanged: (_) => _toggleSelected(p.id),
                              )
                            else
                              GestureDetector(
                                onTap: () => c.togglePresetPin(p.id),
                                child: Icon(
                                  p.pinned
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  size: 16,
                                  color: p.pinned ? primary : palette.mutedText,
                                ),
                              ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (path.isNotEmpty)
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: MediaQuery.sizeOf(ctx).width < 420
                                      ? 64
                                      : 128,
                                ),
                                child: Tooltip(
                                  message: path,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.inputBg,
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: palette.hairline,
                                      ),
                                    ),
                                    child: Text(
                                      path,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: palette.mutedText,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (!_batchMode) ...[
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: () {
                                  c.applyPresetToStudio(p);
                                  c.selectDestination(AppDestination.studio);
                                  showStudioFeedback(
                                    context,
                                    zh
                                        ? '已整套应用预设「${p.name}」'
                                        : 'Applied "${p.name}"',
                                  );
                                },
                                child: Text(zh ? '整套应用' : 'Apply'),
                              ),
                              PopupMenuButton<String>(
                                key: menuKey,
                                tooltip: zh ? '预设操作' : 'Preset actions',
                                padding: EdgeInsets.zero,
                                iconSize: 16,
                                constraints: const BoxConstraints(
                                  minWidth: 26,
                                  minHeight: 26,
                                ),
                                icon: Icon(
                                  Icons.more_vert_rounded,
                                  size: 16,
                                  color: palette.mutedText,
                                ),
                                onSelected: (v) {
                                  if (v == 'edit') {
                                    _edit(p.id);
                                  } else if (v == 'move') {
                                    _move({p.id});
                                  } else if (v == 'dup') {
                                    final dup = c.duplicatePreset(p.id);
                                    if (dup != null) {
                                      showStudioFeedback(
                                        context,
                                        zh
                                            ? '已复制预设「${dup.name}」'
                                            : 'Duplicated "${dup.name}"',
                                      );
                                    }
                                  } else if (v == 'delete') {
                                    _delete(p);
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text(zh ? '编辑详情' : 'Edit'),
                                  ),
                                  PopupMenuItem(
                                    value: 'move',
                                    child: Text(
                                      zh ? '移至分类' : 'Move to category',
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'dup',
                                    child: Text(zh ? '复制一份' : 'Duplicate'),
                                  ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      zh ? '删除预设' : 'Delete',
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${p.model.isEmpty ? 'V4.5 Full' : NaiModel.fromIdOrLabel(p.model).shortLabel} · ${p.width ?? 832}×${p.height ?? 1216} · ${p.steps ?? 28}${zh ? '步' : ' steps'} · CFG ${p.guidance ?? 5.0}${p.roles.isNotEmpty ? ' · ${p.roles.length}${zh ? '角色' : ' roles'}' : ''}',
                          style: StudioFonts.monoStyle(
                            size: 10.5,
                            color: palette.mutedText,
                          ),
                        ),
                        if (p.combinedPositive.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            p.combinedPositive,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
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
                return ActionMenuRegion(key: ValueKey(p.id), builder: card);
              },
            ),
          );

    // Keep search and actions reachable when a phone keyboard leaves less
    // room than the toolbar needs. Results remain lazily built.
    Widget presetListPane({required bool compact}) {
      final list = CustomScrollView(
        slivers: [
          if (compact) SliverToBoxAdapter(child: toolbar),
          results,
        ],
      );
      return Material(
        color: palette.canvasBg,
        child: compact
            ? list
            : Column(
                children: [
                  toolbar,
                  Expanded(child: list),
                ],
              ),
      );
    }

    final presetEditorPane = Material(
      key: _editorHostKey,
      color: palette.panelBg,
      child: LayoutBuilder(
        builder: (_, box) => _PresetFullEditorPane(
          key: _draftKey ?? ValueKey(selected?.id),
          compact:
              box.maxHeight < 220 && View.of(context).viewInsets.bottom > 0,
          controller: c,
          preset: selected,
          isNewDraft: _creatingDraft,
          initialCategory: _draftCategory,
          initialSubgroup: _draftSubgroup,
          categoryEdit: _categoryEdit,
          onEditStarted: () {
            _dirtyPreset = _creatingDraft ? null : selected;
            _draftEdited = _creatingDraft;
          },
          onDuplicate: () async {
            if (selected == null || !await _allowEditorChange() || !mounted) {
              return;
            }
            final dup = c.duplicatePreset(selected.id);
            if (dup != null) _reveal(dup);
          },
          onSaved: _reveal,
          onDelete: (p) => _delete(p, fromEditor: true),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 860) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                decoration: BoxDecoration(
                  color: palette.sidebarBg,
                  border: Border(bottom: BorderSide(color: palette.hairline)),
                ),
                child: StudioSegment<int>(
                  compact: true,
                  items: [
                    (value: 0, icon: null, label: zh ? '预设列表' : 'List'),
                    (value: 1, icon: null, label: zh ? '编辑预设' : 'Editor'),
                  ],
                  selected: _mobilePane,
                  onChanged: (v) {
                    FocusScope.of(context).unfocus();
                    setState(() => _mobilePane = v);
                  },
                ),
              ),
              Expanded(
                child: IndexedStack(
                  index: _mobilePane,
                  sizing: StackFit.expand,
                  children: [
                    ExcludeFocus(
                      excluding: _mobilePane != 0,
                      child: presetListPane(compact: true),
                    ),
                    ExcludeFocus(
                      excluding: _mobilePane != 1,
                      child: presetEditorPane,
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: presetListPane(compact: false)),
            ResizableSplitHandle(
              onDragDelta: (dx) => setState(
                () => _presetEditorWidth = (_presetEditorWidth - dx).clamp(
                  340.0,
                  640.0,
                ),
              ),
              onDoubleTap: () => setState(() => _presetEditorWidth = 460),
            ),
            SizedBox(
              width: _presetEditorWidth.clamp(340.0, 640.0),
              child: presetEditorPane,
            ),
          ],
        );
      },
    );
  }
}

class _PresetFullEditorPane extends StatefulWidget {
  const _PresetFullEditorPane({
    super.key,
    required this.compact,
    required this.controller,
    required this.preset,
    required this.isNewDraft,
    required this.initialCategory,
    required this.initialSubgroup,
    required this.categoryEdit,
    required this.onEditStarted,
    required this.onDuplicate,
    required this.onSaved,
    required this.onDelete,
  });

  final AppController controller;
  final Preset? preset;
  final bool compact;
  final bool isNewDraft;
  final String? initialCategory;
  final String? initialSubgroup;
  final _PresetCategoryEdit? categoryEdit;
  final VoidCallback onEditStarted;
  final VoidCallback onDuplicate;
  final ValueChanged<Preset> onSaved;
  final ValueChanged<Preset> onDelete;
  bool get recovered => isNewDraft && preset != null;

  String get category =>
      (isNewDraft ? initialCategory : preset?.group)?.trim() ?? '';

  String get subgroup =>
      (isNewDraft ? initialSubgroup : preset?.subgroup)?.trim() ?? '';

  @override
  State<_PresetFullEditorPane> createState() => _PresetFullEditorPaneState();
}

class _PresetFullEditorPaneState extends State<_PresetFullEditorPane> {
  final _nameCtrl = TextEditingController();
  final _groupCtrl = TextEditingController();
  final _subgroupCtrl = TextEditingController();
  final _styleCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();
  final _qualityCtrl = TextEditingController();
  final _negCtrl = TextEditingController();
  final _widthCtrl = TextEditingController();
  final _heightCtrl = TextEditingController();
  final _stepsCtrl = TextEditingController();
  final _cfgCtrl = TextEditingController();
  final _seedCtrl = TextEditingController();
  final _dirTplCtrl = TextEditingController();
  final _fileTplCtrl = TextEditingController();

  late NaiModel _model;
  late NaiSampler _sampler;
  late bool _pinned;
  late bool _qualityToggle;
  bool _dirty = false;

  void _markDirty() {
    if (!_dirty) widget.onEditStarted();
    _dirty = true;
  }

  // The form displays defaults even for partial presets imported from PNG
  // or Chrome. Only write a default back if the user has edited that field.
  Map<TextEditingController, String> _fields = {};

  void _loadFields([Preset? previous]) {
    final p = widget.preset;
    final next = {
      _nameCtrl: p?.name ?? '',
      _groupCtrl: widget.category,
      _subgroupCtrl: widget.subgroup,
      _styleCtrl: p?.style ?? '',
      _promptCtrl: p?.prompt ?? '',
      _qualityCtrl: p?.quality ?? '',
      _negCtrl: p?.negative ?? '',
      _widthCtrl: (p?.width ?? 832).toString(),
      _heightCtrl: (p?.height ?? 1216).toString(),
      _stepsCtrl: (p?.steps ?? 28).toString(),
      _cfgCtrl: (p?.guidance ?? 5.0).toString(),
      _seedCtrl: p?.seed?.toString() ?? '',
      _dirTplCtrl: p?.customDirTemplate ?? '',
      _fileTplCtrl: p?.customFileTemplate ?? '',
    };
    // A category and its child form one destination. Never combine a local
    // draft path with half of a concurrent move or sync.
    final pathEdited =
        _dirty &&
        (_groupCtrl.text != _fields[_groupCtrl] ||
            _subgroupCtrl.text != _fields[_subgroupCtrl]);
    next.forEach((field, value) {
      if (pathEdited && (field == _groupCtrl || field == _subgroupCtrl)) return;
      if (_dirty && field.text != _fields[field]) return;
      if (field.text != value) field.text = value;
    });
    _fields = next;
    if (!_dirty || _model == NaiModel.fromIdOrLabel(previous?.model ?? '')) {
      _model = NaiModel.fromIdOrLabel(p?.model ?? '');
    }
    if (!_dirty ||
        _sampler == NaiSampler.fromIdOrLabel(previous?.sampler ?? '')) {
      _sampler = NaiSampler.fromIdOrLabel(p?.sampler ?? '');
    }
    if (!_dirty || _pinned == (previous?.pinned ?? false)) {
      _pinned = p?.pinned ?? false;
    }
    if (!_dirty || _qualityToggle == (previous?.qualityToggle ?? true)) {
      _qualityToggle = p?.qualityToggle ?? true;
    }
  }

  @override
  void initState() {
    super.initState();
    _loadFields();
  }

  @override
  void didUpdateWidget(covariant _PresetFullEditorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reopening a restored preset after explicitly discarding its recovered
    // draft can reuse the original key.
    if (oldWidget.recovered && !widget.recovered) _dirty = false;
    final edit = widget.categoryEdit;
    if (_dirty && edit != null && oldWidget.categoryEdit != edit) {
      final (group, child) = edit.apply(_groupCtrl.text, _subgroupCtrl.text);
      if (_groupCtrl.text != group) _groupCtrl.text = group ?? '';
      if (_subgroupCtrl.text != child) _subgroupCtrl.text = child ?? '';
    }
    // A move or sync can update the open preset. Keep the local edits and
    // refresh untouched fields, including category, from the new version.
    if (oldWidget.preset != widget.preset ||
        oldWidget.category != widget.category ||
        oldWidget.subgroup != widget.subgroup) {
      _loadFields(oldWidget.preset);
    }
  }

  @override
  void dispose() {
    for (final field in _fields.keys) {
      field.dispose();
    }
    super.dispose();
  }

  void _save() {
    final c = widget.controller;
    final zh = c.strings.zh;
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(zh ? '请输入预设名称' : 'Preset name is required')),
      );
      return;
    }
    final base = widget.preset ?? const Preset(id: '', name: '');
    final isNew = widget.isNewDraft && !widget.recovered;
    bool changed(TextEditingController field) =>
        isNew || field.text != _fields[field];
    String? edit(TextEditingController field) =>
        changed(field) ? field.text.trim() : null;
    final group = widget.recovered ? _groupCtrl.text.trim() : edit(_groupCtrl);
    final subgroup =
        widget.recovered || changed(_groupCtrl) || changed(_subgroupCtrl)
        ? _subgroupCtrl.text.trim()
        : null;
    final seed = edit(_seedCtrl);
    final saveCopy =
        widget.recovered || (!isNew && !c.presets.any((p) => p.id == base.id));
    final saved = c.upsertPreset(
      base.copyWith(
        id: saveCopy ? '' : null,
        createdAt: saveCopy ? DateTime.now().millisecondsSinceEpoch : null,
        name: edit(_nameCtrl),
        group: group,
        clearGroup: group == '',
        subgroup: subgroup,
        clearSubgroup: group == '' || subgroup == '',
        pinned: _pinned,
        style: edit(_styleCtrl),
        prompt: edit(_promptCtrl),
        quality: edit(_qualityCtrl),
        negative: edit(_negCtrl),
        model: isNew || _model != NaiModel.fromIdOrLabel(base.model)
            ? _model.id
            : null,
        width: changed(_widthCtrl)
            ? int.tryParse(_widthCtrl.text.trim()) ?? 832
            : null,
        height: changed(_heightCtrl)
            ? int.tryParse(_heightCtrl.text.trim()) ?? 1216
            : null,
        steps: changed(_stepsCtrl)
            ? int.tryParse(_stepsCtrl.text.trim()) ?? 28
            : null,
        guidance: changed(_cfgCtrl)
            ? double.tryParse(_cfgCtrl.text.trim()) ?? 5.0
            : null,
        sampler: isNew || _sampler != NaiSampler.fromIdOrLabel(base.sampler)
            ? _sampler.id
            : null,
        seed: seed == null ? null : int.tryParse(seed),
        clearSeed: seed == '',
        qualityToggle: isNew || _qualityToggle != (base.qualityToggle ?? true)
            ? _qualityToggle
            : null,
        customDirTemplate: _dirTplCtrl.text.trim().isEmpty
            ? null
            : edit(_dirTplCtrl),
        clearCustomDirTemplate:
            changed(_dirTplCtrl) && _dirTplCtrl.text.trim().isEmpty,
        customFileTemplate: _fileTplCtrl.text.trim().isEmpty
            ? null
            : edit(_fileTplCtrl),
        clearCustomFileTemplate:
            changed(_fileTplCtrl) && _fileTplCtrl.text.trim().isEmpty,
      ),
    );
    setState(() => _dirty = false);
    widget.onSaved(saved);
    showStudioFeedback(
      context,
      zh ? '预设已保存' : 'Preset saved',
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;

    if (!widget.isNewDraft && widget.preset == null) {
      return Center(
        child: Text(
          zh ? '选择左侧预设进行编辑，或新建预设' : 'Select a preset to edit',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }

    final p = widget.isNewDraft ? null : widget.preset;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.compact)
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.hairline)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.isNewDraft
                        ? (zh ? '新建整套预设' : 'New Preset')
                        : (zh ? '编辑预设详情' : 'Edit Preset'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  tooltip: zh ? '星标收藏' : 'Star',
                  onPressed: () => setState(() {
                    _pinned = !_pinned;
                    _markDirty();
                  }),
                  icon: Icon(
                    _pinned ? Icons.star_rounded : Icons.star_border_rounded,
                    color: _pinned ? primary : palette.mutedText,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.recovered)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      zh ? '原预设已删除。保存将创建一个新预设。' : 'The original preset was deleted. Saving creates a new preset.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                TextField(
                  controller: _nameCtrl,
                  decoration: InputDecoration(
                    labelText: zh ? '预设名称' : 'Preset Name',
                  ),
                  onChanged: (_) => setState(_markDirty),
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _groupCtrl,
                  builder: (ctx, value, _) {
                    final parent = value.text.trim();
                    return ResponsivePair(
                      minRowWidth: 340,
                      spacing: 8,
                      secondFlex: 1,
                      rowAlignment: CrossAxisAlignment.start,
                      first: PresetCategoryField(
                        controller: c,
                        textController: _groupCtrl,
                        onChanged: (text) {
                          if (text.trim() != parent) _subgroupCtrl.clear();
                          setState(_markDirty);
                        },
                      ),
                      second: PresetSubgroupField(
                        controller: c,
                        parent: parent,
                        textController: _subgroupCtrl,
                        onChanged: (_) => setState(_markDirty),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                PromptTagField(
                  app: c,
                  model: _model,
                  controller: _styleCtrl,
                  minLines: 2,
                  maxLines: 4,
                  style: StudioFonts.monoStyle(
                    size: 11.5,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    labelText: zh ? '画风词 (Style)' : 'Style Tags',
                  ),
                  onChanged: (_) => setState(_markDirty),
                ),
                const SizedBox(height: 8),
                PromptTagField(
                  app: c,
                  model: _model,
                  controller: _promptCtrl,
                  minLines: 3,
                  maxLines: 6,
                  style: StudioFonts.monoStyle(
                    size: 11.5,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    labelText: zh ? '主体提示词 (Subject Prompt)' : 'Main Prompt',
                  ),
                  onChanged: (_) => setState(_markDirty),
                ),
                const SizedBox(height: 8),
                PromptTagField(
                  app: c,
                  model: _model,
                  controller: _qualityCtrl,
                  minLines: 1,
                  maxLines: 3,
                  style: StudioFonts.monoStyle(
                    size: 11.5,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    labelText: zh ? '画质词 (Quality)' : 'Quality Tags',
                  ),
                  onChanged: (_) => setState(_markDirty),
                ),
                const SizedBox(height: 8),
                PromptTagField(
                  app: c,
                  model: _model,
                  controller: _negCtrl,
                  minLines: 2,
                  maxLines: 4,
                  style: StudioFonts.monoStyle(
                    size: 11.5,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    labelText: zh ? '负面提示词 (Undesired Content)' : 'Negative',
                  ),
                  onChanged: (_) => setState(_markDirty),
                ),
                const SizedBox(height: 12),
                Container(height: 1, color: palette.hairline),
                const SizedBox(height: 10),
                ResponsivePair(
                  minRowWidth: 360,
                  spacing: 8,
                  secondFlex: 1,
                  first: DropdownButtonFormField<NaiModel>(
                    key: ValueKey('preset-model-${_model.name}'),
                    initialValue: _model,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: zh ? '生图模型' : 'Model',
                    ),
                    items: NaiModel.values
                        .map(
                          (m) => DropdownMenuItem(
                            value: m,
                            child: Text(
                              m.shortLabel,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _model = v;
                          _markDirty();
                        });
                      }
                    },
                  ),
                  second: DropdownButtonFormField<NaiSampler>(
                    key: ValueKey('preset-sampler-${_sampler.name}'),
                    initialValue: _sampler,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: zh ? '采样器' : 'Sampler',
                    ),
                    items: NaiSampler.values
                        .map(
                          (s) => DropdownMenuItem(
                            value: s,
                            child: Text(
                              s.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _sampler = v;
                          _markDirty();
                        });
                      }
                    },
                  ),
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (ctx, box) {
                    final wField = TextField(
                      controller: _widthCtrl,
                      keyboardType: TextInputType.number,
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      decoration: InputDecoration(labelText: zh ? '宽' : 'W'),
                      onChanged: (_) => setState(_markDirty),
                    );
                    final hField = TextField(
                      controller: _heightCtrl,
                      keyboardType: TextInputType.number,
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      decoration: InputDecoration(labelText: zh ? '高' : 'H'),
                      onChanged: (_) => setState(_markDirty),
                    );
                    final stepsField = TextField(
                      controller: _stepsCtrl,
                      keyboardType: TextInputType.number,
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      decoration: InputDecoration(
                        labelText: zh ? '步数' : 'Steps',
                      ),
                      onChanged: (_) => setState(_markDirty),
                    );
                    final cfgField = TextField(
                      controller: _cfgCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      decoration: const InputDecoration(labelText: 'CFG'),
                      onChanged: (_) => setState(_markDirty),
                    );
                    if (box.maxWidth < 360) {
                      return Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: wField),
                              const SizedBox(width: 6),
                              Expanded(child: hField),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(child: stepsField),
                              const SizedBox(width: 6),
                              Expanded(child: cfgField),
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: wField),
                        const SizedBox(width: 6),
                        Expanded(child: hField),
                        const SizedBox(width: 6),
                        Expanded(child: stepsField),
                        const SizedBox(width: 6),
                        Expanded(child: cfgField),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                ResponsivePair(
                  minRowWidth: 360,
                  spacing: 12,
                  secondFlex: 1,
                  first: TextField(
                    controller: _seedCtrl,
                    style: StudioFonts.monoStyle(
                      size: 11.5,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    decoration: InputDecoration(
                      labelText: zh ? '固定 Seed（空=随机）' : 'Seed (blank=random)',
                    ),
                    onChanged: (_) => setState(_markDirty),
                  ),
                  second: StudioSwitchRow(
                    label: zh ? '自动质量标签' : 'Quality Tags',
                    value: _qualityToggle,
                    onChanged: (v) => setState(() {
                      _qualityToggle = v;
                      _markDirty();
                    }),
                  ),
                ),
                const SizedBox(height: 8),
                ResponsivePair(
                  minRowWidth: 360,
                  spacing: 8,
                  secondFlex: 1,
                  first: TextField(
                    controller: _dirTplCtrl,
                    decoration: InputDecoration(
                      labelText: zh ? '专属存图子目录（可选）' : 'Custom Subfolder',
                      hintText: '{date}/{preset}',
                    ),
                    onChanged: (_) => setState(_markDirty),
                  ),
                  second: TextField(
                    controller: _fileTplCtrl,
                    decoration: InputDecoration(
                      labelText: zh ? '专属文件名模板（可选）' : 'Custom Filename',
                      hintText: '{time}_seed{seed}_{index}',
                    ),
                    onChanged: (_) => setState(_markDirty),
                  ),
                ),
              ],
            ),
          ),
        ),
        Container(
          padding: widget.compact
              ? const EdgeInsets.symmetric(horizontal: 12)
              : const EdgeInsets.fromLTRB(12, 9, 12, 10),
          decoration: BoxDecoration(
            color: palette.sidebarBg,
            border: Border(top: BorderSide(color: palette.hairline)),
          ),
          child: OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            children: [
              if (widget.compact)
                IconButton(
                  tooltip: zh ? '收起键盘' : 'Hide keyboard',
                  icon: const Icon(Icons.keyboard_hide_outlined, size: 18),
                  onPressed: () => FocusScope.of(context).unfocus(),
                )
              else if (p == null)
                const SizedBox.shrink()
              else
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: zh ? '删除预设' : 'Delete',
                      onPressed: () => widget.onDelete(p),
                      icon: Icon(
                        Icons.delete_outline,
                        size: 17,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    IconButton(
                      tooltip: zh ? '复制一份' : 'Duplicate',
                      onPressed: widget.onDuplicate,
                      icon: const Icon(Icons.copy_rounded, size: 16),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        c.applyPresetToStudio(p);
                        c.selectDestination(AppDestination.studio);
                      },
                      child: Text(zh ? '套用到创作台' : 'Apply'),
                    ),
                  ],
                ),
              FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.check_rounded, size: 15),
                label: Text(
                  widget.recovered
                      ? (zh ? '另存为新预设' : 'Save as new preset')
                      : _dirty
                      ? (zh ? '保存修改 *' : 'Save *')
                      : (zh ? '保存预设' : 'Save'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TreeNavTile extends StatefulWidget {
  const _TreeNavTile({
    required this.label,
    required this.count,
    this.icon,
    this.iconColor,
    this.dotColor,
    this.badge,
    this.badgeColor,
    this.leading,
    this.trailing,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData? icon;
  final Color? iconColor;
  final Color? dotColor;
  final String? badge;
  final Color? badgeColor;
  final Widget? leading;
  final Widget? trailing;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TreeNavTile> createState() => _TreeNavTileState();
}

class _TreeNavTileState extends State<_TreeNavTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final menu = widget.trailing;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: menu is PopupMenuButton<String>
            ? (details) =>
                  showButtonMenuAt(context, details.globalPosition, menu)
            : null,
        onLongPressStart: menu is PopupMenuButton<String>
            ? (details) =>
                  showButtonMenuAt(context, details.globalPosition, menu)
            : null,
        child: Container(
          height: DesktopPlatform.isMobile ? 42 : 30,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          margin: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            color: widget.selected
                ? palette.accentSoft
                : (_hovered
                      ? palette.hoverBg
                      : palette.hoverBg.withValues(alpha: 0.0)),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              ?widget.leading,
              if (widget.dotColor != null)
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: widget.dotColor,
                    shape: BoxShape.circle,
                  ),
                )
              else if (widget.icon != null)
                Icon(
                  widget.icon,
                  size: 13.5,
                  color: widget.selected
                      ? primary
                      : (widget.iconColor ?? palette.mutedText),
                ),
              const SizedBox(width: 7),
              Expanded(
                child: Tooltip(
                  message: widget.label,
                  triggerMode: TooltipTriggerMode.manual,
                  excludeFromSemantics: true,
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: widget.selected ? primary : onSurface,
                    ),
                  ),
                ),
              ),
              if (widget.badge != null && widget.badgeColor != null) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: widget.badgeColor!.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: widget.badgeColor!.withValues(alpha: 0.35),
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    widget.badge!,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color: widget.badgeColor,
                      height: 1.1,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Text(
                '${widget.count}',
                style: StudioFonts.monoStyle(
                  size: 10,
                  color: widget.selected ? primary : palette.mutedText,
                ),
              ),
              if (widget.trailing != null) ...[
                const SizedBox(width: 2),
                // PopupMenuButton delivers the selection only while mounted.
                // Moving the pointer into its menu ends the row's hover.
                Visibility(
                  visible:
                      _hovered ||
                      widget.selected ||
                      DesktopPlatform.isMobile ||
                      MediaQuery.sizeOf(context).width < 920,
                  maintainState: true,
                  maintainAnimation: true,
                  maintainSize: true,
                  child: widget.trailing!,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TargetFilterChip extends StatelessWidget {
  const _TargetFilterChip({
    required this.label,
    this.dotColor,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color? dotColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: BoxDecoration(
            color: selected ? palette.accentSoft : palette.inputBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: selected ? primary : palette.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (dotColor != null) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 4.5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? primary : palette.mutedText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
