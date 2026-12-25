import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/prompt_models.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/services/snippet_tree.dart';

class SnippetsTab extends StatefulWidget {
  const SnippetsTab({super.key, required this.controller});

  final AppController controller;

  @override
  State<SnippetsTab> createState() => _SnippetsTabState();
}

class _SnippetsTabState extends State<SnippetsTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCategory = '';
  String _selectedSubgroup = '';
  bool _composerMode = false;
  bool _replaceMode = false;
  bool _compactView = false;
  int _targetCharacterIndex = 0;
  bool _createNewChar = false;

  final List<String> _composerIds = [];
  final Map<String, double> _tempWeights = {};
  final Set<String> _expandedMasterIds = {};
  final Map<String, List<String>> _masterBranchPicked = {};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> _pickedBranchesFor(
    Snippet master,
    List<BranchGroupBucket> groups,
  ) {
    return _masterBranchPicked.putIfAbsent(
      master.id,
      () => SnippetTreeHelper.defaultBranchSelection(master, groups),
    );
  }

  void _applyItems(List<Snippet> items, {Map<String, double>? weights}) {
    final zh = widget.controller.strings.zh;
    final resolvedIdx = widget.controller.applySnippetsToStudio(
      items: items,
      weights: weights ?? const {},
      replace: _replaceMode,
      targetCharacterIndex: _targetCharacterIndex,
      createNewCharacter: _createNewChar,
    );
    if (_createNewChar) {
      setState(() {
        _createNewChar = false;
        _targetCharacterIndex = resolvedIdx;
      });
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          zh
              ? '已${_replaceMode ? '覆盖' : '追加'}写入 ${items.length} 个词块到创作工坊'
              : 'Applied ${items.length} snippet(s) to Studio',
        ),
        action: SnackBarAction(
          label: zh ? '前往工坊' : 'Open Studio',
          onPressed: () =>
              widget.controller.selectDestination(AppDestination.studio),
        ),
      ),
    );
  }

  void _toggleComposerSelection(Snippet s) {
    setState(() {
      if (_composerIds.contains(s.id)) {
        _composerIds.remove(s.id);
      } else {
        _composerIds.add(s.id);
      }
    });
  }

  Future<void> _openSnippetEditor({
    Snippet? existing,
    Snippet? presetParent,
    String? presetBranchGroup,
    SnippetTarget? presetTarget,
  }) async {
    final zh = widget.controller.strings.zh;
    final cats = widget.controller.categories;
    final tree = widget.controller.snippetTree;

    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final contentCtrl = TextEditingController(text: existing?.content ?? '');
    final subgroupCtrl = TextEditingController(text: existing?.subgroup ?? '');
    final branchGroupCtrl = TextEditingController(
      text: existing?.branchGroup ?? presetBranchGroup ?? '',
    );

    var category =
        existing?.category ??
        presetParent?.category ??
        (_selectedCategory.isNotEmpty
            ? _selectedCategory
            : (cats.isNotEmpty ? cats.first.name : '画风'));
    var target =
        existing?.target ??
        presetTarget ??
        (cats.where((c) => c.name == category).firstOrNull?.target ??
            SnippetTarget.positive);
    var parentId = existing?.parentId ?? presetParent?.id ?? '';
    var branchDefault = existing?.branchDefault ?? false;

    final masterCandidates = tree.roots
        .where((r) => r.id != existing?.id)
        .toList();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            existing == null
                ? (presetParent != null
                      ? (zh
                            ? '为「${presetParent.name}」新建分支词块'
                            : 'New Branch Snippet')
                      : (zh ? '新建词块' : 'New Snippet'))
                : (zh ? '编辑词块' : 'Edit Snippet'),
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: zh ? '词块名称（仅本地展示）' : 'Snippet Name',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: cats.any((c) => c.name == category)
                              ? category
                              : null,
                          decoration: InputDecoration(
                            labelText: zh ? '所属大标签' : 'Category',
                          ),
                          items: cats
                              .map(
                                (c) => DropdownMenuItem(
                                  value: c.name,
                                  child: Text(c.name),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v == null) return;
                            setDialogState(() {
                              category = v;
                              final cat = cats
                                  .where((c) => c.name == v)
                                  .firstOrNull;
                              if (cat != null && presetTarget == null) {
                                target = cat.target;
                              }
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: subgroupCtrl,
                          decoration: InputDecoration(
                            labelText: zh ? '二级小分组（可选）' : 'Subgroup',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<SnippetTarget>(
                    initialValue: target,
                    decoration: InputDecoration(
                      labelText: zh ? '写入目标栏位' : 'Target Slot',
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
                      if (v != null) setDialogState(() => target = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: contentCtrl,
                    minLines: 3,
                    maxLines: 6,
                    decoration: InputDecoration(
                      labelText: zh ? '英文提示词内容' : 'Prompt Content',
                      hintText: 'e.g. long silver hair, starry dress...',
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Divider(),
                  const SizedBox(height: 8),
                  Text(
                    zh
                        ? '主-分归属结构（可选：挂到角色主词块下实现一键换装）'
                        : 'Parent-Branch Relation (optional)',
                    style: Theme.of(ctx).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: masterCandidates.any((m) => m.id == parentId)
                        ? parentId
                        : '',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: zh ? '归属主词块' : 'Parent Master Snippet',
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(
                          zh ? '独立词块（无父级）' : 'Standalone (No parent)',
                        ),
                      ),
                      ...masterCandidates.map(
                        (m) => DropdownMenuItem(
                          value: m.id,
                          child: Text(m.name, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ],
                    onChanged: (v) => setDialogState(() => parentId = v ?? ''),
                  ),
                  if (parentId.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: branchGroupCtrl,
                      decoration: InputDecoration(
                        labelText: zh
                            ? '分支分组名（如 服装 / 发型 / 专属反向）'
                            : 'Branch Group',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: SnippetTreeHelper.suggestedBranchGroups
                          .map(
                            (g) => ActionChip(
                              label: Text(
                                g.name,
                                style: const TextStyle(fontSize: 11),
                              ),
                              onPressed: () {
                                setDialogState(() {
                                  branchGroupCtrl.text = g.name;
                                  if (g.negative) {
                                    final master = masterCandidates
                                        .where((m) => m.id == parentId)
                                        .firstOrNull;
                                    if (master != null) {
                                      target =
                                          SnippetTreeHelper.negativeTargetForMaster(
                                            master.target,
                                          );
                                    }
                                  }
                                });
                              },
                            ),
                          )
                          .toList(),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(zh ? '设为该分组默认搭配' : 'Default in branch group'),
                      value: branchDefault,
                      onChanged: (v) =>
                          setDialogState(() => branchDefault = v == true),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () {
                  final removed = widget.controller.deleteSnippet(existing.id);
                  Navigator.pop(ctx, false);
                  if (removed != null && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          zh ? '已删除词块「${removed.name}」' : 'Deleted snippet',
                        ),
                        action: SnackBarAction(
                          label: zh ? '撤销' : 'Undo',
                          onPressed: () =>
                              widget.controller.restoreSnippet(removed),
                        ),
                      ),
                    );
                  }
                },
                child: Text(
                  zh ? '删除' : 'Delete',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty ||
                    contentCtrl.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: Text(zh ? '保存' : 'Save'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      final base =
          existing ??
          Snippet(
            id: '',
            name: nameCtrl.text.trim(),
            category: category,
            target: target,
            content: contentCtrl.text.trim(),
          );
      widget.controller.upsertSnippet(
        base.copyWith(
          name: nameCtrl.text.trim(),
          category: category,
          subgroup: subgroupCtrl.text.trim(),
          clearSubgroup: subgroupCtrl.text.trim().isEmpty,
          target: target,
          content: contentCtrl.text.trim(),
          parentId: parentId.isEmpty ? null : parentId,
          clearParent: parentId.isEmpty,
          branchGroup: parentId.isEmpty ? null : branchGroupCtrl.text.trim(),
          clearBranchGroup:
              parentId.isEmpty || branchGroupCtrl.text.trim().isEmpty,
          branchDefault: parentId.isNotEmpty && branchDefault,
        ),
      );
    }

    nameCtrl.dispose();
    contentCtrl.dispose();
    subgroupCtrl.dispose();
    branchGroupCtrl.dispose();
  }

  Future<void> _openCategoryManager() async {
    final zh = widget.controller.strings.zh;
    final nameCtrl = TextEditingController();
    var target = SnippetTarget.positive;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final cats = widget.controller.categories;
          return AlertDialog(
            title: Text(zh ? '管理自定义大标签' : 'Manage Categories'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: nameCtrl,
                          decoration: InputDecoration(
                            labelText: zh ? '新标签名称' : 'Category Name',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      DropdownButton<SnippetTarget>(
                        value: target,
                        items: SnippetTarget.values
                            .map(
                              (t) => DropdownMenuItem(
                                value: t,
                                child: Text(t.label(zh)),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setDialogState(() => target = v);
                        },
                      ),
                      const SizedBox(width: 6),
                      FilledButton(
                        onPressed: () {
                          if (nameCtrl.text.trim().isEmpty) return;
                          widget.controller.addCategory(
                            SnippetCategory(
                              name: nameCtrl.text.trim(),
                              target: target,
                            ),
                          );
                          nameCtrl.clear();
                          setDialogState(() {});
                        },
                        child: Text(zh ? '添加' : 'Add'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: cats.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (_, idx) {
                        final cat = cats[idx];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(cat.name),
                          subtitle: Text(cat.target.label(zh)),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () {
                              widget.controller.deleteCategory(cat.name);
                              setDialogState(() {});
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(zh ? '完成' : 'Done'),
              ),
            ],
          );
        },
      ),
    );
    nameCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final colorScheme = Theme.of(context).colorScheme;
    final tree = c.snippetTree;
    final cats = c.categories;
    final query = _searchCtrl.text.trim().toLowerCase();

    final visibleRoots =
        tree.roots.where((root) {
          if (_selectedCategory.isNotEmpty &&
              root.category != _selectedCategory) {
            return false;
          }
          if (_selectedSubgroup.isNotEmpty &&
              (root.subgroup ?? '') != _selectedSubgroup) {
            return false;
          }
          if (query.isEmpty) return true;
          final selfMatch =
              root.name.toLowerCase().contains(query) ||
              root.content.toLowerCase().contains(query) ||
              root.category.toLowerCase().contains(query) ||
              (root.subgroup?.toLowerCase().contains(query) ?? false);
          if (selfMatch) return true;
          // Search penetrates child branches!
          final children = tree.childrenByParent[root.id] ?? const [];
          return children.any(
            (ch) =>
                ch.name.toLowerCase().contains(query) ||
                ch.content.toLowerCase().contains(query) ||
                (ch.branchGroup?.toLowerCase().contains(query) ?? false),
          );
        }).toList()..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
        });

    final selectedCatObj = cats
        .where((x) => x.name == _selectedCategory)
        .firstOrNull;
    final subgroups = selectedCatObj?.subgroups ?? const <String>[];
    final roleCount = max(1, c.config.characters.length);

    final byId = {for (final s in c.snippets) s.id: s};
    final composerSnippets = _composerIds
        .map((id) => byId[id])
        .whereType<Snippet>()
        .toList();

    return Column(
      children: [
        // Top controls bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: false,
                        label: Text(zh ? '直放工坊' : 'Quick Insert'),
                        icon: const Icon(Icons.flash_on_rounded, size: 15),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text(zh ? '多选拼装' : 'Composer'),
                        icon: const Icon(Icons.layers_outlined, size: 15),
                      ),
                    ],
                    selected: {_composerMode},
                    onSelectionChanged: (s) =>
                        setState(() => _composerMode = s.first),
                  ),
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: false,
                        label: Text(zh ? '追加' : 'Append'),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text(zh ? '覆盖' : 'Replace'),
                      ),
                    ],
                    selected: {_replaceMode},
                    onSelectionChanged: (s) =>
                        setState(() => _replaceMode = s.first),
                  ),
                  SizedBox(
                    width: 220,
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        hintText: zh ? '搜索词块或分支...' : 'Search snippets...',
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 16),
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
                  IconButton(
                    tooltip: _compactView
                        ? (zh ? '切换卡片视图' : 'Card View')
                        : (zh ? '切换紧凑胶囊视图' : 'Compact Chips'),
                    onPressed: () =>
                        setState(() => _compactView = !_compactView),
                    icon: Icon(
                      _compactView
                          ? Icons.view_agenda_outlined
                          : Icons.grid_view_rounded,
                    ),
                  ),
                  IconButton(
                    tooltip: zh ? '当前筛选随机抽 1 个放入工坊' : 'Pick Random',
                    onPressed: visibleRoots.isEmpty
                        ? null
                        : () {
                            final pick =
                                visibleRoots[Random().nextInt(
                                  visibleRoots.length,
                                )];
                            _applyItems([pick]);
                          },
                    icon: const Icon(Icons.casino_outlined),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openCategoryManager,
                    icon: const Icon(Icons.label_outline_rounded, size: 16),
                    label: Text(zh ? '标签管理' : 'Tags'),
                  ),
                  FilledButton.icon(
                    onPressed: () => _openSnippetEditor(),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: Text(zh ? '新建词块' : 'New Snippet'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Target Character selector bar (from v1.14.1!)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    zh ? '人物目标：' : 'Target Role:',
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                  for (var i = 0; i < roleCount; i++)
                    ChoiceChip(
                      label: Text(
                        zh ? '角色 #${i + 1}' : 'Role #${i + 1}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: !_createNewChar && _targetCharacterIndex == i,
                      onSelected: (_) => setState(() {
                        _createNewChar = false;
                        _targetCharacterIndex = i;
                      }),
                    ),
                  ChoiceChip(
                    label: Text(
                      zh ? '＋ 新角色' : '+ New Role',
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: _createNewChar,
                    onSelected: (_) => setState(() => _createNewChar = true),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Categories filter strip
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text(zh ? '全部 (${tree.roots.length})' : 'All'),
                    selected: _selectedCategory.isEmpty,
                    onSelected: (_) => setState(() {
                      _selectedCategory = '';
                      _selectedSubgroup = '';
                    }),
                  ),
                  for (final cat in cats)
                    ChoiceChip(
                      label: Text(cat.name),
                      selected: _selectedCategory == cat.name,
                      onSelected: (_) => setState(() {
                        _selectedCategory = cat.name;
                        _selectedSubgroup = '';
                      }),
                    ),
                ],
              ),
              if (subgroups.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    FilterChip(
                      label: Text(zh ? '全部小分组' : 'All Subgroups'),
                      selected: _selectedSubgroup.isEmpty,
                      onSelected: (_) => setState(() => _selectedSubgroup = ''),
                    ),
                    for (final sub in subgroups)
                      FilterChip(
                        label: Text(sub),
                        selected: _selectedSubgroup == sub,
                        onSelected: (_) =>
                            setState(() => _selectedSubgroup = sub),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        // Snippets list / chips grid
        Expanded(
          child: visibleRoots.isEmpty
              ? Center(
                  child: Text(
                    zh ? '暂无匹配的词块，点击右上角「新建词块」添加' : 'No matching snippets',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_compactView)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: visibleRoots.map((root) {
                          final selected = _composerIds.contains(root.id);
                          final hasBranches =
                              (tree.childrenByParent[root.id]?.isNotEmpty ??
                              false);
                          return InputChip(
                            selected: selected,
                            avatar: root.pinned
                                ? const Icon(Icons.star_rounded, size: 15)
                                : (hasBranches
                                      ? const Icon(
                                          Icons.account_tree_outlined,
                                          size: 15,
                                        )
                                      : null),
                            label: Text(
                              '${root.name}${hasBranches ? ' (${tree.childrenByParent[root.id]!.length})' : ''}',
                            ),
                            onPressed: () {
                              if (_composerMode) {
                                _toggleComposerSelection(root);
                              } else {
                                _applyItems([root]);
                              }
                            },
                            onDeleted: () => _openSnippetEditor(existing: root),
                            deleteIcon: const Icon(
                              Icons.edit_outlined,
                              size: 14,
                            ),
                          );
                        }).toList(),
                      )
                    else
                      for (final root in visibleRoots) ...[
                        _buildSnippetCard(
                          context,
                          root: root,
                          tree: tree,
                          query: query,
                          zh: zh,
                        ),
                        const SizedBox(height: 10),
                      ],
                  ],
                ),
        ),
        // Sticky Composer Bar in Composer Mode
        if (_composerMode && composerSnippets.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              border: Border(
                top: BorderSide(color: colorScheme.outlineVariant),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: composerSnippets.map((s) {
                    final w = _tempWeights[s.id] ?? 1.0;
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: colorScheme.outlineVariant),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(s.name, style: const TextStyle(fontSize: 12)),
                          const SizedBox(width: 6),
                          InkWell(
                            onTap: () => setState(() {
                              _tempWeights[s.id] = PromptTools.clampWeight(
                                w - 0.1,
                              );
                            }),
                            child: const Icon(Icons.remove, size: 14),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              '×${PromptTools.formatWeight(w)}',
                              style: TextStyle(
                                fontSize: 11,
                                color: colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => setState(() {
                              _tempWeights[s.id] = PromptTools.clampWeight(
                                w + 0.1,
                              );
                            }),
                            child: const Icon(Icons.add, size: 14),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () =>
                                setState(() => _composerIds.remove(s.id)),
                            child: const Icon(Icons.close, size: 14),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      zh
                          ? '拼装台已选 ${composerSnippets.length} 项'
                          : '${composerSnippets.length} selected in composer',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => setState(() {
                        _composerIds.clear();
                        _tempWeights.clear();
                      }),
                      child: Text(zh ? '清空' : 'Clear'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () =>
                          _applyItems(composerSnippets, weights: _tempWeights),
                      icon: const Icon(Icons.send_rounded, size: 16),
                      label: Text(
                        zh
                            ? '${_replaceMode ? '覆盖' : '追加'}写入创作工坊'
                            : 'Apply to Studio',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSnippetCard(
    BuildContext context, {
    required Snippet root,
    required SnippetBranchTree tree,
    required String query,
    required bool zh,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final groups = tree.groupsByParent[root.id] ?? const <BranchGroupBucket>[];
    final children = tree.childrenByParent[root.id] ?? const <Snippet>[];
    final childMatchesQuery =
        query.isNotEmpty &&
        children.any(
          (ch) =>
              ch.name.toLowerCase().contains(query) ||
              ch.content.toLowerCase().contains(query) ||
              (ch.branchGroup?.toLowerCase().contains(query) ?? false),
        );
    final expanded = _expandedMasterIds.contains(root.id) || childMatchesQuery;
    final selected = _composerIds.contains(root.id);
    final pickedBranchIds = groups.isNotEmpty
        ? _pickedBranchesFor(root, groups)
        : const <String>[];

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? colorScheme.primary : colorScheme.outlineVariant,
          width: selected ? 1.6 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  tooltip: zh ? '星标置顶' : 'Pin',
                  onPressed: () => widget.controller.toggleSnippetPin(root.id),
                  icon: Icon(
                    root.pinned
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    color: root.pinned ? colorScheme.primary : null,
                  ),
                ),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        root.name,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          root.target.label(zh),
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                      if (root.subgroup != null && root.subgroup!.isNotEmpty)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            root.subgroup!,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                ),
                if (children.isNotEmpty)
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        if (_expandedMasterIds.contains(root.id)) {
                          _expandedMasterIds.remove(root.id);
                        } else {
                          _expandedMasterIds.add(root.id);
                        }
                      });
                    },
                    icon: Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.account_tree_outlined,
                      size: 16,
                    ),
                    label: Text(
                      zh
                          ? '分支 (${children.length})'
                          : 'Branches (${children.length})',
                    ),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  tooltip: zh ? '为此主词块新建分支（如服装/发型）' : 'Add Branch',
                  onPressed: () => _openSnippetEditor(
                    presetParent: root,
                    presetBranchGroup: '服装',
                    presetTarget: root.target,
                  ),
                  icon: const Icon(Icons.add_circle_outline_rounded),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  tooltip: zh ? '编辑词块' : 'Edit',
                  onPressed: () => _openSnippetEditor(existing: root),
                  icon: const Icon(Icons.edit_outlined),
                ),
                const SizedBox(width: 4),
                FilledButton.tonal(
                  onPressed: () {
                    if (_composerMode) {
                      _toggleComposerSelection(root);
                    } else if (children.isNotEmpty) {
                      final byId = {for (final ch in children) ch.id: ch};
                      final bundle = <Snippet>[
                        root,
                        ...pickedBranchIds
                            .map((id) => byId[id])
                            .whereType<Snippet>(),
                      ];
                      _applyItems(bundle);
                    } else {
                      _applyItems([root]);
                    }
                  },
                  child: Text(
                    _composerMode
                        ? (selected
                              ? (zh ? '已选' : 'Picked')
                              : (zh ? '加入拼装' : 'Pick'))
                        : (children.isNotEmpty
                              ? (zh ? '整组放入' : 'Apply Set')
                              : (zh ? '放入工坊' : 'Insert')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              root.content,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            if (expanded && groups.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final bucket in groups) ...[
                      Row(
                        children: [
                          Text(
                            bucket.name,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () => widget.controller
                                .toggleBranchGroupMode(root.id, bucket.name),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                bucket.mode == BranchMode.single
                                    ? (zh ? '单选互斥' : 'Single')
                                    : (zh ? '多选叠加' : 'Multi'),
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: bucket.items.map((branch) {
                          final isPicked = pickedBranchIds.contains(branch.id);
                          return FilterChip(
                            selected: isPicked,
                            label: Text(
                              '${branch.name}${branch.branchDefault ? ' ★' : ''}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            onSelected: (_) {
                              setState(() {
                                final updated =
                                    SnippetTreeHelper.toggleBranchInSelection(
                                      currentIds: pickedBranchIds,
                                      branch: branch,
                                      siblingsInGroup: bucket.items,
                                      mode: bucket.mode,
                                    );
                                _masterBranchPicked[root.id] = updated;
                                if (_composerMode) {
                                  final synced =
                                      SnippetTreeHelper.toggleBranchInSelection(
                                        currentIds: _composerIds,
                                        branch: branch,
                                        siblingsInGroup: bucket.items,
                                        mode: bucket.mode,
                                      );
                                  _composerIds
                                    ..clear()
                                    ..addAll(synced);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: () => _openSnippetEditor(
                            presetParent: root,
                            presetBranchGroup: '专属反向',
                            presetTarget:
                                SnippetTreeHelper.negativeTargetForMaster(
                                  root.target,
                                ),
                          ),
                          icon: const Icon(Icons.block_rounded, size: 15),
                          label: Text(zh ? '+ 专属反向词' : '+ Exclusive Negative'),
                        ),
                        const Spacer(),
                        FilledButton.icon(
                          onPressed: () {
                            final byId = {for (final ch in children) ch.id: ch};
                            final bundle = <Snippet>[
                              root,
                              ...pickedBranchIds
                                  .map((id) => byId[id])
                                  .whereType<Snippet>(),
                            ];
                            _applyItems(bundle);
                          },
                          icon: const Icon(
                            Icons.auto_awesome_rounded,
                            size: 15,
                          ),
                          label: Text(
                            zh
                                ? '整组写入 (${1 + pickedBranchIds.length} 项)'
                                : 'Apply Bundle (${1 + pickedBranchIds.length})',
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
    );
  }
}
