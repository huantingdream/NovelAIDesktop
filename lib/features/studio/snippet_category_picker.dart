import 'package:material_ui/material_ui.dart';

import '../../core/models/prompt_models.dart';
import '../../shared/widgets/category_browser_dialog.dart';

typedef SnippetFilter = ({String category, String subgroup});

/// Unified searchable, collapsible 2-level directory for Snippet categories
/// and subgroups. Uses the same browser dialog as Presets so large libraries
/// collapse subgroups by default and stay effortless to scan.
class SnippetCategoryPicker extends StatelessWidget {
  const SnippetCategoryPicker({
    super.key,
    required this.categories,
    required this.roots,
    required this.current,
    required this.zh,
    this.parent,
  });

  static const ungrouped = '__ungrouped__';
  final List<SnippetCategory> categories;
  final List<Snippet> roots;
  final SnippetFilter current;
  final bool zh;
  final SnippetCategory? parent;

  static Future<SnippetFilter?> show({
    required BuildContext context,
    required List<SnippetCategory> categories,
    required List<Snippet> roots,
    required SnippetFilter current,
    required bool zh,
    SnippetCategory? parent,
  }) {
    final counts = <SnippetFilter, int>{};
    for (final root in roots) {
      final category = root.category.trim();
      final sub = root.subgroup?.trim() ?? '';
      for (final subgroup in ['', sub.isEmpty ? ungrouped : sub]) {
        final key = (category: category, subgroup: subgroup);
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    final fixed = SnippetCategory.fixedNameFor(categories);
    final entries = <CategoryBrowserEntry<SnippetFilter>>[];
    final allFilter = (category: parent?.name ?? '', subgroup: '');
    entries.add(
      CategoryBrowserEntry<SnippetFilter>(
        value: allFilter,
        label: parent == null
            ? (zh ? '全部分类' : 'All categories')
            : (zh ? '全部子组' : 'All subgroups'),
        count: parent == null
            ? roots.length
            : (counts[(category: parent.name, subgroup: '')] ?? 0),
        icon: Icons.folder_copy_outlined,
        selected: current == allFilter,
      ),
    );
    if (parent != null) {
      final name = parent.name;
      for (final sub in parent.subgroups) {
        final filter = (category: name, subgroup: sub);
        entries.add(
          CategoryBrowserEntry<SnippetFilter>(
            value: filter,
            label: sub,
            searchText: '$name $sub $name / $sub',
            count: counts[filter] ?? 0,
            selected: current == filter,
          ),
        );
      }
      final ungroupedFilter = (category: name, subgroup: ungrouped);
      entries.add(
        CategoryBrowserEntry<SnippetFilter>(
          value: ungroupedFilter,
          label: zh ? '未分组' : 'Ungrouped',
          count: counts[ungroupedFilter] ?? 0,
          icon: Icons.inbox_outlined,
          selected: current == ungroupedFilter,
        ),
      );
    } else {
      for (final category in categories) {
        final name = category.name;
        final dotColor = snippetTargetColor(category.target);
        final filter = (category: name, subgroup: '');
        final children = <CategoryBrowserEntry<SnippetFilter>>[
          for (final sub in category.subgroups)
            CategoryBrowserEntry<SnippetFilter>(
              value: (category: name, subgroup: sub),
              label: sub,
              searchLabel: '$name / $sub',
              searchText: '$name $sub $name / $sub',
              count: counts[(category: name, subgroup: sub)] ?? 0,
              indented: true,
              selected: current == (category: name, subgroup: sub),
            ),
          if (category.subgroups.isNotEmpty)
            CategoryBrowserEntry<SnippetFilter>(
              value: (category: name, subgroup: ungrouped),
              label: zh ? '未分组' : 'Ungrouped',
              searchLabel: '$name / ${zh ? '未分组' : 'Ungrouped'}',
              searchText: '$name ${zh ? '未分组' : 'Ungrouped'}',
              count: counts[(category: name, subgroup: ungrouped)] ?? 0,
              icon: Icons.inbox_outlined,
              indented: true,
              selected: current == (category: name, subgroup: ungrouped),
            ),
        ];
        final modeVis = categoryModeBadge(category, zh);
        entries.add(
          CategoryBrowserEntry<SnippetFilter>(
            value: filter,
            label: name,
            searchText: name,
            count: counts[filter] ?? 0,
            dotColor: dotColor,
            icon: modeVis.icon,
            iconColor: modeVis.color,
            badge: modeVis.label,
            badgeColor: modeVis.color,
            pinned: name == fixed,
            selected: current == filter,
            children: children,
          ),
        );
      }
    }
    return showCategoryBrowserDialog<SnippetFilter>(
      context: context,
      title: parent == null
          ? (zh
                ? '选择词块分类 (${categories.length})'
                : 'Snippet categories (${categories.length})')
          : (zh ? '${parent.name} · 子分组' : '${parent.name} · Subgroups'),
      searchHint: parent == null
          ? (zh ? '搜索分类或子分组' : 'Find category or subgroup')
          : (zh ? '搜索子分组' : 'Find subgroup'),
      emptyLabel: zh ? '没有匹配的分类或子分组' : 'No matching categories or subgroups',
      zh: zh,
      entries: entries,
      footerLegend: parent == null
          ? [
              (
                label: zh ? '基础正向' : 'Base Pos',
                color: snippetTargetColor(SnippetTarget.positive),
              ),
              (
                label: zh ? '基础反向' : 'Base Neg',
                color: snippetTargetColor(SnippetTarget.negative),
              ),
              (
                label: zh ? '人物正向' : 'Char Pos',
                color: snippetTargetColor(SnippetTarget.character),
              ),
              (
                label: zh ? '人物反向' : 'Char Neg',
                color: snippetTargetColor(SnippetTarget.characterNegative),
              ),
            ]
          : null,
      footerHint: parent == null
          ? (zh
                ? '单选：切换自动替换 · 独立框：自动放入独立角色卡 · 其余分类：可多选，再点取消'
                : '1-Pick: auto-replaces · Own Slot: uses its own role card · Others: multi-select, tap again to remove')
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Delegate via SnippetCategoryPicker.show.
    return const SizedBox.shrink();
  }
}
