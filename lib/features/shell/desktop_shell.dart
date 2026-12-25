import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/constants/app_constants.dart';
import '../../core/platform/desktop_platform.dart';
import '../gallery/gallery_page.dart';
import '../presets/presets_page.dart';
import '../settings/settings_page.dart';
import '../workspace/workspace_page.dart';

class DesktopShell extends StatelessWidget {
  const DesktopShell({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final isMac = DesktopPlatform.isMacOS;
    final shortcuts = <ShortcutActivator, VoidCallback>{
      SingleActivator(
        LogicalKeyboardKey.digit1,
        meta: isMac,
        control: !isMac,
      ): () =>
          controller.selectDestination(AppDestination.workspace),
      SingleActivator(
        LogicalKeyboardKey.digit2,
        meta: isMac,
        control: !isMac,
      ): () =>
          controller.selectDestination(AppDestination.gallery),
      SingleActivator(
        LogicalKeyboardKey.digit3,
        meta: isMac,
        control: !isMac,
      ): () =>
          controller.selectDestination(AppDestination.presets),
      SingleActivator(
        LogicalKeyboardKey.digit4,
        meta: isMac,
        control: !isMac,
      ): () =>
          controller.selectDestination(AppDestination.settings),
      SingleActivator(LogicalKeyboardKey.keyB, meta: isMac, control: !isMac):
          controller.toggleSidebar,
    };

    return CallbackShortcuts(
      bindings: shortcuts,
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final allowExtended =
                constraints.maxWidth >= AppConstants.compactSidebarBreakpoint;
            final extended = allowExtended && controller.sidebarExpanded;
            final colorScheme = Theme.of(context).colorScheme;
            final current = controller.destination;

            return Scaffold(
              body: Row(
                children: [
                  _DesktopSidebar(
                    controller: controller,
                    extended: extended,
                    allowExtended: allowExtended,
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: Column(
                      children: [
                        _DesktopHeaderBar(
                          destination: current,
                          themeMode: controller.themeMode,
                          onCycleTheme: controller.cycleThemeMode,
                          onToggleSidebar: allowExtended
                              ? controller.toggleSidebar
                              : null,
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: ColoredBox(
                            color: colorScheme.surface,
                            child: IndexedStack(
                              index: current.index,
                              children: [
                                const WorkspacePage(),
                                const GalleryPage(),
                                const PresetsPage(),
                                SettingsPage(controller: controller),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.controller,
    required this.extended,
    required this.allowExtended,
  });

  final AppController controller;
  final bool extended;
  final bool allowExtended;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return NavigationRail(
      extended: extended,
      minWidth: 76,
      minExtendedWidth: 224,
      selectedIndex: controller.destination.index,
      onDestinationSelected: (index) {
        controller.selectDestination(AppDestination.values[index]);
      },
      leading: Padding(
        padding: EdgeInsets.fromLTRB(
          extended ? 16 : 8,
          16,
          extended ? 16 : 8,
          12,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.auto_stories_rounded,
                color: colorScheme.onPrimaryContainer,
                size: 20,
              ),
            ),
            if (extended) ...[
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppConstants.appName,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'v${AppConstants.appVersion}',
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      destinations: [
        for (final destination in AppDestination.values)
          NavigationRailDestination(
            icon: Icon(destination.icon),
            selectedIcon: Icon(destination.selectedIcon),
            label: Text(destination.label),
          ),
      ],
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: allowExtended
                ? IconButton(
                    tooltip: extended ? 'Collapse sidebar' : 'Expand sidebar',
                    onPressed: controller.toggleSidebar,
                    icon: Icon(
                      extended
                          ? Icons.keyboard_double_arrow_left_rounded
                          : Icons.keyboard_double_arrow_right_rounded,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

class _DesktopHeaderBar extends StatelessWidget {
  const _DesktopHeaderBar({
    required this.destination,
    required this.themeMode,
    required this.onCycleTheme,
    this.onToggleSidebar,
  });

  final AppDestination destination;
  final ThemeMode themeMode;
  final VoidCallback onCycleTheme;
  final VoidCallback? onToggleSidebar;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    final (themeIcon, themeLabel) = switch (themeMode) {
      ThemeMode.system => (Icons.brightness_auto_outlined, 'System'),
      ThemeMode.light => (Icons.light_mode_outlined, 'Light'),
      ThemeMode.dark => (Icons.dark_mode_outlined, 'Dark'),
    };

    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      color: colorScheme.surfaceContainerLowest,
      child: Row(
        children: [
          if (onToggleSidebar != null) ...[
            IconButton(
              tooltip:
                  'Toggle sidebar (${DesktopPlatform.primaryModifierLabel}+B)',
              onPressed: onToggleSidebar,
              icon: const Icon(Icons.menu_rounded),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  destination.label,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  destination.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              DesktopPlatform.displayName,
              style: textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Theme: $themeLabel (click to switch)',
            onPressed: onCycleTheme,
            icon: Icon(themeIcon),
          ),
        ],
      ),
    );
  }
}
