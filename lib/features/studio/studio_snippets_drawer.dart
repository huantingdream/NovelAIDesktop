import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/prompt_models.dart';
import '../../core/theme/app_theme.dart';

/// Payload carried when dragging a snippet (or master+default branches bundle)
/// directly from the Studio drawer onto Positive, Negative, or Character zones.
class DraggedSnippetBundle {
  const DraggedSnippetBundle({required this.title, required this.items});

  final String title;
  final List<Snippet> items;
}

/// Sleek docked Quick-Snippets side drawer right inside Studio.
/// Users can drag any snippet directly onto the Positive, Negative, or Character
/// areas, or single-click to insert immediately.
class StudioSnippetsDrawer extends StatefulWidget {
  const StudioSnippetsDrawer({
    super.key,
    required this.controller,
    required this.onQuickInsert,
    required this.onClose,
  });

  final AppController controller;
  final ValueChanged<List<Snippet>> onQuickInsert;
  final VoidCallback onClose;

  @override
  State<StudioSnippetsDrawer> createState() => _StudioSnippetsDrawerState();
}

class _StudioSnippetsDrawerState extends State<StudioSnippetsDrawer> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCat = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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

    final visible =
        tree.roots.where((s) {
          if (_selectedCat.isNotEmpty && s.category != _selectedCat) {
            return false;
          }
          if (q.isEmpty) return true;
          return s.name.toLowerCase().contains(q) ||
              s.content.toLowerCase().contains(q) ||
              s.category.toLowerCase().contains(q);
        }).toList()..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
        });

    return Material(
      color: palette.panelBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
            child: Row(
              children: [
                Icon(Icons.drag_indicator_rounded, size: 16, color: primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    zh ? '速查词块（直接拖入右侧）' : 'Quick Snippets (Drag to drop)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 16),
                hintText: zh ? '筛选词块...' : 'Filter snippets...',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 30,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                _CatPill(
                  label: zh ? '全部' : 'All',
                  selected: _selectedCat.isEmpty,
                  onTap: () => setState(() => _selectedCat = ''),
                ),
                for (final cat in cats)
                  _CatPill(
                    label: cat.name,
                    selected: _selectedCat == cat.name,
                    onTap: () => setState(() => _selectedCat = cat.name),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(height: 1, color: palette.hairline),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Text(
                      zh ? '无匹配词块' : 'No snippets',
                      style: TextStyle(color: palette.mutedText, fontSize: 12),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(10),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (ctx, idx) {
                      final root = visible[idx];
                      final children =
                          tree.childrenByParent[root.id] ?? const <Snippet>[];
                      final defaults = children
                          .where((ch) => ch.branchDefault)
                          .toList();
                      final bundle = DraggedSnippetBundle(
                        title: root.name,
                        items: [root, ...defaults],
                      );

                      final tile = Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: palette.elevatedBg,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: palette.hairline),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.drag_indicator_rounded,
                                  size: 14,
                                  color: palette.mutedText,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    root.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                ),
                                if (defaults.isNotEmpty)
                                  Text(
                                    '+${defaults.length}',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              root.content,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    fontSize: 11,
                                    color: palette.mutedText,
                                  ),
                            ),
                          ],
                        ),
                      );

                      return Draggable<DraggedSnippetBundle>(
                        data: bundle,
                        feedback: Material(
                          color: Colors.transparent,
                          child: Container(
                            width: 220,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: palette.panelBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: primary, width: 1.5),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.3),
                                  blurRadius: 16,
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.auto_awesome_rounded,
                                  size: 14,
                                  color: primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    bundle.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        childWhenDragging: Opacity(opacity: 0.4, child: tile),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: GestureDetector(
                            onTap: () => widget.onQuickInsert(bundle.items),
                            child: tile,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _CatPill extends StatelessWidget {
  const _CatPill({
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
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? palette.accentSoft : palette.elevatedBg,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: selected ? primary : palette.hairline),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? primary : palette.mutedText,
            ),
          ),
        ),
      ),
    );
  }
}
