import 'dart:math';

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent, kPrimaryButton;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException;
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/ai_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/prompt_tools.dart';
import '../../core/services/snippet_tree.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/action_menu_region.dart';
import '../../shared/widgets/category_browser_dialog.dart';
import '../../shared/widgets/character_stage_2d.dart';
import '../../shared/widgets/preset_categories.dart';
import '../../shared/widgets/responsive_pair.dart';
import '../../shared/widgets/studio_controls.dart';
import '../../shared/widgets/prompt_tag_field.dart';
import 'snippet_category_picker.dart';

/// Docked Left Creation Library right inside Studio:
/// `词块` (Snippets + Parent-Branch Outfit Switcher + Drag/Click Insert)
/// `AI` (Multi-protocol Natural Language -> Prompt Converter)
/// `预设` (1-Click Full Presets + Partial Apply + PNG Preset Import)
class StudioLibraryPanel extends StatelessWidget {
  const StudioLibraryPanel({
    super.key,
    required this.controller,
    this.onNavigateToStudio,
    this.onSnippetsApplied,
  });

  final AppController controller;
  final VoidCallback? onNavigateToStudio;
  final ValueChanged<Set<SnippetTarget>>? onSnippetsApplied;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildPanel);

  Widget _buildPanel(BuildContext context, BoxConstraints constraints) {
    final zh = controller.strings.zh;
    final palette = StudioPalette.of(context);
    final activeTab = controller.libraryTabIndex;
    // Keep the first search result reachable above a tall phone keyboard.
    final compactSearch =
        DesktopPlatform.isMobile &&
        activeTab == 2 &&
        constraints.maxHeight < 220 &&
        View.of(context).viewInsets.bottom > 0;

    return Material(
      color: palette.panelBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compactSearch)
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
            child: IndexedStack(
              index: activeTab.clamp(0, 2),
              children: [
                _InlineSnippetsView(
                  key: const ValueKey('lib-snippets'),
                  controller: controller,
                  onNavigateToStudio: onNavigateToStudio,
                  onSnippetsApplied: onSnippetsApplied,
                ),
                _InlineAiView(
                  key: const ValueKey('lib-ai'),
                  controller: controller,
                  onNavigateToStudio: onNavigateToStudio,
                ),
                _InlinePresetsView(
                  key: const ValueKey('lib-presets'),
                  controller: controller,
                  inlineFilter: constraints.maxWidth >= 520,
                  onNavigateToStudio: onNavigateToStudio,
                ),
              ],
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

enum _ReorderMode { snippets, categories }

class _InlineSnippetsView extends StatefulWidget {
  const _InlineSnippetsView({
    super.key,
    required this.controller,
    this.onNavigateToStudio,
    this.onSnippetsApplied,
  });
  final AppController controller;
  final VoidCallback? onNavigateToStudio;
  final ValueChanged<Set<SnippetTarget>>? onSnippetsApplied;

  @override
  State<_InlineSnippetsView> createState() => _InlineSnippetsViewState();
}

({String shortLabel, Color color}) _snippetTargetStyle(
  SnippetTarget t,
  bool zh,
) {
  return switch (t) {
    SnippetTarget.positive => (
      shortLabel: zh ? '正向' : 'Pos',
      color: const Color(0xFF6B8BFF),
    ),
    SnippetTarget.negative => (
      shortLabel: zh ? '反向' : 'Neg',
      color: const Color(0xFFFF6B7A),
    ),
    SnippetTarget.character => (
      shortLabel: zh ? '人物' : 'Char',
      color: const Color(0xFFA78BFA),
    ),
    SnippetTarget.characterNegative => (
      shortLabel: zh ? '人反' : 'C-Neg',
      color: const Color(0xFFF5B041),
    ),
  };
}

class _InlineSnippetsViewState extends State<_InlineSnippetsView> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCat = '';
  String _selectedSubgroup = ''; // '' = all, '__ungrouped__' = ungrouped
  bool _compactView = false;
  bool _composerMode = false;
  bool _replaceMode = false;
  bool _expandCategories = false;
  bool _expandSubgroups = false;
  _ReorderMode? _reorderMode;

  static const _ungroupedSentinel = SnippetCategoryPicker.ungrouped;

  final List<String> _composerIds = [];
  final Map<String, double> _tempWeights = {};
  final Set<String> _expandedMasterIds = {};
  final Map<String, List<String>> _masterPickedBranches = {};

  @override
  void didUpdateWidget(covariant _InlineSnippetsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedCat.isEmpty) return;
    final selected = widget.controller.categories
        .where((cat) => cat.name == _selectedCat)
        .firstOrNull;
    if (selected == null) {
      _selectedCat = '';
      _selectedSubgroup = '';
    } else if (selected.subgroups.isEmpty ||
        (_selectedSubgroup != _ungroupedSentinel &&
            !selected.subgroups.any(
              (sub) => sub.trim() == _selectedSubgroup,
            ))) {
      _selectedSubgroup = '';
    }
  }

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

  void _applyItems(
    List<Snippet> items, {
    Map<String, double>? weights,
    bool toggleCharacter = false,
    bool allowToggle = false,
  }) {
    if (items.isEmpty) return;
    final c = widget.controller;
    final zh = c.strings.zh;
    final effectiveToggle = allowToggle || toggleCharacter;
    final master = items.where(c.isCharacterMaster).firstOrNull;
    final previewCharIdx = c.resolveCharacterSlotForSnippets(
      items: items,
      targetCharacterIndex: c.activeCharacterIndex,
      allowDedicatedSlot: true,
    );
    final previous = master == null
        ? null
        : c.characterMasterId(previewCharIdx);
    final singleItem = items.length == 1 ? items.first : null;
    final singleMode = singleItem != null && master == null
        ? c.effectiveSelectionModeFor(singleItem)
        : CategorySelectionMode.append;
    final wasSingleActive =
        singleItem != null &&
        singleMode != CategorySelectionMode.append &&
        c.isSnippetActiveInStudio(singleItem, characterIndex: previewCharIdx);
    final hadSameCatInSingleMode =
        singleItem != null &&
        singleMode == CategorySelectionMode.single &&
        c.snippets.any(
          (cand) =>
              cand.id != singleItem.id &&
              cand.target == singleItem.target &&
              cand.category == singleItem.category &&
              (cand.parentId ?? '').isEmpty &&
              c.isSnippetActiveInStudio(cand, characterIndex: previewCharIdx),
        );
    final hasChar = items.any(
      (s) =>
          s.target == SnippetTarget.character ||
          s.target == SnippetTarget.characterNegative,
    );
    final resolved = c.applySnippetsToStudio(
      items: items,
      weights: weights ?? const {},
      replace: _replaceMode,
      targetCharacterIndex: c.activeCharacterIndex,
      toggleCharacter: toggleCharacter,
      allowToggle: effectiveToggle,
      allowDedicatedSlot: true,
      onRejected: (reason) => showStudioFeedback(context, reason),
    );
    if (resolved < 0) return;
    widget.onSnippetsApplied?.call({
      if (master != null) master.target,
      for (final item in items) item.target,
    });
    final roleName = hasChar && resolved < c.config.characters.length
        ? (c.config.characters[resolved].name.trim().isNotEmpty
              ? c.config.characters[resolved].name.trim()
              : (zh ? '角色 #${resolved + 1}' : 'Role #${resolved + 1}'))
        : '';
    final String message;
    if (master != null) {
      final current = c.characterMasterId(resolved);
      if (current == null) {
        message = zh
            ? '$roleName 已取消「${master.name}」'
            : 'Deselected ${master.name} for $roleName';
      } else if (previous == current) {
        message = zh
            ? '$roleName 已更新「${master.name}」'
            : 'Updated ${master.name} for $roleName';
      } else {
        final hint = effectiveToggle
            ? (zh ? '，再点取消' : '. Tap again to deselect.')
            : '';
        message = zh
            ? '$roleName 已${previous == null ? '选中' : '替换为'}「${master.name}」$hint'
            : '${previous == null ? 'Selected' : 'Switched to'} ${master.name} for $roleName$hint';
      }
    } else if (singleItem != null &&
        singleMode != CategorySelectionMode.append &&
        !_replaceMode) {
      final isNowActive = c.isSnippetActiveInStudio(
        singleItem,
        characterIndex: resolved,
      );
      if (wasSingleActive && !isNowActive) {
        message = zh
            ? '${hasChar ? '$roleName ' : ''}已取消「${singleItem.name}」'
            : 'Deselected ${singleItem.name}';
      } else if (wasSingleActive && isNowActive) {
        message = zh
            ? '${hasChar ? '$roleName ' : ''}已更新「${singleItem.name}」'
            : 'Updated ${singleItem.name}';
      } else if (hadSameCatInSingleMode) {
        message = zh
            ? '${hasChar ? '$roleName ' : ''}已替换为「${singleItem.name}」'
            : 'Switched to ${singleItem.name}';
      } else {
        final hint = effectiveToggle
            ? (zh ? '，再点取消' : '. Tap again to remove.')
            : '';
        message = zh
            ? '${hasChar ? '$roleName ' : ''}已加入「${singleItem.name}」$hint'
            : 'Added ${singleItem.name}$hint';
      }
    } else {
      message = hasChar
          ? (zh
                ? '已${_replaceMode ? '覆盖' : '加入'} ${items.length} 个词块 → $roleName'
                : 'Applied ${items.length} snippet(s) → $roleName')
          : (zh
                ? '已${_replaceMode ? '覆盖' : '加入'} ${items.length} 个词块到创作台'
                : 'Applied ${items.length} snippet(s) to Studio');
    }
    showStudioFeedback(
      context,
      message,
      actionLabel: widget.onNavigateToStudio != null
          ? (zh ? '去创作台' : 'Open Studio')
          : null,
      onAction: widget.onNavigateToStudio,
    );
  }

  Future<void> _openEditor({
    Snippet? existing,
    Snippet? presetParent,
    String? presetBranchGroup,
    SnippetTarget? presetTarget,
  }) async {
    // A resize can replace the library panel while its dialog remains open.
    final c = widget.controller;
    final zh = c.strings.zh;
    final cats = c.categories;
    final tree = c.snippetTree;

    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final contentCtrl = TextEditingController(text: existing?.content ?? '');
    final subgroupCtrl = TextEditingController(
      text:
          existing?.subgroup ??
          (_selectedSubgroup.isNotEmpty &&
                  _selectedSubgroup != _ungroupedSentinel
              ? _selectedSubgroup
              : ''),
    );
    final branchGroupCtrl = TextEditingController(
      text: existing?.branchGroup ?? presetBranchGroup ?? '',
    );

    var category =
        existing?.category ??
        presetParent?.category ??
        (_selectedCat.isNotEmpty ? _selectedCat : c.defaultSnippetCategoryName);
    var target =
        existing?.target ??
        presetTarget ??
        (cats.where((c) => c.name == category).firstOrNull?.target ??
            SnippetTarget.positive);
    var parentId = existing?.parentId ?? presetParent?.id ?? '';
    var branchDefault = existing?.branchDefault ?? false;
    final masters = tree.roots.where((r) => r.id != existing?.id).toList();

    final ok = await showEditorDialog<bool>(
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
                  ResponsivePair(
                    minRowWidth: 320,
                    secondFlex: 1,
                    first: DropdownButtonFormField<String>(
                      key: ValueKey('dlg-sn-cat-$category-${cats.length}'),
                      isExpanded: true,
                      hint: Text(
                        zh ? '未分类' : 'Uncategorized',
                        overflow: TextOverflow.ellipsis,
                      ),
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
                              child: Text(
                                c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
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
                    second: DropdownButtonFormField<SnippetTarget>(
                      isExpanded: true,
                      initialValue: target,
                      decoration: InputDecoration(
                        labelText: zh ? '默认写入栏位' : 'Target Slot',
                      ),
                      items: SnippetTarget.values
                          .map(
                            (t) => DropdownMenuItem(
                              value: t,
                              child: Text(
                                t.label(zh),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setS(() => target = v);
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Builder(
                    builder: (_) {
                      final existingSubs =
                          SnippetTreeHelper.subgroupsForCategory(
                            category,
                            c.snippets,
                            cats,
                          );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: subgroupCtrl,
                            decoration: InputDecoration(
                              labelText: zh
                                  ? '二级子分组（可选，如 日系 / 厚涂 / 校服）'
                                  : 'Subgroup (optional)',
                            ),
                          ),
                          if (existingSubs.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 5,
                              runSpacing: 4,
                              children: existingSubs
                                  .map(
                                    (sub) => ActionChip(
                                      label: Text(sub),
                                      onPressed: () =>
                                          setS(() => subgroupCtrl.text = sub),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  PromptTagField(
                    app: c,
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
                  final removed = c.deleteSnippet(existing.id);
                  Navigator.pop(ctx, false);
                  if (removed != null && ctx.mounted) {
                    showDeleteUndo(
                      ctx,
                      name: removed.name,
                      zh: zh,
                      onUndo: () => c.restoreSnippet(removed),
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
      final cleanSub = subgroupCtrl.text.trim();
      if (cleanSub.isNotEmpty) {
        c.addSubgroupToCategory(category, cleanSub);
      }
      c.upsertSnippet(
        base.copyWith(
          name: nameCtrl.text.trim(),
          category: category,
          subgroup: cleanSub.isEmpty ? null : cleanSub,
          clearSubgroup: cleanSub.isEmpty,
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

  Future<void> _pickCategory({SnippetCategory? parent}) async {
    final c = widget.controller;
    final categories = c.categories;
    final roots = c.snippetTree.roots;
    final choice = await SnippetCategoryPicker.show(
      context: context,
      categories: categories,
      roots: roots,
      current: (category: _selectedCat, subgroup: _selectedSubgroup),
      zh: c.strings.zh,
      parent: parent,
    );
    if (!mounted || choice == null || widget.controller != c) return;
    // Sync may have removed a category or subgroup while the picker was open.
    if (choice.category.isNotEmpty) {
      final cat = c.categories
          .where((item) => item.name == choice.category)
          .firstOrNull;
      if (cat == null ||
          (choice.subgroup.isNotEmpty &&
              choice.subgroup != _ungroupedSentinel &&
              !cat.subgroups.contains(choice.subgroup))) {
        return;
      }
    }
    setState(() {
      _selectedCat = choice.category;
      _selectedSubgroup = choice.subgroup;
    });
  }

  Widget _subgroupPickerButton(SnippetCategory category) {
    final zh = widget.controller.strings.zh;
    final palette = StudioPalette.of(context);
    final count = category.subgroups.length;
    return Tooltip(
      message: zh
          ? '搜索「${category.name}」的全部 $count 个子组'
          : 'Search all $count subgroups in ${category.name}',
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => _pickCategory(parent: category),
        child: Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.inputBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: palette.hairline),
          ),
          child: Icon(Icons.search_rounded, size: 14, color: palette.mutedText),
        ),
      ),
    );
  }

  Future<void> _openCategoryManager() async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final catNameCtrl = TextEditingController();
    final subNameCtrl = TextEditingController();
    var newTarget = SnippetTarget.positive;
    var subParent = _selectedCat.isEmpty
        ? c.defaultSnippetCategoryName
        : _selectedCat;

    await showEditorDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final cats = c.categories;
          if (!cats.any((x) => x.name == subParent) && cats.isNotEmpty) {
            subParent = cats.first.name;
          }
          return AlertDialog(
            insetPadding: MediaQuery.sizeOf(ctx).width < 420
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 24)
                : null,
            title: Text(zh ? '管理词块分类与子分组' : 'Manage Categories & Subgroups'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      zh ? '新建一级分类' : 'New Category',
                      style: Theme.of(ctx).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    ResponsivePair(
                      minRowWidth: 330,
                      spacing: 6,
                      first: TextField(
                        controller: catNameCtrl,
                        decoration: InputDecoration(
                          hintText: zh ? '例如：服装 / 画师 / OC' : 'Category name',
                        ),
                      ),
                      second: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: 118,
                            child: DropdownButtonFormField<SnippetTarget>(
                              initialValue: newTarget,
                              isExpanded: true,
                              items: SnippetTarget.values
                                  .map(
                                    (t) => DropdownMenuItem(
                                      value: t,
                                      child: Text(
                                        t.label(zh),
                                        style: const TextStyle(fontSize: 11.5),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setS(() => newTarget = v);
                              },
                            ),
                          ),
                          FilledButton(
                            onPressed: () {
                              final name = catNameCtrl.text.trim();
                              if (name.isEmpty) return;
                              c.addCategory(
                                SnippetCategory(name: name, target: newTarget),
                              );
                              catNameCtrl.clear();
                              setS(() {});
                            },
                            child: Text(zh ? '添加' : 'Add'),
                          ),
                        ],
                      ),
                    ),
                    if (cats.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        zh ? '为分类添加二级子分组' : 'Add Subgroup',
                        style: Theme.of(ctx).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      ResponsivePair(
                        minRowWidth: 330,
                        spacing: 6,
                        firstFlex: 0,
                        secondFlex: 1,
                        first: SizedBox(
                          width: 130,
                          child: DropdownButtonFormField<String>(
                            key: ValueKey(
                              'cat-mgr-subparent-$subParent-${cats.length}',
                            ),
                            initialValue: subParent,
                            isExpanded: true,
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
                              if (v != null) setS(() => subParent = v);
                            },
                          ),
                        ),
                        second: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: subNameCtrl,
                                decoration: InputDecoration(
                                  hintText: zh
                                      ? '子分组名称...'
                                      : 'Subgroup name...',
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            OutlinedButton(
                              onPressed: () {
                                final sub = subNameCtrl.text.trim();
                                if (sub.isEmpty || subParent.isEmpty) return;
                                c.addSubgroupToCategory(subParent, sub);
                                subNameCtrl.clear();
                                setS(() {});
                              },
                              child: Text(zh ? '新增' : 'Add'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            zh
                                ? '现有分类 (${cats.length})'
                                : 'Categories (${cats.length})',
                            style: Theme.of(ctx).textTheme.labelLarge,
                          ),
                          Text(
                            zh ? '拖拽手柄或点 ↑↓ 自定义排序' : 'Drag or tap ↑↓ to sort',
                            style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                              color: StudioPalette.of(ctx).mutedText,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 240),
                        child: _CategoryOrderList(
                          categories: cats,
                          isFixed: c.isFixedCharacterCategory,
                          zh: zh,
                          onReorder: (from, to) {
                            c.reorderCategories(from, to);
                            setS(() {});
                          },
                          onToggleCharacter: (cat) {
                            c.setCategorySingleCharacter(
                              cat.name,
                              !cat.singleCharacter,
                            );
                            setS(() {});
                          },
                          onToggleDedicatedSlot: (cat) {
                            c.setCategoryDedicatedCharacterSlot(
                              cat.name,
                              !cat.dedicatedCharacterSlot,
                            );
                            setS(() {});
                          },
                          onChangeSelectionMode: (cat, mode) {
                            c.setCategorySelectionMode(cat.name, mode);
                            setS(() {});
                          },
                          onDelete: (cat) async {
                            final confirmed = await confirmCategoryRemoval(
                              ctx,
                              name: cat.name,
                              count: c.snippets
                                  .where((s) => s.category == cat.name)
                                  .length,
                              zh: zh,
                            );
                            if (!ctx.mounted || !confirmed) return;
                            c.deleteCategory(cat.name);
                            if (mounted && _selectedCat == cat.name) {
                              setState(() {
                                _selectedCat = '';
                                _selectedSubgroup = '';
                              });
                            }
                            setS(() {});
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(zh ? '完成' : 'Done'),
              ),
            ],
          );
        },
      ),
    );
    catNameCtrl.dispose();
    subNameCtrl.dispose();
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
    for (final root in tree.roots) {
      catCounts[root.category] = (catCounts[root.category] ?? 0) + 1;
    }

    final selectedCategory = cats
        .where((cat) => cat.name == _selectedCat)
        .firstOrNull;
    final activeSubgroups = selectedCategory?.subgroups ?? const <String>[];

    final visibleRoots = tree.roots.where((root) {
      if (_selectedCat.isNotEmpty && root.category != _selectedCat) {
        return false;
      }
      if (_selectedCat.isNotEmpty && _selectedSubgroup.isNotEmpty) {
        if (_selectedSubgroup == _ungroupedSentinel) {
          if ((root.subgroup ?? '').isNotEmpty) return false;
        } else if (root.subgroup != _selectedSubgroup) {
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
      final children = tree.childrenByParent[root.id] ?? const [];
      return children.any(
        (ch) =>
            ch.name.toLowerCase().contains(q) ||
            ch.content.toLowerCase().contains(q) ||
            (ch.branchGroup?.toLowerCase().contains(q) ?? false),
      );
    }).toList()..sort(Snippet.compareCustomOrder);

    final byId = tree.byId;
    final activeMasterId = c.characterMasterId(c.activeCharacterIndex);
    final masterSlots = c.characterMasterSlotsById;
    final activePosIds = c.activePositiveSnippetIds;
    final activeCharIds = c.activeCharacterSnippetIds(c.activeCharacterIndex);
    final pickedComposer = _composerIds
        .map((id) => byId[id])
        .whereType<Snippet>()
        .toList();

    final showRoleStrip =
        !c.config.model.isV4Family ||
        c.config.characters.isNotEmpty ||
        selectedCategory?.target == SnippetTarget.character;
    final filterActive = _selectedCat.isNotEmpty;
    final filterLabel = () {
      if (_selectedCat.isEmpty) {
        return zh ? '全部分类 (${cats.length})' : 'All categories (${cats.length})';
      }
      if (_selectedSubgroup == _ungroupedSentinel) {
        return '$_selectedCat / ${zh ? '未分组' : 'Ungrouped'}';
      }
      if (_selectedSubgroup.isNotEmpty) {
        return '$_selectedCat / $_selectedSubgroup';
      }
      return _selectedCat;
    }();
    final filterCount = _selectedCat.isEmpty
        ? tree.roots.length
        : visibleRoots.length;

    void pickRandomVisible() {
      if (visibleRoots.isEmpty) return;
      final picked = visibleRoots[Random().nextInt(visibleRoots.length)];
      final groups = tree.groupsByParent[picked.id] ?? const [];
      final children = tree.childrenByParent[picked.id] ?? const [];
      final pickedBranches = groups.isNotEmpty
          ? _pickedBranchesFor(picked, groups)
          : const <String>[];
      final byChildId = {for (final ch in children) ch.id: ch};
      _applyItems([
        picked,
        ...pickedBranches.map((id) => byChildId[id]).whereType<Snippet>(),
      ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Compact search + add row
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded, size: 15),
                    hintText: zh ? '搜索词块 / 分类 / 分支...' : 'Search snippets...',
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
              const SizedBox(width: 4),
              StudioTopPill(
                icon: Icons.open_in_new_rounded,
                tooltip: zh ? '打开全屏词块管理页' : 'Open Library Manager',
                onTap: () => c.openLibraryManager(tab: 0),
              ),
              const SizedBox(width: 3),
              StudioTopPill(
                icon: Icons.add_rounded,
                tooltip: zh ? '快速新建词块' : 'New Snippet',
                accent: true,
                onTap: () => _openEditor(),
              ),
            ],
          ),
        ),
        // Mode & utilities strip
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MiniToggleChip(
                        label: _composerMode
                            ? (zh ? '多选拼装' : 'Compose')
                            : (zh ? '单击直插' : '1-Click'),
                        active: _composerMode,
                        onTap: () =>
                            setState(() => _composerMode = !_composerMode),
                      ),
                      const SizedBox(width: 4),
                      _MiniToggleChip(
                        label: _replaceMode
                            ? (zh ? '覆盖' : 'Replace')
                            : (zh ? '追加' : 'Append'),
                        active: _replaceMode,
                        onTap: () =>
                            setState(() => _replaceMode = !_replaceMode),
                      ),
                      const SizedBox(width: 4),
                      _MiniToggleChip(
                        label: _reorderMode != null
                            ? (zh ? '完成排序' : 'Done')
                            : (zh ? '排序' : 'Sort'),
                        active: _reorderMode != null,
                        onTap: () => setState(
                          () => _reorderMode = _reorderMode == null
                              ? _ReorderMode.snippets
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              StudioTopPill(
                icon: Icons.casino_outlined,
                tooltip: zh ? '从当前筛选随机抽选' : 'Random Pick',
                onTap: pickRandomVisible,
              ),
              StudioTopPill(
                icon: _compactView
                    ? Icons.view_agenda_outlined
                    : Icons.view_list_rounded,
                tooltip: _compactView
                    ? (zh ? '切换卡片视图' : 'Card View')
                    : (zh ? '切换紧凑列表' : 'Compact View'),
                active: _compactView,
                onTap: () => setState(() => _compactView = !_compactView),
              ),
            ],
          ),
        ),
        // Slim single-line target character strip (hidden until relevant).
        if (showRoleStrip)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              decoration: BoxDecoration(
                color: palette.elevatedBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.hairline),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.person_pin_circle_outlined,
                    size: 13,
                    color:
                        CharacterStage2D.tokenColors[c.activeCharacterIndex %
                            CharacterStage2D.tokenColors.length],
                  ),
                  const SizedBox(width: 5),
                  if (!c.config.model.isV4Family)
                    Expanded(
                      child: Text(
                        zh
                            ? '独立角色需要 V4 或更高版本'
                            : 'Character prompts require V4 or later',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: palette.mutedText,
                        ),
                      ),
                    )
                  else if (c.config.characters.isEmpty)
                    Expanded(
                      child: Text(
                        zh
                            ? '点击人物词自动建角色 #1'
                            : 'Tap character snippet → Role #1',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: palette.mutedText,
                        ),
                      ),
                    )
                  else
                    Expanded(
                      child: SizedBox(
                        height: 24,
                        child: ListView.separated(
                          primary: false,
                          scrollDirection: Axis.horizontal,
                          itemCount: c.config.characters.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 4),
                          itemBuilder: (ctx, i) {
                            final role = c.config.characters[i];
                            final active = i == c.activeCharacterIndex;
                            final color =
                                CharacterStage2D.tokenColors[i %
                                    CharacterStage2D.tokenColors.length];
                            final shortName =
                                role.name.trim().isEmpty ||
                                    role.name.trim() == '角色 #${i + 1}' ||
                                    role.name.trim() == 'Role #${i + 1}'
                                ? '#${i + 1}'
                                : '#${i + 1} ${role.name.trim()}';
                            return MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => c.selectActiveCharacter(i),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: active
                                        ? color.withValues(alpha: 0.22)
                                        : palette.inputBg,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: active ? color : palette.hairline,
                                      width: active ? 1.4 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: color,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 92,
                                        ),
                                        child: Text(
                                          shortName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: active
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: active
                                                ? Theme.of(context)
                                                      .colorScheme
                                                      .onSurface
                                                : palette.mutedText,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  if (c.config.model.isV4Family &&
                      c.config.characters.length <
                          c.config.model.maxCharacters) ...[
                    const SizedBox(width: 5),
                    Tooltip(
                      message: zh ? '新增角色' : 'Add role',
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: c.addCharacter,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: palette.accentSoft,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              zh ? '+ 角色' : '+ Role',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        const SizedBox(height: 6),
        // Unified category directory trigger (matches PresetCategoryFilter).
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: zh ? '按分类快速筛选' : 'Filter by category',
                      child: Material(
                        color: filterActive
                            ? palette.accentSoft
                            : palette.inputBg,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          hoverColor: palette.hoverBg,
                          splashFactory: NoSplash.splashFactory,
                          onTap: _pickCategory,
                          child: Container(
                            height: DesktopPlatform.isMobile ? 40 : 32,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: filterActive
                                    ? primary.withValues(alpha: 0.43)
                                    : palette.hairline,
                              ),
                            ),
                            child: Row(
                              children: [
                                Builder(
                                  builder: (_) {
                                    final modeVis = selectedCategory == null
                                        ? null
                                        : categoryModeBadge(
                                            selectedCategory,
                                            zh,
                                          );
                                    return Icon(
                                      filterActive
                                          ? (modeVis?.icon ??
                                                Icons.folder_open_outlined)
                                          : Icons.folder_copy_outlined,
                                      size: 15,
                                      color: filterActive
                                          ? (selectedCategory != null
                                                ? snippetTargetColor(
                                                    selectedCategory.target,
                                                  )
                                                : primary)
                                          : palette.mutedText,
                                    );
                                  },
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    filterLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: filterActive ? primary : null,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '$filterCount',
                                  style: StudioFonts.monoStyle(
                                    size: 11,
                                    color: filterActive
                                        ? primary
                                        : palette.mutedText,
                                  ),
                                ),
                                if (filterActive) ...[
                                  const SizedBox(width: 4),
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => setState(() {
                                      _selectedCat = '';
                                      _selectedSubgroup = '';
                                    }),
                                    child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 14,
                                        color: primary,
                                      ),
                                    ),
                                  ),
                                ] else ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.expand_more_rounded,
                                    size: 17,
                                    color: palette.mutedText,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  StudioTopPill(
                    icon: Icons.create_new_folder_outlined,
                    tooltip: zh ? '管理分类与子分组' : 'Manage Categories',
                    onTap: _openCategoryManager,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (_expandCategories)
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: palette.inputBg,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 140),
                        child: SingleChildScrollView(
                          primary: false,
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              _MiniCatChip(
                                label: zh ? '全部' : 'All',
                                count: tree.roots.length,
                                selected: _selectedCat.isEmpty,
                                onTap: () => setState(() {
                                  _selectedCat = '';
                                  _selectedSubgroup = '';
                                  _expandSubgroups = false;
                                  _expandCategories = false;
                                }),
                              ),
                              for (final cat in cats)
                                Builder(
                                  builder: (_) {
                                    final modeVis = categoryModeBadge(cat, zh);
                                    return _MiniCatChip(
                                      label: cat.name,
                                      count: catCounts[cat.name] ?? 0,
                                      dotColor: _snippetTargetStyle(
                                        cat.target,
                                        zh,
                                      ).color,
                                      modeIcon: modeVis.icon,
                                      modeColor: modeVis.color,
                                      tooltip:
                                          '${cat.name}（${cat.target.label(zh)}）· ${modeVis.tooltip}',
                                      pinned: c.isFixedCharacterCategory(
                                        cat.name,
                                      ),
                                      selected: _selectedCat == cat.name,
                                      onTap: () => setState(() {
                                        _selectedCat = cat.name;
                                        _selectedSubgroup = '';
                                        _expandSubgroups = false;
                                        _expandCategories = false;
                                      }),
                                    );
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          key: const ValueKey('collapse-categories-inline'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () =>
                              setState(() => _expandCategories = false),
                          icon: const Icon(Icons.expand_less_rounded, size: 15),
                          label: Text(
                            zh ? '收起分类' : 'Collapse',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: _HorizontalScrollStrip(
                        height: 26,
                        children: [
                          _MiniCatChip(
                            label: zh ? '全部' : 'All',
                            count: tree.roots.length,
                            selected: _selectedCat.isEmpty,
                            onTap: () => setState(() {
                              _selectedCat = '';
                              _selectedSubgroup = '';
                              _expandSubgroups = false;
                            }),
                          ),
                          for (final cat in cats) ...[
                            const SizedBox(width: 4),
                            Builder(
                              builder: (_) {
                                final modeVis = categoryModeBadge(cat, zh);
                                return _MiniCatChip(
                                  label: cat.name,
                                  count: catCounts[cat.name] ?? 0,
                                  dotColor: _snippetTargetStyle(
                                    cat.target,
                                    zh,
                                  ).color,
                                  modeIcon: modeVis.icon,
                                  modeColor: modeVis.color,
                                  tooltip:
                                      '${cat.name}（${cat.target.label(zh)}）· ${modeVis.tooltip}',
                                  pinned: c.isFixedCharacterCategory(cat.name),
                                  selected: _selectedCat == cat.name,
                                  onTap: () => setState(() {
                                    _selectedCat = cat.name;
                                    _selectedSubgroup = '';
                                    _expandSubgroups = false;
                                  }),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (cats.length > 4) ...[
                      const SizedBox(width: 3),
                      Tooltip(
                        message: DesktopPlatform.isMobile
                            ? (zh
                                  ? '展开全部分类 (${cats.length})'
                                  : 'Expand all categories (${cats.length})')
                            : (zh
                                  ? '打开二级分类菜单 (${cats.length})'
                                  : 'Open 2-pane category menu (${cats.length})'),
                        child: InkWell(
                          key: const ValueKey('expand-categories-inline'),
                          borderRadius: BorderRadius.circular(6),
                          onTap: () {
                            if (DesktopPlatform.isMobile) {
                              setState(() => _expandCategories = true);
                            } else {
                              _pickCategory();
                            }
                          },
                          child: Container(
                            height: 24,
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            decoration: BoxDecoration(
                              color: palette.inputBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: palette.hairline),
                            ),
                            child: Icon(
                              DesktopPlatform.isMobile
                                  ? Icons.expand_more_rounded
                                  : Icons.view_sidebar_outlined,
                              size: 14,
                              color: palette.mutedText,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              if (selectedCategory != null && activeSubgroups.isNotEmpty) ...[
                const SizedBox(height: 5),
                if (_expandSubgroups)
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: palette.inputBg,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: palette.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 150),
                          child: SingleChildScrollView(
                            primary: false,
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                _MiniCatChip(
                                  label: zh ? '全部子组' : 'All Sub',
                                  selected: _selectedSubgroup.isEmpty,
                                  onTap: () => setState(() {
                                    _selectedSubgroup = '';
                                    _expandSubgroups = false;
                                  }),
                                ),
                                for (final sub in activeSubgroups)
                                  _MiniCatChip(
                                    label: sub,
                                    selected: _selectedSubgroup == sub,
                                    onTap: () => setState(() {
                                      _selectedSubgroup = sub;
                                      _expandSubgroups = false;
                                    }),
                                  ),
                                _MiniCatChip(
                                  label: zh ? '未分组' : 'Other',
                                  selected:
                                      _selectedSubgroup == _ungroupedSentinel,
                                  onTap: () => setState(() {
                                    _selectedSubgroup = _ungroupedSentinel;
                                    _expandSubgroups = false;
                                  }),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (activeSubgroups.length > 4) ...[
                              _subgroupPickerButton(selectedCategory),
                              const SizedBox(width: 6),
                            ],
                            TextButton.icon(
                              key: const ValueKey('collapse-subgroups-inline'),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () =>
                                  setState(() => _expandSubgroups = false),
                              icon: const Icon(
                                Icons.expand_less_rounded,
                                size: 15,
                              ),
                              label: Text(
                                zh ? '收起' : 'Fold',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _HorizontalScrollStrip(
                          height: 24,
                          children: [
                            _MiniCatChip(
                              label: zh ? '全部子组' : 'All Sub',
                              selected: _selectedSubgroup.isEmpty,
                              onTap: () =>
                                  setState(() => _selectedSubgroup = ''),
                            ),
                            for (final sub in activeSubgroups) ...[
                              const SizedBox(width: 4),
                              _MiniCatChip(
                                label: sub,
                                selected: _selectedSubgroup == sub,
                                onTap: () =>
                                    setState(() => _selectedSubgroup = sub),
                              ),
                            ],
                            const SizedBox(width: 4),
                            _MiniCatChip(
                              label: zh ? '未分组' : 'Other',
                              selected: _selectedSubgroup == _ungroupedSentinel,
                              onTap: () => setState(
                                () => _selectedSubgroup = _ungroupedSentinel,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (activeSubgroups.length > 4) ...[
                        if (DesktopPlatform.isMobile) ...[
                          const SizedBox(width: 3),
                          Tooltip(
                            message: zh
                                ? '展开全部子组 (${activeSubgroups.length})'
                                : 'Expand all subgroups (${activeSubgroups.length})',
                            child: InkWell(
                              key: const ValueKey('expand-subgroups-inline'),
                              borderRadius: BorderRadius.circular(6),
                              onTap: () =>
                                  setState(() => _expandSubgroups = true),
                              child: Container(
                                height: 24,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.inputBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: palette.hairline),
                                ),
                                child: Icon(
                                  Icons.expand_more_rounded,
                                  size: 15,
                                  color: palette.mutedText,
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 3),
                        _subgroupPickerButton(selectedCategory),
                      ],
                    ],
                  ),
              ],
              if (selectedCategory != null && _reorderMode == null) ...[
                const SizedBox(height: 5),
                Row(
                  children: [
                    Flexible(
                      child: Tooltip(
                        message: selectedCategory.singleCharacter
                            ? (selectedCategory.dedicatedCharacterSlot
                                  ? (zh
                                        ? '独立角色槽位：自动写入/新建专属角色卡，避免覆写当前主角'
                                        : 'Dedicated slot: routes to its own role card without overwriting the active lead')
                                  : (zh
                                        ? '每张角色卡只保留一个人物，再点取消'
                                        : 'One character per slot; tap again to deselect'))
                            : selectedCategory.selectionMode.description(zh),
                        child: PopupMenuButton<String>(
                          key: const ValueKey('studio-category-mode-switcher'),
                          tooltip: '',
                          padding: EdgeInsets.zero,
                          onSelected: (v) {
                            if (v == 'dedicatedSlot') {
                              c.setCategoryDedicatedCharacterSlot(
                                selectedCategory.name,
                                !selectedCategory.dedicatedCharacterSlot,
                              );
                            } else if (v == 'singleCharacter') {
                              c.setCategorySingleCharacter(
                                selectedCategory.name,
                                !selectedCategory.singleCharacter,
                              );
                            } else if (v.startsWith('mode:')) {
                              final parsed = CategorySelectionMode.tryParse(
                                v.substring(5),
                              );
                              if (parsed != null) {
                                c.setCategorySelectionMode(
                                  selectedCategory.name,
                                  parsed,
                                );
                              }
                            }
                          },
                          itemBuilder: (_) => [
                            if (selectedCategory.target ==
                                    SnippetTarget.character ||
                                selectedCategory.singleCharacter)
                              CheckedPopupMenuItem<String>(
                                value: 'singleCharacter',
                                checked: selectedCategory.singleCharacter,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      zh ? '角色单选' : 'One character per slot',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      zh
                                          ? '每张角色卡只留 1 人，切换自动替换'
                                          : 'Keep 1 character per role card',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: palette.mutedText,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (selectedCategory.singleCharacter)
                              CheckedPopupMenuItem<String>(
                                value: 'dedicatedSlot',
                                checked:
                                    selectedCategory.dedicatedCharacterSlot,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      zh ? '独立角色框' : 'Dedicated character slot',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      zh ? '自动新建或复用专属角色卡，不覆盖主角' : 'Routes to its own card, keeps lead safe',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: palette.mutedText,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (!selectedCategory.singleCharacter) ...[
                              for (final mode in CategorySelectionMode.values)
                                CheckedPopupMenuItem<String>(
                                  value: 'mode:${mode.name}',
                                  checked:
                                      selectedCategory.selectionMode == mode,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        mode.label(zh),
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        mode.description(zh),
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: palette.mutedText,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ],
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: snippetTargetColor(selectedCategory.target)
                                  .withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: snippetTargetColor(
                                  selectedCategory.target,
                                ).withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  selectedCategory.dedicatedCharacterSlot
                                      ? Icons.group_add_rounded
                                      : selectedCategory.singleCharacter
                                      ? Icons.person_rounded
                                      : switch (selectedCategory
                                            .selectionMode) {
                                          CategorySelectionMode.single =>
                                            Icons.radio_button_checked_rounded,
                                          CategorySelectionMode.toggle =>
                                            Icons.toggle_on_rounded,
                                          CategorySelectionMode.append =>
                                            Icons.playlist_add_rounded,
                                        },
                                  size: 13,
                                  color: snippetTargetColor(
                                    selectedCategory.target,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    '${selectedCategory.target.label(zh)} · ${selectedCategory.singleCharacter ? (selectedCategory.dedicatedCharacterSlot ? (zh ? '独立角色框' : 'Own role slot') : (zh ? '角色单选' : '1 per slot')) : switch (selectedCategory.selectionMode) {
                                            CategorySelectionMode.single => zh ? '单选（切换自动替换）' : 'Single (auto-replace)',
                                            CategorySelectionMode.toggle => zh ? '多选（再点取消）' : 'Multi (tap to toggle)',
                                            CategorySelectionMode.append => zh ? '自由追加' : 'Append',
                                          }}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: snippetTargetColor(
                                        selectedCategory.target,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.arrow_drop_down_rounded,
                                  size: 14,
                                  color: snippetTargetColor(
                                    selectedCategory.target,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 7),
        Container(height: 1, color: palette.hairline),
        if (_reorderMode != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: palette.accentSoft,
            child: Wrap(
              spacing: 5,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _MiniToggleChip(
                  label: zh ? '词块排序' : 'Snippets',
                  active: _reorderMode == _ReorderMode.snippets,
                  onTap: () =>
                      setState(() => _reorderMode = _ReorderMode.snippets),
                ),
                _MiniToggleChip(
                  label: zh ? '分类排序' : 'Categories',
                  active: _reorderMode == _ReorderMode.categories,
                  onTap: () =>
                      setState(() => _reorderMode = _ReorderMode.categories),
                ),
                Text(
                  zh ? '拖拽或点 ↑↓，自动保存' : 'Drag or tap ↑↓ · Auto-save',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: primary,
                  ),
                ),
              ],
            ),
          ),
        // Snippets list (click OR drag straight into Prompt/Character dock,
        // or drag-reorder when Sort mode is active!)
        Expanded(
          child: _reorderMode == _ReorderMode.categories
              ? _CategoryOrderList(
                  categories: cats,
                  isFixed: c.isFixedCharacterCategory,
                  zh: zh,
                  onReorder: c.reorderCategories,
                )
              : visibleRoots.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      zh ? '暂无词块，点右上角 + 新建' : 'No snippets yet',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                )
              : _reorderMode == _ReorderMode.snippets
              ? ReorderableListView.builder(
                  padding: const EdgeInsets.all(9),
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
                    final meta = _snippetTargetStyle(root.target, zh);
                    final ids = visibleRoots.map((e) => e.id).toList();
                    return Padding(
                      key: ValueKey('sort-${root.id}'),
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: palette.elevatedBg,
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
                                  padding: const EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.drag_indicator_rounded,
                                    size: 16,
                                    color: palette.mutedText,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: meta.color,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    root.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    root.content,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: StudioFonts.monoStyle(
                                      size: 10.5,
                                      color: palette.mutedText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.arrow_upward_rounded,
                                size: 14,
                              ),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 24,
                                minHeight: 24,
                              ),
                              tooltip: zh ? '上移' : 'Move Up',
                              onPressed: idx == 0
                                  ? null
                                  : () => c.reorderSnippets(ids, idx, idx - 1),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.arrow_downward_rounded,
                                size: 14,
                              ),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 24,
                                minHeight: 24,
                              ),
                              tooltip: zh ? '下移' : 'Move Down',
                              onPressed: idx == visibleRoots.length - 1
                                  ? null
                                  : () => c.reorderSnippets(ids, idx, idx + 1),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(9),
                  itemCount: visibleRoots.length,
                  findItemIndexCallback: listIndexById(
                    visibleRoots.map((root) => root.id),
                  ),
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
                    final isCharacterMaster = c.isCharacterMaster(root);
                    final isDedicatedSlot = c.isDedicatedCharacterSlot(root);
                    final dedicatedSlotIndex = isDedicatedSlot
                        ? masterSlots[root.id]
                        : null;
                    final catMode = c.categoryForSnippet(root).selectionMode;
                    final isActive = _composerMode
                        ? isPickedInComposer
                        : isCharacterMaster
                        ? (isDedicatedSlot
                              ? dedicatedSlotIndex != null
                              : activeMasterId == root.id)
                        : (catMode != CategorySelectionMode.append &&
                              switch (root.target) {
                                SnippetTarget.positive => activePosIds.contains(
                                  root.id,
                                ),
                                SnippetTarget.character =>
                                  activeCharIds.contains(root.id),
                                SnippetTarget.negative =>
                                  c.isSnippetActiveInStudio(root),
                                SnippetTarget.characterNegative =>
                                  c.isSnippetActiveInStudio(root),
                              });
                    final isTouchOrCompact =
                        DesktopPlatform.isMobile ||
                        MediaQuery.sizeOf(context).width < 920;

                    return _CompactSnippetItem(
                      key: ValueKey(root.id),
                      root: root,
                      childrenCount: children.length,
                      groups: groups,
                      pickedBranchIds: pickedBranches,
                      expanded: expanded,
                      compact: _compactView,
                      isCharacterMaster: isCharacterMaster,
                      isDedicatedSlot: isDedicatedSlot,
                      dedicatedSlotIndex: dedicatedSlotIndex,
                      selectionMode: catMode,
                      selected: isActive,
                      enableDrag: !isTouchOrCompact,
                      showInlineMenu: isTouchOrCompact,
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
                              if (isCharacterMaster) {
                                _composerIds.removeWhere((id) {
                                  final item = byId[id];
                                  return item != null &&
                                      c.isCharacterMaster(item);
                                });
                              } else if (catMode ==
                                  CategorySelectionMode.single) {
                                _composerIds.removeWhere((id) {
                                  final item = byId[id];
                                  return item != null &&
                                      !c.isCharacterMaster(item) &&
                                      item.target == root.target &&
                                      item.category == root.category;
                                });
                              }
                              _composerIds.add(root.id);
                            }
                          });
                        } else {
                          _applyItems(
                            activeBundleItems,
                            toggleCharacter: isCharacterMaster,
                            allowToggle:
                                isCharacterMaster ||
                                catMode != CategorySelectionMode.append,
                          );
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
                      onTogglePin: () {
                        c.toggleSnippetPin(root.id);
                        showStudioFeedback(
                          context,
                          root.pinned
                              ? (zh ? '已取消星标' : 'Unstarred')
                              : (zh
                                    ? '已星标置顶「${root.name}」'
                                    : 'Starred "${root.name}"'),
                        );
                      },
                      onEdit: () => _openEditor(existing: root),
                      onDuplicate: () {
                        final dup = c.duplicateSnippet(root.id);
                        if (dup != null) {
                          showStudioFeedback(
                            context,
                            zh
                                ? '已复制词块「${dup.name}」'
                                : 'Duplicated "${dup.name}"',
                          );
                        }
                      },
                      onDelete: () {
                        final removed = c.deleteSnippet(root.id);
                        if (removed != null) {
                          showDeleteUndo(
                            context,
                            name: removed.name,
                            zh: zh,
                            onUndo: () => c.restoreSnippet(removed),
                          );
                        }
                      },
                      onAddBranch: () => _openEditor(
                        presetParent: root,
                        presetBranchGroup: zh ? '服装' : 'Outfit',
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
                          Flexible(
                            child: Text(
                              s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 10.5),
                            ),
                          ),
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
    super.key,
    required this.root,
    required this.childrenCount,
    required this.groups,
    required this.pickedBranchIds,
    required this.expanded,
    required this.compact,
    required this.isCharacterMaster,
    this.isDedicatedSlot = false,
    this.dedicatedSlotIndex,
    this.selectionMode = CategorySelectionMode.append,
    required this.selected,
    required this.enableDrag,
    required this.showInlineMenu,
    required this.bundle,
    required this.zh,
    required this.onTapCard,
    required this.onToggleExpand,
    required this.onTogglePin,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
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
  final bool compact;
  final bool isCharacterMaster;
  final bool isDedicatedSlot;
  final int? dedicatedSlotIndex;
  final CategorySelectionMode selectionMode;
  final bool selected;
  final bool enableDrag;
  final bool showInlineMenu;
  final DraggedSnippetBundle bundle;
  final bool zh;
  final VoidCallback onTapCard;
  final VoidCallback onToggleExpand;
  final VoidCallback onTogglePin;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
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

  void _onAction(String action) {
    if (action == 'insert') widget.onApplyBundle();
    if (action == 'pin') widget.onTogglePin();
    if (action == 'edit') widget.onEdit();
    if (action == 'branch') widget.onAddBranch();
    if (action == 'dup') widget.onDuplicate();
    if (action == 'delete') widget.onDelete();
  }

  Future<void> _openMobileActionsSheet(BuildContext context) async {
    final zh = widget.zh;
    final root = widget.root;
    final action = await showModalBottomSheet<String>(
      isScrollControlled: true,
      context: context,
      backgroundColor: StudioPalette.of(context).panelBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                root.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                root.content,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: StudioFonts.monoStyle(size: 11),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.add_circle_outline_rounded),
              title: Text(zh ? '插入到创作台' : 'Insert to Studio'),
              onTap: () => Navigator.pop(ctx, 'insert'),
            ),
            ListTile(
              leading: Icon(
                root.pinned ? Icons.star_rounded : Icons.star_border_rounded,
              ),
              title: Text(
                root.pinned
                    ? (zh ? '取消星标置顶' : 'Unstar')
                    : (zh ? '星标置顶' : 'Star & Pin'),
              ),
              onTap: () => Navigator.pop(ctx, 'pin'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(zh ? '编辑词块' : 'Edit Snippet'),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(zh ? '添加换装 / 配饰分支' : 'Add Branch'),
              onTap: () => Navigator.pop(ctx, 'branch'),
            ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: Text(zh ? '复制一份词块' : 'Duplicate'),
              onTap: () => Navigator.pop(ctx, 'dup'),
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline_rounded,
                color: Theme.of(ctx).colorScheme.error,
              ),
              title: Text(
                zh ? '删除词块' : 'Delete Snippet',
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (mounted && action != null) _onAction(action);
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final root = widget.root;
    final zh = widget.zh;
    final targetMeta = _snippetTargetStyle(root.target, zh);
    final isSelectedMaster = widget.isCharacterMaster && widget.selected;
    final isSelectedRegular = !widget.isCharacterMaster && widget.selected;
    final targetLabel = isSelectedMaster
        ? (widget.isDedicatedSlot && widget.dedicatedSlotIndex != null
              ? (zh
                    ? '已选 #${widget.dedicatedSlotIndex! + 1}'
                    : 'Slot #${widget.dedicatedSlotIndex! + 1}')
              : (zh ? '已选角色' : 'Selected'))
        : isSelectedRegular
        ? (zh ? '已选' : 'Active')
        : targetMeta.shortLabel;
    final pillColor = isSelectedRegular ? primary : targetMeta.color;
    final pillHint = widget.isCharacterMaster
        ? (widget.isDedicatedSlot
              ? (zh
                    ? '独立角色槽位：自动进专属角色卡，不覆写当前主角；再点取消。'
                    : 'Dedicated character slot: routes to its own role card; tap again to deselect.')
              : (widget.childrenCount > 0
                    ? (zh
                          ? '每张角色卡只选一人，再点取消。换装请点「整组填入」。'
                          : 'One character per slot. Tap again to deselect. Use Insert Bundle to update outfits.')
                    : (zh
                          ? '每张角色卡只选一人，再点已选角色可取消。'
                          : 'One character per slot. Tap the selected character again to deselect.')))
        : widget.selectionMode != CategorySelectionMode.append
        ? widget.selectionMode.description(zh)
        : '';

    final actions = PopupMenuButton<String>(
      tooltip: zh ? '词块操作' : 'Snippet actions',
      padding: EdgeInsets.zero,
      iconSize: 17,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      icon: Icon(Icons.more_vert_rounded, size: 16, color: palette.mutedText),
      onSelected: _onAction,
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'insert',
          child: Text(zh ? '整组填入' : 'Insert bundle'),
        ),
        PopupMenuItem(value: 'edit', child: Text(zh ? '编辑词块' : 'Edit')),
        PopupMenuItem(
          value: 'pin',
          child: Text(
            root.pinned ? (zh ? '取消星标' : 'Unstar') : (zh ? '星标置顶' : 'Star'),
          ),
        ),
        PopupMenuItem(value: 'branch', child: Text(zh ? '添加分支' : 'Add Branch')),
        PopupMenuItem(value: 'dup', child: Text(zh ? '复制一份' : 'Duplicate')),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: Text(
            zh ? '删除词块' : 'Delete',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
    final card = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        padding: EdgeInsets.fromLTRB(
          8,
          widget.compact ? 5.5 : 7,
          8,
          widget.compact ? 5.5 : 7.5,
        ),
        decoration: BoxDecoration(
          color: widget.selected
              ? palette.accentSoft
              : (_hovered ? palette.hoverBg : palette.elevatedBg),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: widget.selected
                ? primary
                : (_hovered
                      ? targetMeta.color.withValues(alpha: 0.45)
                      : palette.hairline),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTapCard,
              onSecondaryTapUp: (d) =>
                  showButtonMenuAt(context, d.globalPosition, actions),
              onLongPress: widget.showInlineMenu
                  ? () => _openMobileActionsSheet(context)
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (widget.enableDrag) ...[
                        Icon(
                          Icons.drag_indicator_rounded,
                          size: 13,
                          color: palette.mutedText.withValues(alpha: 0.7),
                        ),
                        const SizedBox(width: 3),
                      ],
                      if (root.pinned) ...[
                        Icon(Icons.star_rounded, size: 11.5, color: primary),
                        const SizedBox(width: 3),
                      ],
                      Expanded(
                        child: Text(
                          root.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      // Always show crisp color-coded target pill so Positive vs
                      // Negative vs Character routing is never ambiguous.
                      Tooltip(
                        message: pillHint,
                        child: Container(
                          key: isSelectedMaster
                              ? ValueKey('selected-character-${root.id}')
                              : isSelectedRegular
                              ? ValueKey('selected-snippet-${root.id}')
                              : null,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: pillColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            targetLabel,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: pillColor,
                            ),
                          ),
                        ),
                      ),
                      SizedBox.square(dimension: 26, child: actions),
                    ],
                  ),
                  if (!widget.compact) ...[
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
                  if (_hovered || widget.showInlineMenu)
                    GestureDetector(
                      onTap: widget.onAddBranch,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          zh ? '+ 分支' : '+ Branch',
                          style: TextStyle(
                            fontSize: 10,
                            color: palette.mutedText,
                          ),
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

    if (!widget.enableDrag) {
      return card;
    }

    return Draggable<DraggedSnippetBundle>(
      allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
      data: widget.bundle,
      feedback: Material(
        color: Colors.transparent,
        child: Container(
          width: 230,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: palette.panelBg,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: targetMeta.color, width: 1.4),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.32),
                blurRadius: 14,
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: targetMeta.color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  targetMeta.shortLabel,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: targetMeta.color,
                  ),
                ),
              ),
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
  const _InlineAiView({
    super.key,
    required this.controller,
    this.onNavigateToStudio,
  });
  final AppController controller;
  final VoidCallback? onNavigateToStudio;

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
  void initState() {
    super.initState();
    _syncPendingStoryExcerpt();
    widget.controller.addListener(_syncPendingStoryExcerpt);
  }

  void _syncPendingStoryExcerpt() {
    final pending = widget.controller.consumePendingAiSourceText();
    if (pending != null && pending.isNotEmpty) {
      _inputCtrl.text = pending;
      if (mounted) {
        setState(() {
          _mode = AiConvertMode.generate;
          _error = null;
        });
      }
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncPendingStoryExcerpt);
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

  void _applyConversion(AiConvertResult result, {required bool replace}) {
    final c = widget.controller;
    final rejection = c.applyAiResultToStudio(result, replace: replace);
    if (rejection != null) {
      showStudioFeedback(context, rejection);
      return;
    }
    showStudioFeedback(
      context,
      replace
          ? c.strings.t('已覆盖填入 AI 提示词', 'Replaced with AI prompt')
          : c.strings.t('已追加 AI 提示词到创作台', 'Appended AI prompt'),
      actionLabel: widget.onNavigateToStudio != null
          ? c.strings.t('去创作台', 'Open Studio')
          : null,
      onAction: widget.onNavigateToStudio,
    );
  }

  Future<void> _copyConversion(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        showStudioFeedback(
          context,
          widget.controller.strings.t('提示词已复制', 'Prompt copied'),
        );
      }
    } on PlatformException {
      if (mounted) {
        showStudioFeedback(
          context,
          widget.controller.strings.t('无法复制提示词', 'Could not copy prompt'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final result = _latest ?? c.aiHistory.firstOrNull;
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
                    onPressed: () => c.openSettingsTab(2),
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
              if (!c.config.isV5Medium) ...[
                _MiniToggleChip(
                  label: zh ? '含反向词' : 'Negative',
                  active: _includeNegative,
                  onTap: () =>
                      setState(() => _includeNegative = !_includeNegative),
                ),
                const SizedBox(width: 6),
              ],
              if (c.config.model.isV4Family)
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
          if (result != null) ...[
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
                  ActionMenuRegion(
                    builder: (menuKey) => Row(
                      children: [
                        Expanded(
                          child: Text(
                            result.summary.isEmpty
                                ? (zh ? '转换结果' : 'Conversion result')
                                : result.summary,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                        PopupMenuButton<String>(
                          key: menuKey,
                          tooltip: zh ? '转换结果操作' : 'Conversion actions',
                          icon: const Icon(Icons.more_horiz_rounded, size: 17),
                          onSelected: (action) {
                            switch (action) {
                              case 'positive':
                                _copyConversion(result.positive);
                              case 'negative':
                                _copyConversion(result.negative);
                              case 'append':
                                _applyConversion(result, replace: false);
                              case 'replace':
                                _applyConversion(result, replace: true);
                            }
                          },
                          itemBuilder: (_) => [
                            if (result.positive.isNotEmpty)
                              PopupMenuItem(
                                value: 'positive',
                                child: Text(
                                  zh ? '复制正向提示词' : 'Copy positive prompt',
                                ),
                              ),
                            if (result.negative.isNotEmpty)
                              PopupMenuItem(
                                value: 'negative',
                                child: Text(
                                  zh ? '复制反向提示词' : 'Copy negative prompt',
                                ),
                              ),
                            PopupMenuItem(
                              value: 'append',
                              child: Text(zh ? '追加填入' : 'Append'),
                            ),
                            PopupMenuItem(
                              value: 'replace',
                              child: Text(zh ? '覆盖填入' : 'Replace'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  SelectableText(
                    result.positive,
                    style: StudioFonts.monoStyle(size: 11),
                  ),
                  if (result.negative.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      zh ? '反向提示词' : 'Negative',
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: palette.mutedText),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      result.negative,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: StudioFonts.monoStyle(
                        size: 10.5,
                        color: palette.mutedText,
                      ),
                    ),
                  ],
                  if (result.roles.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      zh
                          ? '已拆分 ${result.roles.length} 名角色'
                          : '${result.roles.length} role(s) split',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    for (final role in result.roles)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '• ${role.name.isNotEmpty ? "${role.name}: " : ""}${role.prompt}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: StudioFonts.monoStyle(
                            size: 10.5,
                            color: palette.mutedText,
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () =>
                              _applyConversion(result, replace: false),
                          child: Text(zh ? '追加填入' : 'Append'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FilledButton(
                          onPressed: () =>
                              _applyConversion(result, replace: true),
                          child: Text(zh ? '覆盖填入' : 'Replace'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (c.aiHistory.length > 1) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.panelBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.history_rounded,
                        size: 14,
                        color: palette.mutedText,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        zh
                            ? '最近转换记录 (${c.aiHistory.length})'
                            : 'Recent conversions (${c.aiHistory.length})',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  for (var i = 0; i < c.aiHistory.length; i++)
                    Builder(
                      builder: (context) {
                        final item = c.aiHistory[i];
                        final active = identical(item, result);
                        final preview = item.sourceInput.trim().isNotEmpty
                            ? item.sourceInput.trim()
                            : item.positive.trim();
                        return Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(7),
                            onTap: () => setState(() => _latest = item),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? Theme.of(context).colorScheme.primary
                                          .withValues(alpha: 0.1)
                                    : palette.elevatedBg,
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(
                                  color: active
                                      ? Theme.of(context).colorScheme.primary
                                            .withValues(alpha: 0.35)
                                      : palette.hairline,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          preview,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${item.model} · ${(item.elapsedMs / 1000).toStringAsFixed(1)}s',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                color: palette.mutedText,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    constraints: const BoxConstraints(
                                      minWidth: 26,
                                      minHeight: 26,
                                    ),
                                    padding: EdgeInsets.zero,
                                    tooltip: zh ? '追加填入' : 'Append',
                                    icon: const Icon(
                                      Icons.add_circle_outline_rounded,
                                      size: 16,
                                    ),
                                    onPressed: () =>
                                        _applyConversion(item, replace: false),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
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
  const _InlinePresetsView({
    super.key,
    required this.controller,
    required this.inlineFilter,
    this.onNavigateToStudio,
  });
  final AppController controller;
  final bool inlineFilter;
  final VoidCallback? onNavigateToStudio;

  @override
  State<_InlinePresetsView> createState() => _InlinePresetsViewState();
}

class _InlinePresetsViewState extends State<_InlinePresetsView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _expandPresetCats = false;
  bool _expandPresetSubgroups = false;

  @override
  void dispose() {
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _showSavedPreset(Preset preset, String feedback) {
    if (!mounted) return;
    final group = preset.group?.trim() ?? '';
    final query = _searchCtrl.text.trim();
    final matches =
        query.isEmpty ||
        widget.controller
            .filterPresets(category: group, query: query)
            .any((item) => item.id == preset.id);
    if (!matches) setState(_searchCtrl.clear);
    showStudioFeedback(context, feedback);
  }

  Future<void> _importPngPreset() async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final category = c.studioPresetCategory;
    final subgroup = c.studioPresetSubgroup;
    try {
      final file = await FileTransferService.pickBinaryFile(
        acceptedTypeGroups: const [FileTransferService.pngTypeGroup],
      );
      if (file == null || !mounted || !identical(c, widget.controller)) return;
      final meta = PngMetadataParser.parse(file.bytes);
      final created = c.createPresetFromPng(
        meta,
        fileName: file.name,
        group: category,
        subgroup: subgroup,
      );
      _showSavedPreset(created, zh ? '已从 PNG 创建预设' : 'Preset created from PNG');
    } catch (e) {
      if (!mounted) return;
      showStudioFeedback(context, e.toString());
    }
  }

  Future<void> _saveCurrentPreset() async {
    final c = widget.controller;
    final zh = c.strings.zh;
    final created = await showSaveStudioPresetDialog(context, c);
    if (created != null) {
      _showSavedPreset(
        created,
        zh ? '已保存预设「${created.name}」' : 'Saved preset "${created.name}"',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final palette = StudioPalette.of(context);
    final category = c.studioPresetCategory;
    final subgroup = c.studioPresetSubgroup;
    final list = c.filterPresets(
      category: category,
      subgroup: subgroup,
      query: _searchCtrl.text,
    );
    final filter = PresetCategoryFilter(
      controller: c,
      value: category,
      subgroup: subgroup,
      onChanged: (nextCat, nextSub) {
        if (nextCat != category) _expandPresetSubgroups = false;
        c.setStudioPresetCategory(nextCat, nextSub);
      },
    );
    final presetCounts = <String, int>{};
    final presetDirectCounts = <String, Map<String, int>>{};
    for (final p in c.presets) {
      final g = p.group?.trim() ?? '';
      final s = p.subgroup ?? '';
      presetCounts[g] = (presetCounts[g] ?? 0) + 1;
      final subMap = presetDirectCounts[g] ??= {};
      subMap[s] = (subMap[s] ?? 0) + 1;
    }
    final sortedGroups = presetCounts.keys.where((g) => g.isNotEmpty).toList()
      ..sort();
    final activeSubMap = category != null && category.isNotEmpty
        ? (presetDirectCounts[category] ?? const <String, int>{})
        : const <String, int>{};
    final activeSubs = activeSubMap.keys.where((s) => s.isNotEmpty).toList()
      ..sort();
    final hasDirect = activeSubMap.containsKey('');
    final compactKeyboard = View.of(context).viewInsets.bottom > 0;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  textInputAction: TextInputAction.search,
                  onTapOutside: DesktopPlatform.isMobile
                      ? (_) => _searchFocus.unfocus()
                      : null,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded, size: 15),
                    hintText: zh ? '搜索预设...' : 'Search presets...',
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            tooltip: zh ? '清空搜索' : 'Clear search',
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
              if (widget.inlineFilter) ...[
                const SizedBox(width: 8),
                Expanded(child: filter),
              ],
              const SizedBox(width: 4),
              StudioTopPill(
                icon: Icons.open_in_new_rounded,
                tooltip: zh ? '打开全屏预设管理页' : 'Open Presets Manager',
                onTap: () => c.openLibraryManager(tab: 1),
              ),
              const SizedBox(width: 3),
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
        if (!widget.inlineFilter)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: filter,
          ),
        if (!compactKeyboard &&
            (sortedGroups.isNotEmpty || (presetCounts[''] ?? 0) > 0))
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_expandPresetCats)
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: palette.inputBg,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: palette.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 130),
                          child: SingleChildScrollView(
                            primary: false,
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                _MiniCatChip(
                                  label: zh ? '全部' : 'All',
                                  count: c.presets.length,
                                  selected: category == null,
                                  onTap: () {
                                    setState(() {
                                      _expandPresetSubgroups = false;
                                      _expandPresetCats = false;
                                    });
                                    c.setStudioPresetCategory(null, null);
                                  },
                                ),
                                for (final g in sortedGroups)
                                  _MiniCatChip(
                                    label: g,
                                    count: presetCounts[g],
                                    selected: category == g,
                                    onTap: () {
                                      setState(() {
                                        _expandPresetSubgroups = false;
                                        _expandPresetCats = false;
                                      });
                                      c.setStudioPresetCategory(g, null);
                                    },
                                  ),
                                if ((presetCounts[''] ?? 0) > 0)
                                  _MiniCatChip(
                                    label: zh ? '未分类' : 'Uncategorized',
                                    count: presetCounts[''],
                                    selected: category == '',
                                    onTap: () {
                                      setState(() {
                                        _expandPresetSubgroups = false;
                                        _expandPresetCats = false;
                                      });
                                      c.setStudioPresetCategory('', null);
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () =>
                                setState(() => _expandPresetCats = false),
                            icon: const Icon(
                              Icons.expand_less_rounded,
                              size: 15,
                            ),
                            label: Text(
                              zh ? '收起' : 'Fold',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _HorizontalScrollStrip(
                          height: 26,
                          children: [
                            _MiniCatChip(
                              label: zh ? '全部' : 'All',
                              count: c.presets.length,
                              selected: category == null,
                              onTap: () {
                                setState(() => _expandPresetSubgroups = false);
                                c.setStudioPresetCategory(null, null);
                              },
                            ),
                            for (final g in sortedGroups) ...[
                              const SizedBox(width: 4),
                              _MiniCatChip(
                                label: g,
                                count: presetCounts[g],
                                selected: category == g,
                                onTap: () {
                                  setState(
                                    () => _expandPresetSubgroups = false,
                                  );
                                  c.setStudioPresetCategory(g, null);
                                },
                              ),
                            ],
                            if ((presetCounts[''] ?? 0) > 0) ...[
                              const SizedBox(width: 4),
                              _MiniCatChip(
                                label: zh ? '未分类' : 'Uncategorized',
                                count: presetCounts[''],
                                selected: category == '',
                                onTap: () {
                                  setState(
                                    () => _expandPresetSubgroups = false,
                                  );
                                  c.setStudioPresetCategory('', null);
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (sortedGroups.length > 4) ...[
                        const SizedBox(width: 3),
                        Tooltip(
                          message: DesktopPlatform.isMobile
                              ? (zh
                                    ? '展开全部预设分类 (${sortedGroups.length})'
                                    : 'Expand all preset categories')
                              : (zh
                                    ? '打开二级预设分类菜单 (${sortedGroups.length})'
                                    : 'Open 2-pane preset menu'),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              if (DesktopPlatform.isMobile) {
                                setState(() => _expandPresetCats = true);
                              } else {
                                PresetCategoryFilter.openBrowser(
                                  context: context,
                                  controller: c,
                                  value: category,
                                  subgroup: subgroup,
                                  onChanged: (nextCat, nextSub) {
                                    if (nextCat != category) {
                                      _expandPresetSubgroups = false;
                                    }
                                    c.setStudioPresetCategory(nextCat, nextSub);
                                  },
                                );
                              }
                            },
                            child: Container(
                              height: 24,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.inputBg,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: palette.hairline),
                              ),
                              child: Icon(
                                DesktopPlatform.isMobile
                                    ? Icons.expand_more_rounded
                                    : Icons.view_sidebar_outlined,
                                size: 14,
                                color: palette.mutedText,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                if (activeSubs.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  if (_expandPresetSubgroups)
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: palette.inputBg,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: palette.hairline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 140),
                            child: SingleChildScrollView(
                              primary: false,
                              child: Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  _MiniCatChip(
                                    label: zh ? '全部子组' : 'All Sub',
                                    selected: subgroup == null,
                                    onTap: () {
                                      setState(
                                        () => _expandPresetSubgroups = false,
                                      );
                                      c.setStudioPresetCategory(category, null);
                                    },
                                  ),
                                  if (hasDirect)
                                    _MiniCatChip(
                                      label: zh ? '直属预设' : 'Direct',
                                      count: activeSubMap[''],
                                      selected: subgroup == '',
                                      onTap: () {
                                        setState(
                                          () => _expandPresetSubgroups = false,
                                        );
                                        c.setStudioPresetCategory(category, '');
                                      },
                                    ),
                                  for (final s in activeSubs)
                                    _MiniCatChip(
                                      label: s,
                                      count: activeSubMap[s],
                                      selected: subgroup == s,
                                      onTap: () {
                                        setState(
                                          () => _expandPresetSubgroups = false,
                                        );
                                        c.setStudioPresetCategory(category, s);
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => setState(
                                () => _expandPresetSubgroups = false,
                              ),
                              icon: const Icon(
                                Icons.expand_less_rounded,
                                size: 15,
                              ),
                              label: Text(
                                zh ? '收起' : 'Fold',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: _HorizontalScrollStrip(
                            height: 24,
                            children: [
                              _MiniCatChip(
                                label: zh ? '全部子组' : 'All Sub',
                                selected: subgroup == null,
                                onTap: () =>
                                    c.setStudioPresetCategory(category, null),
                              ),
                              if (hasDirect) ...[
                                const SizedBox(width: 4),
                                _MiniCatChip(
                                  label: zh ? '直属预设' : 'Direct',
                                  count: activeSubMap[''],
                                  selected: subgroup == '',
                                  onTap: () =>
                                      c.setStudioPresetCategory(category, ''),
                                ),
                              ],
                              for (final s in activeSubs) ...[
                                const SizedBox(width: 4),
                                _MiniCatChip(
                                  label: s,
                                  count: activeSubMap[s],
                                  selected: subgroup == s,
                                  onTap: () =>
                                      c.setStudioPresetCategory(category, s),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (activeSubs.length > 4 &&
                            DesktopPlatform.isMobile) ...[
                          const SizedBox(width: 3),
                          Tooltip(
                            message: zh
                                ? '展开全部子分类 (${activeSubs.length})'
                                : 'Expand all subcategories',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () =>
                                  setState(() => _expandPresetSubgroups = true),
                              child: Container(
                                height: 24,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.inputBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: palette.hairline),
                                ),
                                child: Icon(
                                  Icons.expand_more_rounded,
                                  size: 15,
                                  color: palette.mutedText,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                ],
              ],
            ),
          ),
        Container(height: 1, color: palette.hairline),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    _searchCtrl.text.trim().isNotEmpty || category != null
                        ? (zh ? '没有匹配的预设' : 'No matching presets')
                        : (zh ? '暂无预设' : 'No presets'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(9),
                  itemCount: list.length,
                  findItemIndexCallback: listIndexById(list.map((p) => p.id)),
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (ctx, idx) {
                    final p = list[idx];
                    final isActive = c.activePresetName == p.name;
                    return _CompactPresetCard(
                      key: ValueKey(p.id),
                      preset: p,
                      active: isActive,
                      zh: zh,
                      onApplyFull: () {
                        c.applyPresetToStudio(p);
                        showStudioFeedback(
                          context,
                          zh ? '已应用预设「${p.name}」' : 'Applied ${p.name}',
                          actionLabel: widget.onNavigateToStudio != null
                              ? (zh ? '去创作台' : 'Open Studio')
                              : null,
                          onAction: widget.onNavigateToStudio,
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
                        showStudioFeedback(
                          context,
                          zh
                              ? '已仅套用「${p.name}」提示词与负面词'
                              : 'Applied prompts from ${p.name}',
                          actionLabel: widget.onNavigateToStudio != null
                              ? (zh ? '去创作台' : 'Open Studio')
                              : null,
                          onAction: widget.onNavigateToStudio,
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
                        showStudioFeedback(
                          context,
                          zh
                              ? '已仅套用「${p.name}」尺寸与采样参数'
                              : 'Applied parameters from ${p.name}',
                          actionLabel: widget.onNavigateToStudio != null
                              ? (zh ? '去创作台' : 'Open Studio')
                              : null,
                          onAction: widget.onNavigateToStudio,
                        );
                      },
                      onTogglePin: () => c.togglePresetPin(p.id),
                      onDelete: () {
                        final removed = c.deletePreset(p.id);
                        if (removed != null) {
                          showDeleteUndo(
                            context,
                            name: removed.name,
                            zh: zh,
                            onUndo: () => c.restorePreset(removed),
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
    super.key,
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
    final group = presetCategoryPath(p);

    return ActionMenuRegion(
      builder: (menuKey) => MouseRegion(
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
                        p.pinned
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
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
                      key: menuKey,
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
                        if (v == 'pin') widget.onTogglePin();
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
                        PopupMenuItem(
                          value: 'pin',
                          child: Text(
                            p.pinned
                                ? (zh ? '取消星标' : 'Unstar')
                                : (zh ? '星标置顶' : 'Star'),
                          ),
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
                Wrap(
                  spacing: 8,
                  runSpacing: 3,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (group.isNotEmpty)
                      Tooltip(
                        message: group,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 12,
                              color: primary,
                            ),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                group,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Text(
                      '${p.width ?? 832}×${p.height ?? 1216} · ${p.steps ?? 28}${zh ? '步' : ' steps'}${p.roles.isNotEmpty ? ' · ${p.roles.length}${zh ? '角色' : ' roles'}' : ''}',
                      style: StudioFonts.monoStyle(
                        size: 10,
                        color: palette.mutedText,
                      ),
                    ),
                  ],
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
      ),
    );
  }
}

class _CategoryOrderList extends StatelessWidget {
  const _CategoryOrderList({
    required this.categories,
    required this.isFixed,
    required this.zh,
    required this.onReorder,
    this.onToggleCharacter,
    this.onToggleDedicatedSlot,
    this.onChangeSelectionMode,
    this.onDelete,
  });
  final List<SnippetCategory> categories;
  final bool Function(String name) isFixed;
  final bool zh;
  final ReorderCallback onReorder;
  final ValueChanged<SnippetCategory>? onToggleCharacter;
  final ValueChanged<SnippetCategory>? onToggleDedicatedSlot;
  final void Function(SnippetCategory category, CategorySelectionMode mode)?
  onChangeSelectionMode;
  final ValueChanged<SnippetCategory>? onDelete;
  @override
  Widget build(BuildContext context) {
    final pal = StudioPalette.of(context);
    return ReorderableListView.builder(
      shrinkWrap: onDelete != null,
      padding: onDelete == null ? const EdgeInsets.all(9) : EdgeInsets.zero,
      buildDefaultDragHandles: false,
      itemCount: categories.length,
      onReorderItem: onReorder,
      itemBuilder: (_, idx) {
        final cat = categories[idx];
        final meta = _snippetTargetStyle(cat.target, zh);
        final fixed = isFixed(cat.name);
        return Container(
          key: ValueKey('cat-sort-${cat.name}'),
          margin: const EdgeInsets.only(bottom: 5),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: pal.elevatedBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: pal.hairline),
          ),
          child: Row(
            children: [
              if (fixed)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message: zh ? '角色分类已固定' : 'Pinned character category',
                    child: Icon(
                      Icons.push_pin_rounded,
                      size: 16,
                      color: meta.color,
                    ),
                  ),
                )
              else
                ReorderableDragStartListener(
                  index: idx,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        size: 16,
                        color: pal.mutedText,
                      ),
                    ),
                  ),
                ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: meta.color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  cat.subgroups.isEmpty
                      ? cat.name
                      : '${cat.name} (${cat.subgroups.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (onToggleCharacter != null &&
                  (cat.target == SnippetTarget.character ||
                      cat.singleCharacter))
                IconButton(
                  tooltip: cat.singleCharacter
                      ? (zh ? '关闭角色单选' : 'Disable one character per slot')
                      : (zh ? '开启角色单选' : 'Enable one character per slot'),
                  icon: Icon(
                    cat.singleCharacter
                        ? Icons.person_rounded
                        : Icons.person_outline_rounded,
                    color: cat.singleCharacter
                        ? Theme.of(context).colorScheme.primary
                        : pal.mutedText,
                    size: 16,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 24,
                    minHeight: 24,
                  ),
                  onPressed: () => onToggleCharacter!(cat),
                ),
              if (onToggleDedicatedSlot != null && cat.singleCharacter)
                IconButton(
                  tooltip: cat.dedicatedCharacterSlot
                      ? (zh ? '关闭独立角色槽位' : 'Disable dedicated character slot')
                      : (zh ? '开启独立角色槽位' : 'Enable dedicated character slot'),
                  icon: Icon(
                    cat.dedicatedCharacterSlot
                        ? Icons.group_add_rounded
                        : Icons.group_add_outlined,
                    color: cat.dedicatedCharacterSlot
                        ? Theme.of(context).colorScheme.primary
                        : pal.mutedText,
                    size: 15,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 24,
                    minHeight: 24,
                  ),
                  onPressed: () => onToggleDedicatedSlot!(cat),
                ),
              if (onChangeSelectionMode != null && !cat.singleCharacter)
                PopupMenuButton<CategorySelectionMode>(
                  tooltip: zh ? '切换分类插入模式' : 'Change selection mode',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 24,
                  ),
                  onSelected: (mode) => onChangeSelectionMode!(cat, mode),
                  itemBuilder: (_) => [
                    for (final mode in CategorySelectionMode.values)
                      CheckedPopupMenuItem<CategorySelectionMode>(
                        value: mode,
                        checked: cat.selectionMode == mode,
                        child: Text(mode.label(zh)),
                      ),
                  ],
                  child: Container(
                    margin: const EdgeInsets.only(right: 4),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cat.selectionMode == CategorySelectionMode.append
                          ? pal.inputBg
                          : Theme.of(context).colorScheme.primary
                                .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: cat.selectionMode == CategorySelectionMode.append
                            ? pal.hairline
                            : Theme.of(context).colorScheme.primary
                                  .withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      cat.selectionMode.shortLabel(zh),
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: cat.selectionMode == CategorySelectionMode.append
                            ? pal.mutedText
                            : Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              if (!fixed) ...[
                IconButton(
                  icon: const Icon(Icons.arrow_upward_rounded, size: 14),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 24,
                    minHeight: 24,
                  ),
                  tooltip: zh ? '上移' : 'Move Up',
                  onPressed: idx == 0 || isFixed(categories[idx - 1].name)
                      ? null
                      : () => onReorder(idx, idx - 1),
                ),
                IconButton(
                  icon: const Icon(Icons.arrow_downward_rounded, size: 14),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 24,
                    minHeight: 24,
                  ),
                  tooltip: zh ? '下移' : 'Move Down',
                  onPressed: idx == categories.length - 1
                      ? null
                      : () => onReorder(idx, idx + 1),
                ),
                if (onDelete != null)
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: pal.mutedText,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    tooltip: zh ? '删除分类' : 'Delete',
                    onPressed: () => onDelete!(cat),
                  ),
              ],
            ],
          ),
        );
      },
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

class _HorizontalScrollStrip extends StatefulWidget {
  const _HorizontalScrollStrip({required this.height, required this.children});

  final double height;
  final List<Widget> children;

  @override
  State<_HorizontalScrollStrip> createState() => _HorizontalScrollStripState();
}

class _HorizontalScrollStripState extends State<_HorizontalScrollStrip> {
  final _ctrl = ScrollController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_ctrl.hasClients) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    final target = (_ctrl.offset + delta).clamp(
      0.0,
      _ctrl.position.maxScrollExtent,
    );
    _ctrl.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: SizedBox(
        height: widget.height,
        child: ListView(
          controller: _ctrl,
          primary: false,
          scrollDirection: Axis.horizontal,
          children: widget.children,
        ),
      ),
    );
  }
}

class _MiniCatChip extends StatelessWidget {
  const _MiniCatChip({
    required this.label,
    this.count,
    this.dotColor,
    this.modeIcon,
    this.modeColor,
    this.tooltip,
    this.pinned = false,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int? count;
  final Color? dotColor;
  final IconData? modeIcon;
  final Color? modeColor;
  final String? tooltip;
  final bool pinned;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final chip = MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: selected ? palette.accentSoft : palette.inputBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected
                  ? primary
                  : modeColor != null
                  ? modeColor!.withValues(alpha: 0.35)
                  : palette.hairline,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (pinned) ...[
                Icon(
                  Icons.push_pin_rounded,
                  size: 11,
                  color: modeColor ?? dotColor,
                ),
                const SizedBox(width: 3),
              ] else if (modeIcon != null) ...[
                Icon(
                  modeIcon,
                  size: 11.5,
                  color: selected ? primary : (modeColor ?? dotColor),
                ),
                const SizedBox(width: 3),
              ] else if (dotColor != null) ...[
                Container(
                  width: 5.5,
                  height: 5.5,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? primary : palette.mutedText,
                  ),
                ),
              ),
              if (count != null && count! > 0) ...[
                const SizedBox(width: 3.5),
                Text(
                  '$count',
                  style: StudioFonts.monoStyle(
                    size: 9.5,
                    color: selected
                        ? primary
                        : palette.mutedText.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: chip);
    }
    return chip;
  }
}
