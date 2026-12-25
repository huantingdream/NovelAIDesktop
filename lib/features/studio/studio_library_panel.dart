import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/ai_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/services/snippet_tree.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

/// Docked Left Creation Library right inside Studio:
/// `词块` (Snippets + Parent-Branch Outfit Switcher + Drag/Click Insert)
/// `AI` (Multi-protocol Natural Language -> Prompt Converter)
/// `预设` (1-Click Full Presets + Partial Apply + PNG Preset Import)
class StudioLibraryPanel extends StatelessWidget {
  const StudioLibraryPanel({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    final palette = StudioPalette.of(context);
    final activeTab = controller.libraryTabIndex;

    return Material(
      color: palette.panelBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
            child: Center(
              child: StudioSegment<int>(
                compact: true,
                items: [
                  (
                    value: 0,
                    label: zh ? '词块' : 'Snippets',
                    icon: Icons.widgets_outlined,
                  ),
                  (
                    value: 1,
                    label: zh ? 'AI 转换' : 'AI',
                    icon: Icons.auto_fix_high_outlined,
                  ),
                  (
                    value: 2,
                    label: zh ? '预设' : 'Presets',
                    icon: Icons.bookmarks_outlined,
                  ),
                ],
                selected: activeTab,
                onChanged: controller.setLibraryTabIndex,
              ),
            ),
          ),
          Container(height: 1, color: palette.hairline),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              child: switch (activeTab) {
                0 => _InlineSnippetsView(
                  key: const ValueKey('lib-snippets'),
                  controller: controller,
                ),
                1 => _InlineAiView(
                  key: const ValueKey('lib-ai'),
                  controller: controller,
                ),
                _ => _InlinePresetsView(
                  key: const ValueKey('lib-presets'),
                  controller: controller,
                ),
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 0: INLINE SNIPPETS (CLICK OR DRAG DIRECTLY INTO LIVE STUDIO PROMPT!)
// ---------------------------------------------------------------------------

class _InlineSnippetsView extends StatefulWidget {
  const _InlineSnippetsView({super.key, required this.controller});
  final AppController controller;

  @override
  State<_InlineSnippetsView> createState() => _InlineSnippetsViewState();
}

class _InlineSnippetsViewState extends State<_InlineSnippetsView> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCat = '';
  bool _composerMode = false;
  bool _replaceMode = false;
  int _targetRoleIdx = 0;
  bool _createNewRole = false;

  final List<String> _composerIds = [];
  final Map<String, double> _tempWeights = {};
  final Set<String> _expandedMasterIds = {};
  final Map<String, List<String>> _masterPickedBranches = {};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> _pickedBranchesFor(
    Snippet master,
    List<BranchGroupBucket> groups,
  ) {
    return _masterPickedBranches.putIfAbsent(
      master.id,
      () => SnippetTreeHelper.defaultBranchSelection(master, groups),
    );
  }

  void _applyItems(List<Snippet> items, {Map<String, double>? weights}) {
    final zh = widget.controller.strings.zh;
    final resolved = widget.controller.applySnippetsToStudio(
      items: items,
      weights: weights ?? const {},
      replace: _replaceMode,
      targetCharacterIndex: _targetRoleIdx,
      createNewCharacter: _createNewRole,
    );
    if (_createNewRole) {
      setState(() {
        _createNewRole = false;
        _targetRoleIdx = resolved;
      });
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1600),
        content: Text(
          zh
              ? '已${_replaceMode ? '覆盖' : '加入'} ${items.length} 个词块到下方提示词'
              : 'Applied ${items.length} snippet(s) to prompt',
        ),
      ),
    );
  }

  Future<void> _openEditor({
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
    final branchGroupCtrl = TextEditingController(
      text: existing?.branchGroup ?? presetBranchGroup ?? '',
    );

    var category =
        existing?.category ??
        presetParent?.category ??
        (_selectedCat.isNotEmpty
            ? _selectedCat
            : (cats.isNotEmpty ? cats.first.name : '画风'));
    var target =
        existing?.target ??
        presetTarget ??
        (cats.where((c) => c.name == category).firstOrNull?.target ??
            SnippetTarget.positive);
    var parentId = existing?.parentId ?? presetParent?.id ?? '';
    var branchDefault = existing?.branchDefault ?? false;
    final masters = tree.roots.where((r) => r.id != existing?.id).toList();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(
            existing == null
                ? (presetParent != null
                      ? (zh ? '新建分支：${presetParent.name}' : 'New Branch')
                      : (zh ? '新建词块' : 'New Snippet'))
                : (zh ? '编辑词块' : 'Edit Snippet'),
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: zh ? '词块标题（仅本地展示）' : 'Name',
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
                            labelText: zh ? '分类' : 'Category',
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
                            setS(() {
                              category = v;
                              final found = cats
                                  .where((c) => c.name == v)
                                  .firstOrNull;
                              if (found != null && presetTarget == null) {
                                target = found.target;
                              }
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<SnippetTarget>(
                          initialValue: target,
                          decoration: InputDecoration(
                            labelText: zh ? '默认写入栏位' : 'Target Slot',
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
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: contentCtrl,
                    minLines: 3,
                    maxLines: 6,
                    style: StudioFonts.monoStyle(size: 12),
                    decoration: InputDecoration(
                      labelText: zh ? '英文提示词内容' : 'Prompt Content',
                      hintText: 'e.g. anime style, cinematic lighting...',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: masters.any((m) => m.id == parentId)
                        ? parentId
                        : '',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: zh ? '归属主词块（可选：实现一键换装）' : 'Parent Master',
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(zh ? '独立词块' : 'Standalone'),
                      ),
                      ...masters.map(
                        (m) => DropdownMenuItem(
                          value: m.id,
                          child: Text(m.name, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ],
                    onChanged: (v) => setS(() => parentId = v ?? ''),
                  ),
                  if (parentId.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: branchGroupCtrl,
                      decoration: InputDecoration(
                        labelText: zh
                            ? '分支分组（如 服装 / 发型 / 专属反向）'
                            : 'Branch Group',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 5,
                      children: SnippetTreeHelper.suggestedBranchGroups
                          .map(
                            (g) => ActionChip(
                              label: Text(g.name),
                              onPressed: () => setS(() {
                                branchGroupCtrl.text = g.name;
                                if (g.negative) {
                                  final m = masters
                                      .where((x) => x.id == parentId)
                                      .firstOrNull;
                                  if (m != null) {
                                    target =
                                        SnippetTreeHelper.negativeTargetForMaster(
                                          m.target,
                                        );
                                  }
                                }
                              }),
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 6),
                    StudioSwitchRow(
                      label: zh ? '设为该分组默认搭配' : 'Default in group',
                      value: branchDefault,
                      onChanged: (v) => setS(() => branchDefault = v),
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
                        content: Text(zh ? '已删除「${removed.name}」' : 'Deleted'),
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

    if (ok == true) {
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
    branchGroupCtrl.dispose();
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

    final visibleRoots =
        tree.roots.where((root) {
          if (_selectedCat.isNotEmpty && root.category != _selectedCat) {
            return false;
          }
          if (q.isEmpty) return true;
          if (root.name.toLowerCase().contains(q) ||
              root.content.toLowerCase().contains(q) ||
              root.category.toLowerCase().contains(q)) {
            return true;
          }
          final children = tree.childrenByParent[root.id] ?? const [];
          return children.any(
            (ch) =>
                ch.name.toLowerCase().contains(q) ||
                ch.content.toLowerCase().contains(q) ||
                (ch.branchGroup?.toLowerCase().contains(q) ?? false),
          );
        }).toList()..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
        });

    final roleCount = max(1, c.config.characters.length);
    final byId = {for (final s in c.snippets) s.id: s};
    final pickedComposer = _composerIds
        .map((id) => byId[id])
        .whereType<Snippet>()
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Compact search + actions row
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded, size: 15),
                    hintText: zh ? '搜索词块 / 角色分支...' : 'Search snippets...',
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.close_rounded, size: 14),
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
              const SizedBox(width: 5),
              StudioTopPill(
                icon: Icons.add_rounded,
                tooltip: zh ? '新建词块' : 'New Snippet',
                accent: true,
                onTap: () => _openEditor(),
              ),
            ],
          ),
        ),
        // Compact Mode & Append/Replace strip
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              _MiniToggleChip(
                label: _composerMode
                    ? (zh ? '多选拼装' : 'Compose')
                    : (zh ? '单击直插' : '1-Click'),
                active: _composerMode,
                onTap: () => setState(() => _composerMode = !_composerMode),
              ),
              const SizedBox(width: 5),
              _MiniToggleChip(
                label: _replaceMode
                    ? (zh ? '覆盖模式' : 'Replace')
                    : (zh ? '追加模式' : 'Append'),
                active: _replaceMode,
                onTap: () => setState(() => _replaceMode = !_replaceMode),
              ),
              const Spacer(),
              // Compact target role picker when using character snippets
              PopupMenuButton<int>(
                tooltip: zh ? '角色词默认写入目标' : 'Target character slot',
                onSelected: (v) {
                  setState(() {
                    if (v < 0) {
                      _createNewRole = true;
                    } else {
                      _createNewRole = false;
                      _targetRoleIdx = v;
                    }
                  });
                },
                itemBuilder: (_) => [
                  for (var i = 0; i < roleCount; i++)
                    PopupMenuItem(
                      value: i,
                      child: Text(zh ? '写入角色 #${i + 1}' : 'Role #${i + 1}'),
                    ),
                  PopupMenuItem(
                    value: -1,
                    child: Text(zh ? '＋ 自动新建角色' : '+ New Role'),
                  ),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: palette.inputBg,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.person_outline_rounded,
                        size: 12,
                        color: palette.mutedText,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        _createNewRole
                            ? (zh ? '新角色' : 'New')
                            : '#${_targetRoleIdx + 1}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 7),
        // Horizontal category strip
        SizedBox(
          height: 26,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            children: [
              _MiniCatChip(
                label: zh ? '全部' : 'All',
                selected: _selectedCat.isEmpty,
                onTap: () => setState(() => _selectedCat = ''),
              ),
              for (final cat in cats)
                _MiniCatChip(
                  label: cat.name,
                  selected: _selectedCat == cat.name,
                  onTap: () => setState(() => _selectedCat = cat.name),
                ),
            ],
          ),
        ),
        const SizedBox(height: 7),
        Container(height: 1, color: palette.hairline),
        // Snippets list (click OR drag straight into Prompt/Character dock!)
        Expanded(
          child: visibleRoots.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      zh ? '暂无词块，点右上角 + 新建' : 'No snippets yet',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(9),
                  itemCount: visibleRoots.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (ctx, idx) {
                    final root = visibleRoots[idx];
                    final groups = tree.groupsByParent[root.id] ?? const [];
                    final children = tree.childrenByParent[root.id] ?? const [];
                    final childMatches =
                        q.isNotEmpty &&
                        children.any(
                          (ch) =>
                              ch.name.toLowerCase().contains(q) ||
                              ch.content.toLowerCase().contains(q),
                        );
                    final expanded =
                        _expandedMasterIds.contains(root.id) || childMatches;
                    final pickedBranches = groups.isNotEmpty
                        ? _pickedBranchesFor(root, groups)
                        : const <String>[];
                    final byChildId = {for (final ch in children) ch.id: ch};
                    final activeBundleItems = <Snippet>[
                      root,
                      ...pickedBranches
                          .map((id) => byChildId[id])
                          .whereType<Snippet>(),
                    ];
                    final isPickedInComposer = _composerIds.contains(root.id);

                    return _CompactSnippetItem(
                      root: root,
                      childrenCount: children.length,
                      groups: groups,
                      pickedBranchIds: pickedBranches,
                      expanded: expanded,
                      composerMode: _composerMode,
                      pickedInComposer: isPickedInComposer,
                      bundle: DraggedSnippetBundle(
                        title: root.name,
                        items: activeBundleItems,
                      ),
                      zh: zh,
                      onTapCard: () {
                        if (_composerMode) {
                          setState(() {
                            if (isPickedInComposer) {
                              _composerIds.remove(root.id);
                            } else {
                              _composerIds.add(root.id);
                            }
                          });
                        } else {
                          _applyItems(activeBundleItems);
                        }
                      },
                      onToggleExpand: () {
                        setState(() {
                          if (_expandedMasterIds.contains(root.id)) {
                            _expandedMasterIds.remove(root.id);
                          } else {
                            _expandedMasterIds.add(root.id);
                          }
                        });
                      },
                      onTogglePin: () => c.toggleSnippetPin(root.id),
                      onEdit: () => _openEditor(existing: root),
                      onAddBranch: () => _openEditor(
                        presetParent: root,
                        presetBranchGroup: '服装',
                        presetTarget: root.target,
                      ),
                      onToggleBranchMode: (grp) =>
                          c.toggleBranchGroupMode(root.id, grp),
                      onToggleBranchPick: (branch, siblings, mode) {
                        setState(() {
                          final next =
                              SnippetTreeHelper.toggleBranchInSelection(
                                currentIds: pickedBranches,
                                branch: branch,
                                siblingsInGroup: siblings,
                                mode: mode,
                              );
                          _masterPickedBranches[root.id] = next;
                        });
                      },
                      onApplyBundle: () => _applyItems(activeBundleItems),
                    );
                  },
                ),
        ),
        // Sticky Composer Action Footer
        if (_composerMode && pickedComposer.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: palette.elevatedBg,
              border: Border(top: BorderSide(color: palette.hairline)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: pickedComposer.map((s) {
                    final w = _tempWeights[s.id] ?? 1.0;
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: palette.inputBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: palette.hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(s.name, style: const TextStyle(fontSize: 10.5)),
                          const SizedBox(width: 4),
                          GestureDetector(
                            onTap: () => setState(() {
                              _tempWeights[s.id] = PromptTools.clampWeight(
                                w - 0.1,
                              );
                            }),
                            child: const Icon(Icons.remove, size: 11),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Text(
                              '×${PromptTools.formatWeight(w)}',
                              style: StudioFonts.monoStyle(
                                size: 10,
                                color: primary,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => setState(() {
                              _tempWeights[s.id] = PromptTools.clampWeight(
                                w + 0.1,
                              );
                            }),
                            child: const Icon(Icons.add, size: 11),
                          ),
                          const SizedBox(width: 2),
                          GestureDetector(
                            onTap: () =>
                                setState(() => _composerIds.remove(s.id)),
                            child: const Icon(Icons.close, size: 11),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => setState(() {
                        _composerIds.clear();
                        _tempWeights.clear();
                      }),
                      child: Text(zh ? '清空' : 'Clear'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () =>
                          _applyItems(pickedComposer, weights: _tempWeights),
                      child: Text(
                        zh
                            ? '填入提示词 (${pickedComposer.length})'
                            : 'Apply (${pickedComposer.length})',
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
}

class _CompactSnippetItem extends StatefulWidget {
  const _CompactSnippetItem({
    required this.root,
    required this.childrenCount,
    required this.groups,
    required this.pickedBranchIds,
    required this.expanded,
    required this.composerMode,
    required this.pickedInComposer,
    required this.bundle,
    required this.zh,
    required this.onTapCard,
    required this.onToggleExpand,
    required this.onTogglePin,
    required this.onEdit,
    required this.onAddBranch,
    required this.onToggleBranchMode,
    required this.onToggleBranchPick,
    required this.onApplyBundle,
  });

  final Snippet root;
  final int childrenCount;
  final List<BranchGroupBucket> groups;
  final List<String> pickedBranchIds;
  final bool expanded;
  final bool composerMode;
  final bool pickedInComposer;
  final DraggedSnippetBundle bundle;
  final bool zh;
  final VoidCallback onTapCard;
  final VoidCallback onToggleExpand;
  final VoidCallback onTogglePin;
  final VoidCallback onEdit;
  final VoidCallback onAddBranch;
  final ValueChanged<String> onToggleBranchMode;
  final void Function(Snippet branch, List<Snippet> siblings, BranchMode mode)
  onToggleBranchPick;
  final VoidCallback onApplyBundle;

  @override
  State<_CompactSnippetItem> createState() => _CompactSnippetItemState();
}

class _CompactSnippetItemState extends State<_CompactSnippetItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final root = widget.root;
    final zh = widget.zh;

    final card = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.fromLTRB(9, 7, 8, 8),
        decoration: BoxDecoration(
          color: widget.pickedInComposer
              ? palette.accentSoft
              : (_hovered ? palette.hoverBg : palette.elevatedBg),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: widget.pickedInComposer
                ? primary
                : (_hovered
                      ? primary.withValues(alpha: 0.38)
                      : palette.hairline),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTapCard,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.drag_indicator_rounded,
                        size: 13,
                        color: palette.mutedText.withValues(alpha: 0.7),
                      ),
                      const SizedBox(width: 4),
                      if (root.pinned) ...[
                        Icon(Icons.star_rounded, size: 12, color: primary),
                        const SizedBox(width: 3),
                      ],
                      Expanded(
                        child: Text(
                          root.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (_hovered) ...[
                        GestureDetector(
                          onTap: widget.onTogglePin,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Icon(
                              root.pinned
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              size: 14,
                              color: root.pinned ? primary : palette.mutedText,
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: widget.onEdit,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Icon(
                              Icons.edit_outlined,
                              size: 13,
                              color: palette.mutedText,
                            ),
                          ),
                        ),
                      ] else
                        Text(
                          root.target == SnippetTarget.positive
                              ? ''
                              : root.target.label(zh),
                          style: TextStyle(
                            fontSize: 9.5,
                            color: palette.mutedText,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    root.content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: StudioFonts.monoStyle(
                      size: 10.5,
                      color: palette.mutedText,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            if (widget.childrenCount > 0) ...[
              const SizedBox(height: 5),
              Row(
                children: [
                  GestureDetector(
                    onTap: widget.onToggleExpand,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.inputBg,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: palette.hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.expanded
                                ? Icons.expand_less_rounded
                                : Icons.account_tree_outlined,
                            size: 12,
                            color: primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            zh
                                ? '换装分支 (${widget.childrenCount})'
                                : 'Branches (${widget.childrenCount})',
                            style: TextStyle(fontSize: 10, color: primary),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (_hovered)
                    GestureDetector(
                      onTap: widget.onAddBranch,
                      child: Text(
                        zh ? '+ 分支' : '+ Branch',
                        style: TextStyle(
                          fontSize: 10,
                          color: palette.mutedText,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (widget.expanded && widget.groups.isNotEmpty) ...[
              const SizedBox(height: 7),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: palette.inputBg,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: palette.hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final bucket in widget.groups) ...[
                      Row(
                        children: [
                          Text(
                            bucket.name,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => widget.onToggleBranchMode(bucket.name),
                            child: Text(
                              bucket.mode == BranchMode.single
                                  ? (zh ? '单选' : '1x')
                                  : (zh ? '多选' : 'N+'),
                              style: TextStyle(
                                fontSize: 9.5,
                                color: palette.mutedText,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: bucket.items.map((b) {
                          final picked = widget.pickedBranchIds.contains(b.id);
                          return GestureDetector(
                            onTap: () => widget.onToggleBranchPick(
                              b,
                              bucket.items,
                              bucket.mode,
                            ),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 110),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: picked
                                    ? palette.accentSoft
                                    : palette.elevatedBg,
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: picked ? primary : palette.hairline,
                                ),
                              ),
                              child: Text(
                                b.name,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: picked
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: picked ? primary : null,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 6),
                    ],
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.tonal(
                        onPressed: widget.onApplyBundle,
                        child: Text(
                          zh
                              ? '整组填入 (${widget.bundle.items.length})'
                              : 'Insert Bundle',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return Draggable<DraggedSnippetBundle>(
      data: widget.bundle,
      feedback: Material(
        color: Colors.transparent,
        child: Container(
          width: 210,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: palette.panelBg,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: primary, width: 1.4),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 14,
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_awesome_rounded, size: 13, color: primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.bundle.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.4, child: card),
      child: card,
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 1: INLINE AI CONVERTER RIGHT INSIDE STUDIO!
// ---------------------------------------------------------------------------

class _InlineAiView extends StatefulWidget {
  const _InlineAiView({super.key, required this.controller});
  final AppController controller;

  @override
  State<_InlineAiView> createState() => _InlineAiViewState();
}

class _InlineAiViewState extends State<_InlineAiView> {
  final TextEditingController _inputCtrl = TextEditingController();
  AiConvertMode _mode = AiConvertMode.generate;
  AiStyle _style = AiStyle.auto;
  AiSyntax _syntax = AiSyntax.naiV4;
  bool _includeNegative = true;
  bool _splitCharacters = true;
  AiConvertResult? _latest;
  String? _error;

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _convert() async {
    final zh = widget.controller.strings.zh;
    if (_mode == AiConvertMode.generate && _inputCtrl.text.trim().isEmpty) {
      setState(() => _error = zh ? '请先输入画面描述' : 'Enter a description first');
      return;
    }
    setState(() => _error = null);
    try {
      final res = await widget.controller.convertWithAi(
        input: _inputCtrl.text,
        mode: _mode,
        style: _style,
        syntax: _syntax,
        includeNegative: _includeNegative,
        splitCharacters: _splitCharacters,
      );
      if (!mounted) return;
      setState(() => _latest = res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final active = c.activeAiProfile;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (c.aiProfiles.isEmpty)
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.elevatedBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    zh
                        ? '尚未配置 AI 接口（支持 DeepSeek / OpenAI / Gemini / Claude / Grok / Ollama）'
                        : 'No AI provider configured yet',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () =>
                        c.selectDestination(AppDestination.settings),
                    child: Text(zh ? '前往设置配置 AI' : 'Configure AI'),
                  ),
                ],
              ),
            )
          else
            DropdownButtonFormField<String>(
              initialValue: active?.id,
              isExpanded: true,
              decoration: InputDecoration(labelText: zh ? 'AI 模型' : 'Provider'),
              items: c.aiProfiles
                  .map(
                    (p) => DropdownMenuItem(
                      value: p.id,
                      child: Text(
                        '${p.name} · ${p.model}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) c.selectAiProfile(v);
              },
            ),
          const SizedBox(height: 8),
          StudioSegment<AiConvertMode>(
            compact: true,
            items: AiConvertMode.values
                .map(
                  (m) =>
                      (value: m, label: zh ? m.zhLabel : m.enLabel, icon: null),
                )
                .toList(),
            selected: _mode,
            onChanged: (m) => setState(() => _mode = m),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<AiSyntax>(
            initialValue: _syntax,
            isExpanded: true,
            decoration: InputDecoration(labelText: zh ? '语法模式' : 'Syntax'),
            items: AiSyntax.values
                .map(
                  (s) => DropdownMenuItem(
                    value: s,
                    child: Text(
                      zh ? s.zhLabel : s.enLabel,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _syntax = v);
            },
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<AiStyle>(
            initialValue: _style,
            isExpanded: true,
            decoration: InputDecoration(labelText: zh ? '画风倾向' : 'Style'),
            items: AiStyle.values
                .map(
                  (s) => DropdownMenuItem(
                    value: s,
                    child: Text(zh ? s.zhLabel : s.enLabel),
                  ),
                )
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _style = v);
            },
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _MiniToggleChip(
                label: zh ? '含反向词' : 'Negative',
                active: _includeNegative,
                onTap: () =>
                    setState(() => _includeNegative = !_includeNegative),
              ),
              const SizedBox(width: 6),
              _MiniToggleChip(
                label: zh ? '拆分多角色' : 'Multi-Role',
                active: _splitCharacters,
                onTap: () =>
                    setState(() => _splitCharacters = !_splitCharacters),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _inputCtrl,
            minLines: 4,
            maxLines: 7,
            decoration: InputDecoration(
              hintText: _mode == AiConvertMode.generate
                  ? (zh
                        ? '用中文描述你想要的画面，AI 自动转成 V4.5 / V5 英文提示词...'
                        : 'Describe your scene naturally...')
                  : (zh
                        ? '输入对当前提示词的改写指令（如：改成雨夜霓虹、增加细节）...'
                        : 'Instruction to refine current prompt...'),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: c.isConvertingAi ? null : _convert,
            icon: c.isConvertingAi
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_fix_high_rounded, size: 15),
            label: Text(
              c.isConvertingAi
                  ? (zh ? '转换中...' : 'Converting...')
                  : (zh ? '生成提示词' : 'Convert'),
            ),
          ),
          if (_latest != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: palette.elevatedBg,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: palette.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_latest!.summary.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Text(
                        _latest!.summary,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  SelectableText(
                    _latest!.positive,
                    style: StudioFonts.monoStyle(size: 11),
                  ),
                  if (_latest!.roles.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      zh
                          ? '已拆分 ${_latest!.roles.length} 名角色'
                          : '${_latest!.roles.length} role(s) split',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () =>
                              c.applyAiResultToStudio(_latest!, replace: false),
                          child: Text(zh ? '追加填入' : 'Append'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FilledButton(
                          onPressed: () =>
                              c.applyAiResultToStudio(_latest!, replace: true),
                          child: Text(zh ? '覆盖填入' : 'Replace'),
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
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 2: INLINE PRESETS RIGHT INSIDE STUDIO!
// ---------------------------------------------------------------------------

class _InlinePresetsView extends StatefulWidget {
  const _InlinePresetsView({super.key, required this.controller});
  final AppController controller;

  @override
  State<_InlinePresetsView> createState() => _InlinePresetsViewState();
}

class _InlinePresetsViewState extends State<_InlinePresetsView> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _importPngPreset() async {
    final zh = widget.controller.strings.zh;
    const typeGroup = XTypeGroup(label: 'PNG', extensions: ['png']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;
    try {
      final bytes = await File(file.path).readAsBytes();
      final meta = PngMetadataParser.parse(bytes);
      final split = PromptTools.splitPromptParts(meta.prompt);
      final name = file.name.replaceAll(
        RegExp(r'\.png$', caseSensitive: false),
        '',
      );
      widget.controller.upsertPreset(
        Preset(
          id: '',
          name: name.isEmpty ? (zh ? 'PNG 预设' : 'PNG Preset') : name,
          style: split.style,
          prompt: split.prompt,
          quality: split.quality,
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
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(zh ? '已从 PNG 创建预设' : 'Preset created from PNG')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _saveCurrentPreset() async {
    final zh = widget.controller.strings.zh;
    final nameCtrl = TextEditingController(
      text: widget.controller.activePresetName.isNotEmpty
          ? widget.controller.activePresetName
          : (zh
                ? '预设 ${widget.controller.presets.length + 1}'
                : 'Preset ${widget.controller.presets.length + 1}'),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '保存当前工坊为整套预设' : 'Save Current Studio as Preset'),
        content: SizedBox(
          width: 340,
          child: TextField(
            controller: nameCtrl,
            autofocus: true,
            decoration: InputDecoration(labelText: zh ? '预设名称' : 'Name'),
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
    if (ok == true) {
      widget.controller.createPresetFromStudio(name: nameCtrl.text);
    }
    nameCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final q = _searchCtrl.text.trim().toLowerCase();

    final list =
        c.presets.where((p) {
          if (q.isEmpty) return true;
          return p.name.toLowerCase().contains(q) ||
              p.style.toLowerCase().contains(q) ||
              p.prompt.toLowerCase().contains(q);
        }).toList()..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
        });

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded, size: 15),
                    hintText: zh ? '搜索预设...' : 'Search presets...',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 5),
              StudioTopPill(
                icon: Icons.image_search_outlined,
                tooltip: zh ? '从 PNG 读图建预设' : 'From PNG',
                onTap: _importPngPreset,
              ),
              const SizedBox(width: 4),
              StudioTopPill(
                icon: Icons.bookmark_add_outlined,
                tooltip: zh ? '保存当前为预设' : 'Save Current',
                accent: true,
                onTap: _saveCurrentPreset,
              ),
            ],
          ),
        ),
        Container(height: 1, color: palette.hairline),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    zh ? '暂无预设' : 'No presets',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(9),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (ctx, idx) {
                    final p = list[idx];
                    final isActive = c.activePresetName == p.name;
                    return _CompactPresetCard(
                      preset: p,
                      active: isActive,
                      zh: zh,
                      onApplyFull: () {
                        c.applyPresetToStudio(p);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(milliseconds: 1600),
                            content: Text(
                              zh ? '已应用预设「${p.name}」' : 'Applied ${p.name}',
                            ),
                          ),
                        );
                      },
                      onApplyStyle: () {
                        c.applyPresetToStudio(
                          p,
                          applyPrompt: true,
                          applyNegative: true,
                          applyParams: false,
                          applyRoles: false,
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(milliseconds: 1600),
                            content: Text(
                              zh
                                  ? '已仅套用「${p.name}」提示词与负面词'
                                  : 'Applied prompts from ${p.name}',
                            ),
                          ),
                        );
                      },
                      onApplyParams: () {
                        c.applyPresetToStudio(
                          p,
                          applyPrompt: false,
                          applyNegative: false,
                          applyParams: true,
                          applyRoles: false,
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(milliseconds: 1600),
                            content: Text(
                              zh
                                  ? '已仅套用「${p.name}」尺寸与采样参数'
                                  : 'Applied parameters from ${p.name}',
                            ),
                          ),
                        );
                      },
                      onTogglePin: () => c.togglePresetPin(p.id),
                      onDelete: () {
                        final removed = c.deletePreset(p.id);
                        if (removed != null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                zh ? '已删除「${removed.name}」' : 'Deleted',
                              ),
                              action: SnackBarAction(
                                label: zh ? '撤销' : 'Undo',
                                onPressed: () => c.restorePreset(removed),
                              ),
                            ),
                          );
                        }
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _CompactPresetCard extends StatefulWidget {
  const _CompactPresetCard({
    required this.preset,
    required this.active,
    required this.zh,
    required this.onApplyFull,
    required this.onApplyStyle,
    required this.onApplyParams,
    required this.onTogglePin,
    required this.onDelete,
  });

  final Preset preset;
  final bool active;
  final bool zh;
  final VoidCallback onApplyFull;
  final VoidCallback onApplyStyle;
  final VoidCallback onApplyParams;
  final VoidCallback onTogglePin;
  final VoidCallback onDelete;

  @override
  State<_CompactPresetCard> createState() => _CompactPresetCardState();
}

class _CompactPresetCardState extends State<_CompactPresetCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final p = widget.preset;
    final zh = widget.zh;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onApplyFull,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.fromLTRB(9, 8, 8, 8),
          decoration: BoxDecoration(
            color: widget.active
                ? palette.accentSoft
                : (_hovered ? palette.hoverBg : palette.elevatedBg),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: widget.active
                  ? primary
                  : (_hovered
                        ? primary.withValues(alpha: 0.4)
                        : palette.hairline),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: widget.onTogglePin,
                    child: Icon(
                      p.pinned ? Icons.star_rounded : Icons.star_border_rounded,
                      size: 13.5,
                      color: p.pinned ? primary : palette.mutedText,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: zh ? '更多套用方式' : 'More actions',
                    padding: EdgeInsets.zero,
                    iconSize: 15,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 15,
                      color: palette.mutedText,
                    ),
                    onSelected: (v) {
                      if (v == 'full') widget.onApplyFull();
                      if (v == 'style') widget.onApplyStyle();
                      if (v == 'params') widget.onApplyParams();
                      if (v == 'delete') widget.onDelete();
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'full',
                        child: Text(zh ? '整套应用到工坊' : 'Apply Full Preset'),
                      ),
                      PopupMenuItem(
                        value: 'style',
                        child: Text(zh ? '仅套用提示词与负面词' : 'Prompts Only'),
                      ),
                      PopupMenuItem(
                        value: 'params',
                        child: Text(zh ? '仅套用尺寸与采样参数' : 'Parameters Only'),
                      ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(
                          zh ? '删除预设' : 'Delete',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '${p.width ?? 832}×${p.height ?? 1216} · ${p.steps ?? 28}${zh ? '步' : ' steps'}${p.roles.isNotEmpty ? ' · ${p.roles.length}${zh ? '角色' : ' roles'}' : ''}',
                style: StudioFonts.monoStyle(
                  size: 10,
                  color: palette.mutedText,
                ),
              ),
              if (p.combinedPositive.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  p.combinedPositive,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: StudioFonts.monoStyle(
                    size: 10.5,
                    color: palette.mutedText,
                    height: 1.3,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniToggleChip extends StatelessWidget {
  const _MiniToggleChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: active ? palette.accentSoft : palette.inputBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: active ? primary.withValues(alpha: 0.6) : palette.hairline,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? primary : palette.mutedText,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniCatChip extends StatelessWidget {
  const _MiniCatChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? palette.accentSoft : palette.inputBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: selected ? primary : palette.hairline),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? primary : palette.mutedText,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
