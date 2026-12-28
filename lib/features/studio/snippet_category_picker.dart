import 'package:material_ui/material_ui.dart';

import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/theme/app_theme.dart';

typedef SnippetFilter = ({String category, String subgroup});

/// A bounded directory for the Studio sidebar. Keep the local search separate
/// from the snippet search, and preserve the library's manual category order.
class SnippetCategoryPicker extends StatefulWidget {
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

  @override
  State<SnippetCategoryPicker> createState() => _SnippetCategoryPickerState();
}

class _SnippetCategoryPickerState extends State<SnippetCategoryPicker> {
  final _search = TextEditingController();
  final _counts = <SnippetFilter, int>{};
  late final String? _fixed;

  @override
  void initState() {
    super.initState();
    _fixed = SnippetCategory.fixedNameFor(widget.categories);
    for (final root in widget.roots) {
      final category = root.category.trim();
      final sub = root.subgroup?.trim() ?? '';
      for (final subgroup in [
        '',
        sub.isEmpty ? SnippetCategoryPicker.ungrouped : sub,
      ]) {
        final key = (category: category, subgroup: subgroup);
        _counts[key] = (_counts[key] ?? 0) + 1;
      }
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final zh = widget.zh;
    final parent = widget.parent;
    final query = _search.text.trim().toLowerCase();
    final all = (category: parent?.name ?? '', subgroup: '');
    final rows = <SnippetFilter, String>{};
    if (query.isEmpty) {
      rows[all] = parent == null
          ? (zh ? '全部分类' : 'All categories')
          : (zh ? '全部子组' : 'All subgroups');
    }
    for (final category in parent == null ? widget.categories : [parent]) {
      final name = category.name;
      if (parent == null && name.toLowerCase().contains(query)) {
        rows[(category: name, subgroup: '')] = name;
      }
      if (parent == null && query.isEmpty) continue;
      for (final sub in category.subgroups) {
        if (sub.toLowerCase().contains(query)) {
          rows[(category: name, subgroup: sub)] = parent == null
              ? '$name / $sub'
              : sub;
        }
      }
    }
    if (parent != null && query.isEmpty) {
      rows[(category: parent.name, subgroup: SnippetCategoryPicker.ungrouped)] =
          zh ? '未分组' : 'Ungrouped';
    }

    void choose(SnippetFilter filter) => Navigator.pop(context, filter);
    Widget tile(SnippetFilter filter, String label) {
      final selected = widget.current == filter;
      final fixed =
          filter.category == _fixed &&
          filter.subgroup.isEmpty &&
          parent == null;
      final count = filter.category.isEmpty
          ? widget.roots.length
          : _counts[filter] ?? 0;
      return Material(
        color: selected ? palette.accentSoft : palette.inputBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(7),
          side: BorderSide(color: selected ? primary : palette.hairline),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: () => choose(filter),
          hoverColor: palette.hoverBg,
          child: Container(
            constraints: BoxConstraints(
              minHeight: DesktopPlatform.isMobile ? 46 : 40,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                if (fixed || selected) ...[
                  Icon(
                    fixed ? Icons.push_pin_rounded : Icons.check_rounded,
                    size: 14,
                    color: primary,
                  ),
                  const SizedBox(width: 5),
                ],
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: selected ? primary : theme.colorScheme.onSurface,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: StudioFonts.monoStyle(
                    size: 11,
                    color: palette.mutedText,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: Container(
        width: 700,
        // The search field stays in place as the number of matches changes.
        height: (parent?.subgroups.length ?? widget.categories.length) > 8
            ? 416
            : 280,
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxHeight < 260;
            final columns = (box.maxWidth / (query.isEmpty ? 130 : 210))
                .floor()
                .clamp(1, 4);
            final width = (box.maxWidth - 6 * (columns - 1)) / columns;
            final close = IconButton(
              tooltip: zh ? '关闭' : 'Close',
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: () => Navigator.pop(context),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!compact)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          parent == null
                              ? (zh
                                    ? '选择分类 (${widget.categories.length})'
                                    : 'Categories (${widget.categories.length})')
                              : (zh
                                    ? '${parent.name} · 子分组'
                                    : '${parent.name} · Subgroups'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      close,
                    ],
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _search,
                        autofocus: DesktopPlatform.isDesktop,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) {
                          if (query.isNotEmpty && rows.isNotEmpty) {
                            choose(rows.keys.first);
                          }
                        },
                        decoration: InputDecoration(
                          isDense: true,
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 18,
                          ),
                          hintText: parent == null
                              ? (zh ? '搜索分类或子分组' : 'Find category or subgroup')
                              : (zh ? '搜索子分组' : 'Find subgroup'),
                          suffixIcon: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: zh ? '清除搜索' : 'Clear search',
                                  onPressed: () => setState(_search.clear),
                                  icon: const Icon(
                                    Icons.clear_rounded,
                                    size: 15,
                                  ),
                                ),
                        ),
                      ),
                    ),
                    if (compact) close,
                  ],
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: SingleChildScrollView(
                    key: ValueKey(query),
                    primary: false,
                    child: rows.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Text(
                              zh
                                  ? '没有匹配的分类或子分组'
                                  : 'No matching categories or subgroups',
                              textAlign: TextAlign.center,
                            ),
                          )
                        : Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final entry in rows.entries)
                                SizedBox(
                                  width: width,
                                  child: tile(entry.key, entry.value),
                                ),
                            ],
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
