import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/services/snippet_tree.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/prompt_syntax_bar.dart';
import '../../shared/widgets/responsive_pair.dart';
import '../../shared/widgets/studio_controls.dart';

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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          color: palette.panelBg,
          child: Row(
            children: [
              Flexible(
                child: StudioSegment<int>(
                  compact: true,
                  items: [
                    (
                      value: 0,
                      icon: Icons.widgets_outlined,
                      label: zh
                          ? '词块管理 (${controller.snippets.length})'
                          : 'Snippets (${controller.snippets.length})',
                    ),
                    (
                      value: 1,
                      icon: Icons.bookmarks_outlined,
                      label: zh
                          ? '预设管理 (${controller.presets.length})'
                          : 'Presets (${controller.presets.length})',
                    ),
                  ],
                  selected: tab,
                  onChanged: controller.setManagerTabIndex,
                ),
              ),
              const SizedBox(width: 8),
              if (MediaQuery.sizeOf(context).width >= 820)
                Expanded(
                  child: Text(
                    zh ? '创作页左侧保留速插与拖拽，此页专注批量整理与深度编辑' : 'Full-screen authoring for categories, branches, batch actions & presets',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                )
              else
                const Spacer(),
              StudioTopPill(
                icon: Icons.arrow_back_rounded,
                label: MediaQuery.sizeOf(context).width >= 600
                    ? (zh ? '返回创作台' : 'Back to Studio')
                    : null,
                tooltip: zh ? '返回创作台' : 'Back to Studio',
                onTap: () =>
                    controller.selectDestination(AppDestination.studio),
              ),
            ],
          ),
        ),
        Container(height: 1, color: palette.hairline),
        Expanded(
          child: tab == 0
              ? _SnippetsManagerWorkspace(controller: controller)
              : _PresetsManagerWorkspace(controller: controller),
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
  String _selectedCat = '';
  String _selectedSub = '';
  SnippetTarget? _targetFilter;
  bool _pinnedOnly = false;
  _SnippetSortMode _sortMode = _SnippetSortMode.custom;
  bool _batchMode = false;
  bool _reorderCatsMode = false;
  int _mobilePane = 1; // 0: Categories, 1: List, 2: Editor
  final Set<String> _batchSelectedIds = {};
  final Set<String> _expandedCats = {};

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
    super.dispose();
  }

  Future<void> _showCreateCategoryDialog() async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final nameCtrl = TextEditingController();
    var target = SnippetTarget.positive;
    final ok = await showEditorDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(zh ? '新建词块分类' : 'New Category'),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: zh ? '分类名称' : 'Category Name',
                    hintText: zh
                        ? '例如：画风 / 角色 / 服装 / 镜头'
                        : 'e.g. Style / Outfits',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<SnippetTarget>(
                  initialValue: target,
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
              child: Text(zh ? '创建' : 'Create'),
            ),
          ],
        ),
      ),
    );
    if (mounted && ok == true && nameCtrl.text.trim().isNotEmpty) {
      final name = nameCtrl.text.trim();
      c.addCategory(SnippetCategory(name: name, target: target));
      setState(() {
        _selectedCat = name;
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
    var destCat = cats.first.name;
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
                  decoration: InputDecoration(
                    labelText: zh ? '目标分类' : 'Target Category',
                  ),
                  items: cats
                      .map(
                        (x) => DropdownMenuItem(
                          value: x.name,
                          child: Text(x.name),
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

    final catCounts = <String, int>{};
    for (final r in tree.roots) {
      final name = r.category.trim();
      catCounts[name] = (catCounts[name] ?? 0) + 1;
    }
    final emptyCats = cats
        .where((cat) => !catCounts.containsKey(cat.name.trim()))
        .toList();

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
                    if (MediaQuery.sizeOf(context).width < 920) {
                      _mobilePane = 1;
                    }
                  }),
                ),
                _TreeNavTile(
                  label: zh ? '星标收藏' : 'Starred',
                  count: tree.roots.where((r) => r.pinned).length,
                  icon: Icons.star_outline_rounded,
                  selected: _pinnedOnly,
                  onTap: () => setState(() {
                    _pinnedOnly = !_pinnedOnly;
                    if (MediaQuery.sizeOf(context).width < 920) {
                      _mobilePane = 1;
                    }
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
                                    onPressed: idx == 0
                                        ? null
                                        : () =>
                                              c.reorderCategories(idx, idx - 1),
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
                                        : () =>
                                              c.reorderCategories(idx, idx + 1),
                                  ),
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
                      for (final cat in cats) ...[
                        Builder(
                          key: ValueKey(cat.name),
                          builder: (_) {
                            final subs = SnippetTreeHelper.subgroupsForCategory(
                              cat.name,
                              c.snippets,
                              cats,
                            );
                            final expanded =
                                _expandedCats.contains(cat.name) ||
                                _selectedCat == cat.name;
                            final meta = _targetVisual(cat.target, zh);
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _TreeNavTile(
                                  label: cat.name,
                                  count: catCounts[cat.name.trim()] ?? 0,
                                  dotColor: meta.color,
                                  selected:
                                      _selectedCat == cat.name &&
                                      _selectedSub.isEmpty,
                                  trailing: PopupMenuButton<String>(
                                    padding: EdgeInsets.zero,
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
                                      PopupMenuItem(
                                        value: 'rename',
                                        child: Text(zh ? '重命名分类' : 'Rename'),
                                      ),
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
                                  ),
                                  onTap: () => setState(() {
                                    _selectedCat = cat.name;
                                    _selectedSub = '';
                                    _expandedCats.add(cat.name);
                                    if (MediaQuery.sizeOf(context).width <
                                        920) {
                                      _mobilePane = 1;
                                    }
                                  }),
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
                                            count: tree.roots
                                                .where(
                                                  (r) =>
                                                      r.category == cat.name &&
                                                      r.subgroup == sub,
                                                )
                                                .length,
                                            icon:
                                                Icons.subdirectory_arrow_right,
                                            selected:
                                                _selectedCat == cat.name &&
                                                _selectedSub == sub,
                                            trailing: GestureDetector(
                                              onTap: () {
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
                                              child: Icon(
                                                Icons.close_rounded,
                                                size: 12,
                                                color: palette.mutedText,
                                              ),
                                            ),
                                            onTap: () => setState(() {
                                              _selectedCat = cat.name;
                                              _selectedSub = sub;
                                              if (MediaQuery.sizeOf(context)
                                                      .width <
                                                  920) {
                                                _mobilePane = 1;
                                              }
                                            }),
                                          ),
                                        _TreeNavTile(
                                          label: zh ? '未分组' : 'Ungrouped',
                                          count: tree.roots
                                              .where(
                                                (r) =>
                                                    r.category == cat.name &&
                                                    (r.subgroup ?? '').isEmpty,
                                              )
                                              .length,
                                          icon: Icons.label_off_outlined,
                                          selected:
                                              _selectedCat == cat.name &&
                                              _selectedSub == '__ungrouped__',
                                          onTap: () => setState(() {
                                            _selectedCat = cat.name;
                                            _selectedSub = '__ungrouped__';
                                            if (MediaQuery.sizeOf(context)
                                                    .width <
                                                920) {
                                              _mobilePane = 1;
                                            }
                                          }),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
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
                            TextButton(
                              onPressed: () => setState(() {
                                if (_batchSelectedIds.length ==
                                    visibleRoots.length) {
                                  _batchSelectedIds.clear();
                                } else {
                                  _batchSelectedIds
                                    ..clear()
                                    ..addAll(visibleRoots.map((e) => e.id));
                                }
                              }),
                              child: Text(
                                _batchSelectedIds.length == visibleRoots.length
                                    ? (zh ? '取消全选' : 'Clear')
                                    : (zh ? '全选当前' : 'Select All'),
                              ),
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
                                  : () {
                                      final n = c.deleteSnippetsBatch(
                                        _batchSelectedIds,
                                      );
                                      setState(() {
                                        _batchSelectedIds.clear();
                                        _batchMode = false;
                                      });
                                      showStudioFeedback(
                                        context,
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
                      return Padding(
                        key: ValueKey('mgr-${root.id}'),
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
                                          c.applySnippetsToStudio(
                                            items: [root],
                                            replace: false,
                                          );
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

                      return GestureDetector(
                        key: ValueKey(root.id),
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
                                          c.applySnippetsToStudio(
                                            items: [root],
                                            replace: false,
                                          );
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
            : (cats.isNotEmpty ? cats.first.name : ''),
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
                child: switch (_mobilePane) {
                  0 => categoriesPane,
                  2 => editorPane,
                  _ => listPane,
                },
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 224, child: categoriesPane),
            Container(width: 1, color: palette.hairline),
            Expanded(child: listPane),
            Container(width: 1, color: palette.hairline),
            SizedBox(width: 416, child: editorPane),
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
    c.upsertSnippet(updated);
    final saved = c.snippets.firstWhere(
      (s) =>
          s.id == updated.id || (updated.id.isEmpty && s.name == updated.name),
      orElse: () => updated,
    );
    setState(() => _dirty = false);
    widget.onSaved(saved.id);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1400),
        content: Text(zh ? '词块已保存' : 'Snippet saved'),
      ),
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
                TextField(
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
                        onPressed: () => widget.onStartNewBranch(s, '服装'),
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
                        c.applySnippetsToStudio(items: [s], replace: false);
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

class _PresetsManagerWorkspace extends StatefulWidget {
  const _PresetsManagerWorkspace({required this.controller});
  final AppController controller;

  @override
  State<_PresetsManagerWorkspace> createState() =>
      _PresetsManagerWorkspaceState();
}

class _PresetsManagerWorkspaceState extends State<_PresetsManagerWorkspace> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedGroup = '';
  bool _pinnedOnly = false;
  String? _editingPresetId;
  bool _creatingDraft = false;
  int _mobilePane = 0; // 0: List, 1: Editor

  @override
  void didUpdateWidget(covariant _PresetsManagerWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedGroup.isNotEmpty &&
        !widget.controller.presets.any(
          (p) => p.group?.trim() == _selectedGroup,
        )) {
      _selectedGroup = '';
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _importFromPng() async {
    final zh = widget.controller.strings.zh;
    try {
      final file = await FileTransferService.pickBinaryFile(
        acceptedTypeGroups: const [FileTransferService.pngTypeGroup],
      );
      if (!mounted || file == null) return;
      final meta = PngMetadataParser.parse(file.bytes);
      final parts = PromptTools.splitPromptParts(meta.prompt);
      final name = file.name.replaceAll(
        RegExp(r'\.png$', caseSensitive: false),
        '',
      );
      final p = Preset(
        id: '',
        name: name.isEmpty ? (zh ? 'PNG 预设' : 'PNG Preset') : name,
        style: parts.style,
        prompt: parts.prompt,
        quality: parts.quality,
        negative: meta.negative,
        model: meta.modelLabel,
        width: meta.width,
        height: meta.height,
        steps: meta.steps,
        guidance: meta.scale,
        sampler: meta.sampler,
        seed: meta.seed,
        useCoords: meta.useCoords,
        roles: meta.characters,
      );
      widget.controller.upsertPreset(p);
      setState(() {
        _creatingDraft = false;
        _editingPresetId = widget.controller.presets.first.id;
      });
      if (!mounted) return;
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
    final q = _searchCtrl.text.trim().toLowerCase();

    final groups =
        c.presets
            .map((p) => (p.group ?? '').trim())
            .where((g) => g.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    final visible =
        c.presets.where((p) {
          if (_pinnedOnly && !p.pinned) return false;
          if (_selectedGroup.isNotEmpty &&
              (p.group ?? '').trim() != _selectedGroup) {
            return false;
          }
          if (q.isEmpty) return true;
          return p.name.toLowerCase().contains(q) ||
              (p.group?.toLowerCase().contains(q) ?? false) ||
              p.style.toLowerCase().contains(q) ||
              p.prompt.toLowerCase().contains(q) ||
              p.negative.toLowerCase().contains(q);
        }).toList()..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
        });

    final selected = _creatingDraft
        ? null
        : (_editingPresetId != null
              ? c.presets.where((p) => p.id == _editingPresetId).firstOrNull
              : (visible.isNotEmpty ? visible.first : null));

    final presetListPane = Material(
      color: palette.canvasBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 9),
            color: palette.panelBg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 260,
                      child: TextField(
                        controller: _searchCtrl,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 15,
                          ),
                          hintText: zh
                              ? '搜索预设名称、分组或提示词...'
                              : 'Search presets...',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    StudioTopPill(
                      icon: _pinnedOnly
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      label: zh ? '仅看星标' : 'Starred',
                      active: _pinnedOnly,
                      onTap: () => setState(() => _pinnedOnly = !_pinnedOnly),
                    ),
                    OutlinedButton.icon(
                      onPressed: _importFromPng,
                      icon: const Icon(Icons.image_search_outlined, size: 14),
                      label: Text(zh ? '从 PNG 建预设' : 'From PNG'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        final created = c.createPresetFromStudio(
                          name: zh
                              ? '当前工坊预设 ${c.presets.length + 1}'
                              : 'Studio Preset ${c.presets.length + 1}',
                        );
                        setState(() {
                          _creatingDraft = false;
                          _editingPresetId = created.id;
                        });
                      },
                      icon: const Icon(Icons.bookmark_add_outlined, size: 14),
                      label: Text(zh ? '抓取当前创作台' : 'Save Studio'),
                    ),
                    FilledButton.icon(
                      onPressed: () => setState(() {
                        _creatingDraft = true;
                        _editingPresetId = null;
                        if (MediaQuery.sizeOf(context).width < 860) {
                          _mobilePane = 1;
                        }
                      }),
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: Text(zh ? '新建空白预设' : 'New Preset'),
                    ),
                  ],
                ),
                if (groups.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: [
                      _TargetFilterChip(
                        label: zh ? '全部分组' : 'All Groups',
                        selected: _selectedGroup.isEmpty,
                        onTap: () => setState(() => _selectedGroup = ''),
                      ),
                      for (final g in groups)
                        _TargetFilterChip(
                          label: g,
                          selected: _selectedGroup == g,
                          onTap: () => setState(() => _selectedGroup = g),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Container(height: 1, color: palette.hairline),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      zh ? '暂无预设' : 'No presets yet',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: visible.length,
                    findItemIndexCallback: listIndexById(
                      visible.map((p) => p.id),
                    ),
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, idx) {
                      final p = visible[idx];
                      final active = !_creatingDraft && selected?.id == p.id;
                      return GestureDetector(
                        key: ValueKey(p.id),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() {
                          _creatingDraft = false;
                          _editingPresetId = p.id;
                          if (MediaQuery.sizeOf(context).width < 860) {
                            _mobilePane = 1;
                          }
                        }),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: active
                                ? palette.accentSoft
                                : palette.panelBg,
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
                                  GestureDetector(
                                    onTap: () => c.togglePresetPin(p.id),
                                    child: Icon(
                                      p.pinned
                                          ? Icons.star_rounded
                                          : Icons.star_border_rounded,
                                      size: 16,
                                      color: p.pinned
                                          ? primary
                                          : palette.mutedText,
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
                                  if ((p.group ?? '').isNotEmpty)
                                    Container(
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
                                        p.group!,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: palette.mutedText,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    onPressed: () {
                                      c.applyPresetToStudio(p);
                                      c.selectDestination(
                                        AppDestination.studio,
                                      );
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
                                        setState(() {
                                          _creatingDraft = false;
                                          _editingPresetId = p.id;
                                          _mobilePane = 1;
                                        });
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
                                        final removed = c.deletePreset(p.id);
                                        if (removed != null) {
                                          showDeleteUndo(
                                            context,
                                            name: removed.name,
                                            zh: zh,
                                            onUndo: () =>
                                                c.restorePreset(removed),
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
                    },
                  ),
          ),
        ],
      ),
    );

    final presetEditorPane = Material(
      color: palette.panelBg,
      child: _PresetFullEditorPane(
        key: ValueKey(
          _creatingDraft ? 'draft-preset' : (selected?.id ?? 'none'),
        ),
        controller: c,
        preset: selected,
        isNewDraft: _creatingDraft,
        onSaved: (id) => setState(() {
          _creatingDraft = false;
          _editingPresetId = id;
        }),
        onDeleted: () => setState(() {
          _creatingDraft = false;
          _editingPresetId = null;
        }),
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
                    (value: 0, icon: null, label: zh ? '预设列表' : 'Presets'),
                    (value: 1, icon: null, label: zh ? '编辑预设' : 'Editor'),
                  ],
                  selected: _mobilePane,
                  onChanged: (v) => setState(() => _mobilePane = v),
                ),
              ),
              Expanded(
                child: _mobilePane == 1 ? presetEditorPane : presetListPane,
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: presetListPane),
            Container(width: 1, color: palette.hairline),
            SizedBox(width: 460, child: presetEditorPane),
          ],
        );
      },
    );
  }
}

class _PresetFullEditorPane extends StatefulWidget {
  const _PresetFullEditorPane({
    super.key,
    required this.controller,
    required this.preset,
    required this.isNewDraft,
    required this.onSaved,
    required this.onDeleted,
  });

  final AppController controller;
  final Preset? preset;
  final bool isNewDraft;
  final ValueChanged<String> onSaved;
  final VoidCallback onDeleted;

  @override
  State<_PresetFullEditorPane> createState() => _PresetFullEditorPaneState();
}

class _PresetFullEditorPaneState extends State<_PresetFullEditorPane> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _styleCtrl;
  late final TextEditingController _promptCtrl;
  late final TextEditingController _qualityCtrl;
  late final TextEditingController _negCtrl;
  late final TextEditingController _widthCtrl;
  late final TextEditingController _heightCtrl;
  late final TextEditingController _stepsCtrl;
  late final TextEditingController _cfgCtrl;
  late final TextEditingController _seedCtrl;
  late final TextEditingController _dirTplCtrl;
  late final TextEditingController _fileTplCtrl;

  late NaiModel _model;
  late NaiSampler _sampler;
  late bool _pinned;
  late bool _qualityToggle;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    final p = widget.preset;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _groupCtrl = TextEditingController(text: p?.group ?? '');
    _styleCtrl = TextEditingController(text: p?.style ?? '');
    _promptCtrl = TextEditingController(text: p?.prompt ?? '');
    _qualityCtrl = TextEditingController(text: p?.quality ?? '');
    _negCtrl = TextEditingController(text: p?.negative ?? '');
    _widthCtrl = TextEditingController(text: (p?.width ?? 832).toString());
    _heightCtrl = TextEditingController(text: (p?.height ?? 1216).toString());
    _stepsCtrl = TextEditingController(text: (p?.steps ?? 28).toString());
    _cfgCtrl = TextEditingController(text: (p?.guidance ?? 5.0).toString());
    _seedCtrl = TextEditingController(text: p?.seed?.toString() ?? '');
    _dirTplCtrl = TextEditingController(text: p?.customDirTemplate ?? '');
    _fileTplCtrl = TextEditingController(text: p?.customFileTemplate ?? '');
    _model = p != null && p.model.isNotEmpty
        ? NaiModel.fromIdOrLabel(p.model)
        : NaiModel.v45Full;
    _sampler = p != null && p.sampler.isNotEmpty
        ? NaiSampler.fromIdOrLabel(p.sampler)
        : NaiSampler.eulerAncestral;
    _pinned = p?.pinned ?? false;
    _qualityToggle = p?.qualityToggle ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _groupCtrl.dispose();
    _styleCtrl.dispose();
    _promptCtrl.dispose();
    _qualityCtrl.dispose();
    _negCtrl.dispose();
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    _stepsCtrl.dispose();
    _cfgCtrl.dispose();
    _seedCtrl.dispose();
    _dirTplCtrl.dispose();
    _fileTplCtrl.dispose();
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
    final seedStr = _seedCtrl.text.trim();
    final updated = base.copyWith(
      name: _nameCtrl.text.trim(),
      group: _groupCtrl.text.trim().isEmpty ? null : _groupCtrl.text.trim(),
      clearGroup: _groupCtrl.text.trim().isEmpty,
      pinned: _pinned,
      style: _styleCtrl.text.trim(),
      prompt: _promptCtrl.text.trim(),
      quality: _qualityCtrl.text.trim(),
      negative: _negCtrl.text.trim(),
      model: _model.id,
      width: int.tryParse(_widthCtrl.text.trim()) ?? 832,
      height: int.tryParse(_heightCtrl.text.trim()) ?? 1216,
      steps: int.tryParse(_stepsCtrl.text.trim()) ?? 28,
      guidance: double.tryParse(_cfgCtrl.text.trim()) ?? 5.0,
      sampler: _sampler.id,
      seed: seedStr.isEmpty ? null : int.tryParse(seedStr),
      clearSeed: seedStr.isEmpty,
      qualityToggle: _qualityToggle,
      customDirTemplate: _dirTplCtrl.text.trim().isEmpty
          ? null
          : _dirTplCtrl.text.trim(),
      customFileTemplate: _fileTplCtrl.text.trim().isEmpty
          ? null
          : _fileTplCtrl.text.trim(),
    );
    c.upsertPreset(updated);
    final saved = c.presets.firstWhere(
      (p) =>
          p.id == updated.id || (updated.id.isEmpty && p.name == updated.name),
      orElse: () => updated,
    );
    setState(() => _dirty = false);
    widget.onSaved(saved.id);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1400),
        content: Text(zh ? '预设已保存' : 'Preset saved'),
      ),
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

    final p = widget.preset;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ResponsivePair(
                  minRowWidth: 340,
                  spacing: 8,
                  firstFlex: 2,
                  secondFlex: 1,
                  first: TextField(
                    controller: _nameCtrl,
                    decoration: InputDecoration(
                      labelText: zh ? '预设名称' : 'Preset Name',
                    ),
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                  second: TextField(
                    controller: _groupCtrl,
                    decoration: InputDecoration(labelText: zh ? '分组' : 'Group'),
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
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
                  onChanged: (_) => setState(() => _dirty = true),
                ),
                const SizedBox(height: 8),
                TextField(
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
                  onChanged: (_) => setState(() => _dirty = true),
                ),
                const SizedBox(height: 8),
                TextField(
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
                  onChanged: (_) => setState(() => _dirty = true),
                ),
                const SizedBox(height: 8),
                TextField(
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
                  onChanged: (_) => setState(() => _dirty = true),
                ),
                const SizedBox(height: 12),
                Container(height: 1, color: palette.hairline),
                const SizedBox(height: 10),
                ResponsivePair(
                  minRowWidth: 360,
                  spacing: 8,
                  secondFlex: 1,
                  first: DropdownButtonFormField<NaiModel>(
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
                          _dirty = true;
                        });
                      }
                    },
                  ),
                  second: DropdownButtonFormField<NaiSampler>(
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
                          _dirty = true;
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
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      decoration: InputDecoration(labelText: zh ? '宽' : 'W'),
                      onChanged: (_) => setState(() => _dirty = true),
                    );
                    final hField = TextField(
                      controller: _heightCtrl,
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      decoration: InputDecoration(labelText: zh ? '高' : 'H'),
                      onChanged: (_) => setState(() => _dirty = true),
                    );
                    final stepsField = TextField(
                      controller: _stepsCtrl,
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      decoration: InputDecoration(
                        labelText: zh ? '步数' : 'Steps',
                      ),
                      onChanged: (_) => setState(() => _dirty = true),
                    );
                    final cfgField = TextField(
                      controller: _cfgCtrl,
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                      decoration: const InputDecoration(labelText: 'CFG'),
                      onChanged: (_) => setState(() => _dirty = true),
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
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                  second: StudioSwitchRow(
                    label: zh ? '自动质量标签' : 'Quality Tags',
                    value: _qualityToggle,
                    onChanged: (v) => setState(() {
                      _qualityToggle = v;
                      _dirty = true;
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
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                  second: TextField(
                    controller: _fileTplCtrl,
                    decoration: InputDecoration(
                      labelText: zh ? '专属文件名模板（可选）' : 'Custom Filename',
                      hintText: '{time}_seed{seed}_{index}',
                    ),
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                ),
              ],
            ),
          ),
        ),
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
              if (p == null)
                const SizedBox.shrink()
              else
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: zh ? '删除预设' : 'Delete',
                      onPressed: () {
                        final removed = c.deletePreset(p.id);
                        widget.onDeleted();
                        if (removed != null) {
                          showDeleteUndo(
                            context,
                            name: removed.name,
                            zh: zh,
                            onUndo: () => c.restorePreset(removed),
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
                        final dup = c.duplicatePreset(p.id);
                        if (dup != null) widget.onSaved(dup.id);
                      },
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
                  _dirty ? (zh ? '保存修改 *' : 'Save *') : (zh ? '保存预设' : 'Save'),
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
    this.dotColor,
    this.trailing,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData? icon;
  final Color? dotColor;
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

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 8),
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
                  color: widget.selected ? primary : palette.mutedText,
                ),
              const SizedBox(width: 7),
              Expanded(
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
