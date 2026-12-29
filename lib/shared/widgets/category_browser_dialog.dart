import 'package:material_ui/material_ui.dart';

import '../../core/models/prompt_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/theme/app_theme.dart';

typedef CategoryModeBadgeVisual = ({
  String? label,
  Color? color,
  IconData? icon,
  String tooltip,
});

/// Canonical color for each snippet target so Color ALWAYS identifies where
/// a category writes while Icon Shape / Badge identifies its selection mode.
Color snippetTargetColor(SnippetTarget target) => switch (target) {
  SnippetTarget.positive => const Color(0xFF6B8BFF),
  SnippetTarget.negative => const Color(0xFFFF6B7A),
  SnippetTarget.character => const Color(0xFFA78BFA),
  SnippetTarget.characterNegative => const Color(0xFFF5B041),
};

/// Consistent target-colored icon + micro-badge used across every category list
/// so special exclusive categories (`单选` / `独立框`) stand out clearly while
/// Color always tells you Base Positive / Base Negative / Character Positive /
/// Character Negative.
CategoryModeBadgeVisual categoryModeBadge(SnippetCategory category, bool zh) {
  final targetColor = snippetTargetColor(category.target);
  if (category.dedicatedCharacterSlot) {
    return (
      label: zh ? '独立框' : 'Own Slot',
      color: targetColor,
      icon: Icons.group_add_rounded,
      tooltip: zh ? '独立角色框：自动新建或复用专属角色卡，不覆盖当前主角' : 'Dedicated character slot: routes to its own role card without overwriting the lead',
    );
  }
  if (category.singleCharacter) {
    return (
      label: zh ? '单选' : '1-Pick',
      color: targetColor,
      icon: Icons.person_rounded,
      tooltip: zh
          ? '角色单选：每张角色卡只留 1 人，切换自动替换'
          : 'One character per slot; picking another replaces it',
    );
  }
  return switch (category.selectionMode) {
    CategorySelectionMode.single => (
      label: zh ? '单选' : '1-Pick',
      color: targetColor,
      icon: Icons.radio_button_checked_rounded,
      tooltip: category.selectionMode.description(zh),
    ),
    CategorySelectionMode.toggle => (
      label: null,
      color: null,
      icon: null,
      tooltip: category.selectionMode.description(zh),
    ),
    CategorySelectionMode.append => (
      label: null,
      color: null,
      icon: null,
      tooltip: category.selectionMode.description(zh),
    ),
  };
}

/// One selectable node in the unified 2-level category directory used by both
/// Snippets (`词块`) and Presets (`预设`).
class CategoryBrowserEntry<T> {
  const CategoryBrowserEntry({
    required this.value,
    required this.label,
    required this.count,
    this.searchLabel,
    this.searchText,
    this.dotColor,
    this.icon,
    this.iconColor,
    this.badge,
    this.badgeColor,
    this.pinned = false,
    this.indented = false,
    this.selected = false,
    this.children = const [],
  });

  final T value;
  final String label;
  final int count;

  /// Optional label shown when rendered in flattened search results
  /// (e.g. `Parent / Child`).
  final String? searchLabel;
  final String? searchText;
  final Color? dotColor;
  final IconData? icon;
  final Color? iconColor;
  final String? badge;
  final Color? badgeColor;
  final bool pinned;
  final bool indented;
  final bool selected;
  final List<CategoryBrowserEntry<T>> children;
}

/// Shared clean, searchable 2-level Category Directory dialog.
/// - **Desktop** (`!isMobile && width >= 600`): renders a 2-pane cascading
///   master-detail menu (top-level categories on the left, live submenu of the
///   hovered/active category on the right).
/// - **Mobile / narrow**: keeps the collapsible 2-level vertical accordion tree.
Future<T?> showCategoryBrowserDialog<T>({
  required BuildContext context,
  required String title,
  required String searchHint,
  required String emptyLabel,
  required bool zh,
  required List<CategoryBrowserEntry<T>> entries,
  List<({String label, Color color})>? footerLegend,
  String? footerHint,
}) {
  return showDialog<T>(
    context: context,
    builder: (_) => _CategoryBrowserDialog<T>(
      title: title,
      searchHint: searchHint,
      emptyLabel: emptyLabel,
      zh: zh,
      entries: entries,
      footerLegend: footerLegend,
      footerHint: footerHint,
    ),
  );
}

