import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/constants/app_constants.dart';
import '../../core/platform/desktop_platform.dart';
import '../account/account_usage_page.dart';
import '../gallery/gallery_page.dart';
import '../settings/settings_page.dart';
import '../studio/studio_page.dart';
import '../workshop/workshop_page.dart';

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
          controller.selectDestination(AppDestination.studio),
      SingleActivator(
        LogicalKeyboardKey.digit2,
        meta: isMac,
        control: !isMac,
      ): () =>
          controller.selectDestination(AppDestination.workshop),
      SingleActivator(
        LogicalKeyboardKey.digit3,
        meta: isMac,
        control: !isMac,
      ): () =>
          controller.selectDestination(AppDestination.gallery),
      SingleActivator(
        LogicalKeyboardKey.digit4,
        meta: isMac,
        control: !isMac,
      ): () =>
          controller.selectDestination(AppDestination.account),
      SingleActivator(
        LogicalKeyboardKey.digit5,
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
            final zh = controller.strings.zh;

            return Scaffold(
              body: Row(
                children: [
                  _DesktopSidebar(
                    controller: controller,
                    extended: extended,
                    allowExtended: allowExtended,
                    zh: zh,
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: Column(
                      children: [
                        _DesktopHeaderBar(
                          controller: controller,
                          destination: current,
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
                                StudioPage(controller: controller),
                                WorkshopPage(controller: controller),
                                GalleryPage(controller: controller),
                                AccountUsagePage(controller: controller),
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
    required this.zh,
  });

  final AppController controller;
  final bool extended;
  final bool allowExtended;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return NavigationRail(
      extended: extended,
      minWidth: 74,
      minExtendedWidth: 212,
      selectedIndex: controller.destination.index,
      onDestinationSelected: (index) {
        controller.selectDestination(AppDestination.values[index]);
      },
      leading: Padding(
        padding: EdgeInsets.fromLTRB(
          extended ? 14 : 8,
          14,
          extended ? 14 : 8,
          10,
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
                Icons.auto_awesome_rounded,
                color: colorScheme.onPrimaryContainer,
                size: 20,
              ),
            ),
            if (extended) ...[
              const SizedBox(width: 10),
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
        for (final d in AppDestination.values)
          NavigationRailDestination(
            icon: Icon(d.icon),
            selectedIcon: Icon(d.selectedIcon),
            label: Text(d.label(zh)),
          ),
      ],
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: allowExtended
                ? IconButton(
                    tooltip: extended
                        ? (zh ? '收起侧边栏' : 'Collapse sidebar')
                        : (zh ? '展开侧边栏' : 'Expand sidebar'),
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
    required this.controller,
    required this.destination,
    this.onToggleSidebar,
  });

  final AppController controller;
  final AppDestination destination;
  final VoidCallback? onToggleSidebar;

  @override
  Widget build(BuildContext context) {
    final zh = controller.strings.zh;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final sub = controller.subscription;

    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      color: colorScheme.surfaceContainerLowest,
      child: Row(
        children: [
          if (onToggleSidebar != null) ...[
            IconButton(
              tooltip:
                  '${zh ? '切换侧边栏' : 'Toggle sidebar'} (${DesktopPlatform.primaryModifierLabel}+B)',
              onPressed: onToggleSidebar,
              icon: const Icon(Icons.menu_rounded),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  destination.label(zh),
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  destination.subtitle(zh),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // Account & Anlas status capsule (inspired by novelai-chrome-assistant)
          InkWell(
            onTap: () => controller.selectDestination(AppDestination.account),
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: controller.isLoggedIn
                    ? colorScheme.secondaryContainer
                    : colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    controller.isLoggedIn
                        ? Icons.verified_user_rounded
                        : Icons.login_rounded,
                    size: 14,
                    color: controller.isLoggedIn
                        ? colorScheme.onSecondaryContainer
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    controller.isLoggedIn
                        ? '${sub?.tier.enLabel ?? 'NAI'} · ${sub?.totalAnlas ?? 0} Anlas'
                        : (zh ? '未登录 NovelAI' : 'Not Signed In'),
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: controller.isLoggedIn
                          ? colorScheme.onSecondaryContainer
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: zh ? '切换中 / English' : 'Switch Language',
            onPressed: controller.toggleLanguage,
            icon: Text(
              zh ? '中' : 'EN',
              style: textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip:
                '${zh ? '切换主题' : 'Theme'}: ${zh ? controller.themePreset.zhLabel : controller.themePreset.enLabel}',
            onPressed: controller.cycleThemePreset,
            icon: const Icon(Icons.palette_outlined, size: 20),
          ),
        ],
      ),
    );
  }
}
