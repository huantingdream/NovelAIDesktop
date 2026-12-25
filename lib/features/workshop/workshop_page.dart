import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import 'ai_converter_tab.dart';
import 'presets_tab.dart';
import 'snippets_tab.dart';

class WorkshopPage extends StatefulWidget {
  const WorkshopPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<WorkshopPage> createState() => _WorkshopPageState();
}

class _WorkshopPageState extends State<WorkshopPage> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final zh = widget.controller.strings.zh;
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: colorScheme.surfaceContainerLow,
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              SegmentedButton<int>(
                segments: [
                  ButtonSegment(
                    value: 0,
                    icon: const Icon(Icons.widgets_outlined, size: 16),
                    label: Text(
                      zh
                          ? '词块库 (${widget.controller.snippets.length})'
                          : 'Snippets (${widget.controller.snippets.length})',
                    ),
                  ),
                  ButtonSegment(
                    value: 1,
                    icon: const Icon(Icons.auto_fix_high_outlined, size: 16),
                    label: Text(zh ? 'AI 转提示词' : 'AI Converter'),
                  ),
                  ButtonSegment(
                    value: 2,
                    icon: const Icon(Icons.bookmarks_outlined, size: 16),
                    label: Text(
                      zh
                          ? '整套预设 (${widget.controller.presets.length})'
                          : 'Presets (${widget.controller.presets.length})',
                    ),
                  ),
                ],
                selected: {_tabIndex},
                onSelectionChanged: (s) => setState(() => _tabIndex = s.first),
              ),
              if (widget.controller.canUndoStudio)
                ActionChip(
                  avatar: const Icon(Icons.undo_rounded, size: 16),
                  label: Text(zh ? '撤回上次工坊写入' : 'Undo Last Studio Write'),
                  onPressed: () {
                    widget.controller.undoStudioChange();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          zh ? '已还原创作工坊草稿' : 'Studio draft restored',
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: IndexedStack(
            index: _tabIndex,
            children: [
              SnippetsTab(controller: widget.controller),
              AiConverterTab(controller: widget.controller),
              PresetsTab(controller: widget.controller),
            ],
          ),
        ),
      ],
    );
  }
}
