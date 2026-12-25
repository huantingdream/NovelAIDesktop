import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import 'ai_converter_tab.dart';
import 'presets_tab.dart';
import 'snippets_tab.dart';

/// Workshop hub controlled by the unified frameless top bar with lazy tab mounting.
class WorkshopPage extends StatefulWidget {
  const WorkshopPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<WorkshopPage> createState() => _WorkshopPageState();
}

class _WorkshopPageState extends State<WorkshopPage> {
  final Set<int> _mountedTabs = {0};

  Widget _buildTab(int index) {
    final c = widget.controller;
    return switch (index) {
      0 => SnippetsTab(controller: c),
      1 => AiConverterTab(controller: c),
      _ => PresetsTab(controller: c),
    };
  }

  @override
  Widget build(BuildContext context) {
    final activeIdx = widget.controller.workshopTabIndex;
    _mountedTabs.add(activeIdx);

    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < 3; i++)
          if (_mountedTabs.contains(i))
            Offstage(
              offstage: activeIdx != i,
              child: TickerMode(
                enabled: activeIdx == i,
                child: TweenAnimationBuilder<double>(
                  key: ValueKey('workshop-$i-${activeIdx == i}'),
                  tween: Tween(begin: activeIdx == i ? 0.0 : 1.0, end: 1.0),
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, child) => Opacity(
                    opacity: t,
                    child: Transform.translate(
                      offset: Offset(0, (1 - t) * 4),
                      child: child,
                    ),
                  ),
                  child: _buildTab(i),
                ),
              ),
            ),
      ],
    );
  }
}