class _CategoryBrowserDialog<T> extends StatefulWidget {
  const _CategoryBrowserDialog({
    required this.title,
    required this.searchHint,
    required this.emptyLabel,
    required this.zh,
    required this.entries,
    this.footerLegend,
    this.footerHint,
  });

  final String title;
  final String searchHint;
  final String emptyLabel;
  final bool zh;
  final List<CategoryBrowserEntry<T>> entries;
  final List<({String label, Color color})>? footerLegend;
  final String? footerHint;

  @override
  State<_CategoryBrowserDialog<T>> createState() =>
      _CategoryBrowserDialogState<T>();
}

class _CategoryBrowserDialogState<T> extends State<_CategoryBrowserDialog<T>> {
  final _search = TextEditingController();
  final Set<int> _expandedIndices = {};
  late final int _totalChildren;
  late final List<int> _parentIndices;
  int? _activeParentIndex;
  int? _hoveredLeftIndex;

  @override
  void initState() {
    super.initState();
    var total = 0;
    final parents = <int>[];
    for (var i = 0; i < widget.entries.length; i++) {
      final entry = widget.entries[i];
      if (entry.children.isNotEmpty) {
        parents.add(i);
        total += entry.children.length;
      }
    }
    _totalChildren = total;
    _parentIndices = parents;

    // Pick the active parent for the desktop right submenu pane.
    for (final i in parents) {
      final entry = widget.entries[i];
      if (entry.selected || entry.children.any((c) => c.selected)) {
        _activeParentIndex = i;
        break;
      }
    }
    _activeParentIndex ??= parents.firstOrNull;

    if (total <= 6) {
      _expandedIndices.addAll(parents);
    } else if (_activeParentIndex != null) {
      final active = widget.entries[_activeParentIndex!];
      if (active.selected || active.children.any((c) => c.selected)) {
        _expandedIndices.add(_activeParentIndex!);
      }
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _allExpanded =>
      _parentIndices.isNotEmpty &&
      _parentIndices.every(_expandedIndices.contains);

  void _toggleAll() {
    setState(() {
      if (_allExpanded) {
        _expandedIndices.clear();
      } else {
        _expandedIndices.addAll(_parentIndices);
      }
    });
  }

  void _toggleParent(int index) {
    setState(() {
      if (!_expandedIndices.remove(index)) {
        _expandedIndices.add(index);
      }
    });
  }

  bool _matches(CategoryBrowserEntry<T> entry, String query) {
    final hay = (entry.searchText ?? entry.searchLabel ?? entry.label)
        .toLowerCase();
    return hay.contains(query);
  }

  Widget _leadingVisual(
    BuildContext context,
    CategoryBrowserEntry<T> item, {
    bool forceSubIcon = false,
  }) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    if (item.selected) {
      return Icon(Icons.check_rounded, size: 15, color: primary);
    }
    if (item.pinned) {
      return Icon(
        Icons.push_pin_rounded,
        size: 13,
        color: item.iconColor ?? item.dotColor ?? primary,
      );
    }
    if (item.icon != null) {
      return Icon(
        item.icon,
        size: item.indented || forceSubIcon ? 14 : 14,
        color: item.iconColor ?? item.dotColor ?? palette.mutedText,
      );
    }
    if (item.dotColor != null) {
      return Container(
        width: 7,
        height: 7,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(color: item.dotColor, shape: BoxShape.circle),
      );
    }
    return Icon(
      item.indented || forceSubIcon
          ? Icons.subdirectory_arrow_right_rounded
          : Icons.folder_open_outlined,
      size: item.indented || forceSubIcon ? 14 : 15,
      color: palette.mutedText,
    );
  }

  Widget _modeBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: color,
          height: 1.1,
        ),
      ),
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required CategoryBrowserEntry<T> item,
    required String label,
    required bool isMobile,
    int? parentIndex,
    bool hasChildren = false,
    bool expanded = false,
  }) {
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final zh = widget.zh;
    final bg = item.selected
        ? palette.accentSoft
        : palette.hoverBg.withValues(alpha: 0.0);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        hoverColor: palette.hoverBg,
        splashFactory: NoSplash.splashFactory,
        onTap: () => Navigator.pop(context, item.value),
        child: Container(
          constraints: BoxConstraints(minHeight: isMobile ? 42 : 34),
          padding: EdgeInsets.fromLTRB(
            hasChildren
                ? 2
                : item.indented
                ? 28
                : 10,
            4,
            10,
            4,
          ),
          child: Row(
            children: [
              if (hasChildren && parentIndex != null) ...[
                IconButton(
                  key: ValueKey('category-toggle-$parentIndex'),
                  tooltip: expanded
                      ? (zh ? '收起子分组' : 'Collapse subgroups')
                      : (zh ? '展开子分组' : 'Expand subgroups'),
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints.tightFor(
                    width: isMobile ? 36 : 26,
                    height: isMobile ? 36 : 26,
                  ),
                  iconSize: 17,
                  icon: Icon(
                    expanded
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    color: palette.mutedText,
                  ),
                  onPressed: () => _toggleParent(parentIndex),
                ),
              ],
              _leadingVisual(context, item),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    color: item.selected
                        ? primary
                        : theme.colorScheme.onSurface,
                    fontWeight: item.selected
                        ? FontWeight.w600
                        : FontWeight.w500,
                  ),
                ),
              ),
              if (item.badge != null && item.badgeColor != null) ...[
                const SizedBox(width: 6),
                _modeBadge(item.badge!, item.badgeColor!),
              ],
              if (hasChildren && parentIndex != null) ...[
                const SizedBox(width: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(5),
                  onTap: () => _toggleParent(parentIndex),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: expanded ? palette.accentSoft : palette.inputBg,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: expanded
                            ? primary.withValues(alpha: 0.4)
                            : palette.hairline,
                      ),
                    ),
                    child: Text(
                      zh
                          ? '${item.children.length} 子组'
                          : '${item.children.length}',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: expanded ? primary : palette.mutedText,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Text(
                '${item.count}',
                style: StudioFonts.monoStyle(
                  size: 11,
                  color: item.selected ? primary : palette.mutedText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTwoPane(BuildContext context, double listHeight) {
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final zh = widget.zh;
    final activeIdx = _activeParentIndex ?? _parentIndices.first;
    final activeParent = widget.entries[activeIdx];

    return Container(
      constraints: BoxConstraints(maxHeight: listHeight),
      decoration: BoxDecoration(
        color: palette.inputBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Left master pane: top-level categories
          SizedBox(
            width: 264,
            child: ListView.separated(
              primary: false,
              padding: const EdgeInsets.all(6),
              itemCount: widget.entries.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (_, i) {
                final entry = widget.entries[i];
                final hasChildren = entry.children.isNotEmpty;
                final isActivePane = hasChildren && i == activeIdx;
                final isHovered = _hoveredLeftIndex == i;
                final bg = entry.selected
                    ? palette.accentSoft
                    : isHovered
                    ? palette.hoverBg
                    : isActivePane
                    ? palette.hoverBg.withValues(alpha: 0.65)
                    : palette.hoverBg.withValues(alpha: 0.0);
                final borderColor = isHovered
                    ? primary.withValues(alpha: 0.45)
                    : isActivePane
                    ? primary.withValues(alpha: 0.30)
                    : primary.withValues(alpha: 0.0);
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) {
                    setState(() {
                      _hoveredLeftIndex = i;
                      if (hasChildren) _activeParentIndex = i;
                    });
                  },
                  onExit: (_) {
                    if (_hoveredLeftIndex == i) {
                      setState(() => _hoveredLeftIndex = null);
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.pop(context, entry.value),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 33),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          _leadingVisual(context, entry),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              entry.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 12.5,
                                color: entry.selected
                                    ? primary
                                    : theme.colorScheme.onSurface,
                                fontWeight:
                                    entry.selected || isHovered || isActivePane
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          if (entry.badge != null &&
                              entry.badgeColor != null) ...[
                            const SizedBox(width: 5),
                            _modeBadge(entry.badge!, entry.badgeColor!),
                          ],
                          const SizedBox(width: 6),
                          Text(
                            '${entry.count}',
                            style: StudioFonts.monoStyle(
                              size: 10.5,
                              color: entry.selected || isHovered
                                  ? primary
                                  : palette.mutedText,
                            ),
                          ),
                          if (hasChildren) ...[
                            const SizedBox(width: 2),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                if (_activeParentIndex != i) {
                                  setState(() => _activeParentIndex = i);
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.only(left: 2),
                                child: Icon(
                                  Icons.chevron_right_rounded,
                                  size: 16,
                                  color: isActivePane
                                      ? primary
                                      : palette.mutedText,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Container(width: 1, color: palette.hairline),
          // Right detail pane: live submenu of hovered / active category
          Expanded(
            key: const ValueKey('category-browser-right-pane'),
            child: ColoredBox(
              color: palette.panelBg,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                    decoration: BoxDecoration(
                      color: palette.sidebarBg,
                      border: Border(
                        bottom: BorderSide(color: palette.hairline),
                      ),
                    ),
                    child: Row(
                      children: [
                        _leadingVisual(context, activeParent),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '${activeParent.label} (${activeParent.children.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        if (activeParent.badge != null &&
                            activeParent.badgeColor != null) ...[
                          const SizedBox(width: 5),
                          _modeBadge(
                            activeParent.badge!,
                            activeParent.badgeColor!,
                          ),
                        ],
                        const SizedBox(width: 6),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () =>
                              Navigator.pop(context, activeParent.value),
                          child: Text(
                            zh
                                ? '查看全部 (${activeParent.count})'
                                : 'All (${activeParent.count})',
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      primary: false,
                      padding: const EdgeInsets.all(6),
                      itemCount: activeParent.children.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 2),
                      itemBuilder: (_, idx) {
                        final child = activeParent.children[idx];
                        final bg = child.selected
                            ? palette.accentSoft
                            : palette.hoverBg.withValues(alpha: 0.0);
                        return Material(
                          color: bg,
                          borderRadius: BorderRadius.circular(7),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(7),
                            hoverColor: palette.hoverBg,
                            splashFactory: NoSplash.splashFactory,
                            onTap: () => Navigator.pop(context, child.value),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: Row(
                                children: [
                                  if (child.selected)
                                    Icon(
                                      Icons.check_rounded,
                                      size: 14,
                                      color: primary,
                                    )
                                  else
                                    Icon(
                                      child.icon ?? Icons.label_outline_rounded,
                                      size: 13.5,
                                      color: palette.mutedText,
                                    ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      child.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontSize: 12.5,
                                            color: child.selected
                                                ? primary
                                                : theme.colorScheme.onSurface,
                                            fontWeight: child.selected
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${child.count}',
                                    style: StudioFonts.monoStyle(
                                      size: 10.5,
                                      color: child.selected
                                          ? primary
                                          : palette.mutedText,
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
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final zh = widget.zh;
    final query = _search.text.trim().toLowerCase();
    final isMobile = DesktopPlatform.isMobile;
    final size = MediaQuery.sizeOf(context);
    final twoPane =
        !isMobile && size.width >= 600 && _totalChildren > 0 && query.isEmpty;
    final dialogWidth = twoPane
        ? 590.0.clamp(320.0, size.width - 32.0)
        : isMobile
        ? size.width - 24
        : 430.0;
    final maxListHeight = (size.height * (twoPane ? 0.56 : 0.58)).clamp(
      twoPane ? 240.0 : 180.0,
      twoPane ? 440.0 : 460.0,
    );

    // Build visible rows for mobile accordion or global search results.
    final rows = <Widget>[];
    T? firstMatchValue;

    if (!twoPane) {
      if (query.isEmpty) {
        for (var i = 0; i < widget.entries.length; i++) {
          final entry = widget.entries[i];
          final hasChildren = entry.children.isNotEmpty;
          final expanded = hasChildren && _expandedIndices.contains(i);
          rows.add(
            _buildRow(
              context,
              item: entry,
              label: entry.label,
              isMobile: isMobile,
              parentIndex: hasChildren ? i : null,
              hasChildren: hasChildren,
              expanded: expanded,
            ),
          );
          if (expanded) {
            rows.add(
              Container(
                margin: const EdgeInsets.fromLTRB(14, 1, 0, 3),
                padding: const EdgeInsets.only(left: 6),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(color: palette.hairline, width: 1.5),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final child in entry.children)
                      _buildRow(
                        context,
                        item: child,
                        label: child.label,
                        isMobile: isMobile,
                      ),
                  ],
                ),
              ),
            );
          }
        }
      } else {
        for (final entry in widget.entries) {
          final parentMatches = _matches(entry, query);
          final matchingChildren = [
            for (final child in entry.children)
              if (_matches(child, query)) child,
          ];
          if (!parentMatches && matchingChildren.isEmpty) continue;
          firstMatchValue ??= parentMatches
              ? entry.value
              : matchingChildren.first.value;
          if (parentMatches) {
            rows.add(
              _buildRow(
                context,
                item: entry,
                label: entry.searchLabel ?? entry.label,
                isMobile: isMobile,
              ),
            );
          }
          for (final child in matchingChildren) {
            rows.add(
              _buildRow(
                context,
                item: child,
                label: child.searchLabel ?? child.label,
                isMobile: isMobile,
              ),
            );
          }
        }
      }
    }

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: dialogWidth,
          maxHeight: (size.height * 0.80).clamp(240.0, 580.0),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (!twoPane && _totalChildren > 0 && query.isEmpty)
                    IconButton(
                      tooltip: _allExpanded
                          ? (zh ? '全部收起' : 'Collapse all')
                          : (zh ? '展开全部' : 'Expand all'),
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        _allExpanded
                            ? Icons.unfold_less_rounded
                            : Icons.unfold_more_rounded,
                        size: 18,
                      ),
                      onPressed: _toggleAll,
                    ),
                  IconButton(
                    tooltip: zh ? '关闭' : 'Close',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _search,
                autofocus: DesktopPlatform.isDesktop,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (query.isNotEmpty && firstMatchValue != null) {
                    Navigator.pop(context, firstMatchValue);
                  }
                },
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 17),
                  hintText: widget.searchHint,
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: zh ? '清除搜索' : 'Clear search',
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(Icons.clear_rounded, size: 15),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              if (twoPane)
                Flexible(child: _buildTwoPane(context, maxListHeight))
              else
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxListHeight),
                    child: rows.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28),
                            child: Text(
                              widget.emptyLabel,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: palette.mutedText,
                              ),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            primary: false,
                            itemCount: rows.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 2),
                            itemBuilder: (_, index) => rows[index],
                          ),
                  ),
                ),
              if (widget.footerLegend != null &&
                  widget.footerLegend!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    for (final item in widget.footerLegend!)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: item.color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            item.label,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              color: palette.mutedText,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
              if (widget.footerHint != null &&
                  widget.footerHint!.trim().isNotEmpty) ...[
                SizedBox(
                  height:
                      widget.footerLegend != null &&
                          widget.footerLegend!.isNotEmpty
                      ? 5
                      : 8,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 13,
                      color: palette.mutedText,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        widget.footerHint!,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.35,
                          color: palette.mutedText,
                        ),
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
  }
}
