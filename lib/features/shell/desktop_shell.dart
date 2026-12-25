import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/constants/app_constants.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/png_metadata.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/interactive_guide_dialog.dart';
import '../../shared/widgets/studio_controls.dart';
import '../account/account_usage_page.dart';
import '../gallery/gallery_page.dart';
import '../settings/settings_page.dart';
import '../studio/studio_page.dart';
import '../workshop/workshop_page.dart';

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  bool _draggingOsFile = false;

  /// True lazy mounting: pages are instantiated only when first visited, then
  /// kept alive with TickerMode paused while inactive.
  final Set<int> _mountedPages = {0};

  Future<void> _handleOsDrop(DropDoneDetails details) async {
    setState(() => _draggingOsFile = false);
    final zh = widget.controller.strings.zh;
    final pngFiles = details.files
        .where((f) => f.path.toLowerCase().endsWith('.png'))
        .toList();
    if (pngFiles.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '请拖入 NovelAI 原图 PNG 文件以解析参数'
                : 'Drop a NovelAI PNG file to import metadata',
          ),
        ),
      );
      return;
    }

    try {
      final file = pngFiles.first;
      final bytes = await File(file.path).readAsBytes();
      final meta = PngMetadataParser.parse(bytes);
      widget.controller.importMetadataToStudio(meta);
      widget.controller.selectDestination(AppDestination.studio);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '已拖入解析「${file.name}」参数并载入创作工坊'
                : 'Imported metadata from ${file.name} into Studio',
          ),
          action: SnackBarAction(
            label: zh ? '撤回' : 'Undo',
            onPressed: widget.controller.undoStudioChange,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  void _openGuide() {
    showDialog<void>(
      context: context,
      builder: (_) => InteractiveGuideDialog(zh: widget.controller.strings.zh),
    );
  }

  Widget _buildPageByIndex(int index) {
    final c = widget.controller;
    return switch (index) {
      0 => StudioPage(controller: c),
      1 => WorkshopPage(controller: c),
      2 => GalleryPage(controller: c),
      3 => AccountUsagePage(controller: c),
      _ => SettingsPage(controller: c),
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final currentIdx = c.destination.index;
    _mountedPages.add(currentIdx);

    final isMac = DesktopPlatform.isMacOS;
    final shortcuts = <ShortcutActivator, VoidCallback>{
      SingleActivator(
        LogicalKeyboardKey.digit1,
        meta: isMac,
        control: !isMac,
      ): () =>
          c.selectDestination(AppDestination.studio),
      SingleActivator(
        LogicalKeyboardKey.digit2,
        meta: isMac,
        control: !isMac,
      ): () =>
          c.selectDestination(AppDestination.workshop),
      SingleActivator(
        LogicalKeyboardKey.digit3,
        meta: isMac,
        control: !isMac,
      ): () =>
          c.selectDestination(AppDestination.gallery),
      SingleActivator(
        LogicalKeyboardKey.digit4,
        meta: isMac,
        control: !isMac,
      ): () =>
          c.selectDestination(AppDestination.account),
      SingleActivator(
        LogicalKeyboardKey.digit5,
        meta: isMac,
        control: !isMac,
      ): () =>
          c.selectDestination(AppDestination.settings),
      SingleActivator(LogicalKeyboardKey.keyB, meta: isMac, control: !isMac):
          c.toggleSidebar,
      SingleActivator(
        LogicalKeyboardKey.keyK,
        meta: isMac,
        control: !isMac,
      ): () {
        c.selectDestination(AppDestination.studio);
        c.toggleSnippetsDrawer();
      },
    };

    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final zh = c.strings.zh;

    return DropTarget(
      onDragEntered: (_) => setState(() => _draggingOsFile = true),
      onDragExited: (_) => setState(() => _draggingOsFile = false),
      onDragDone: _handleOsDrop,
      child: Stack(
        children: [
          CallbackShortcuts(
            bindings: shortcuts,
            child: Focus(
              autofocus: true,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final allowExtended =
                      constraints.maxWidth >=
                      AppConstants.compactSidebarBreakpoint;
                  final extended = allowExtended && c.sidebarExpanded;

                  return Scaffold(
                    backgroundColor: palette.canvasBg,
                    body: Row(
                      children: [
                        _FramelessSidebar(
                          controller: c,
                          extended: extended,
                          allowExtended: allowExtended,
                        ),
                        Container(width: 1, color: palette.hairline),
                        Expanded(
                          child: Column(
                            children: [
                              _UnifiedFramelessTopBar(
                                controller: c,
                                onOpenGuide: _openGuide,
                              ),
                              Container(height: 1, color: palette.hairline),
                              Expanded(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    for (var i = 0; i < 5; i++)
                                      if (_mountedPages.contains(i))
                                        _LazyAnimatedPage(
                                          active: currentIdx == i,
                                          child: _buildPageByIndex(i),
                                        ),
                                  ],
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
          ),
          // Frosted OS Dropzone Overlay
          IgnorePointer(
            ignoring: !_draggingOsFile,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 160),
              opacity: _draggingOsFile ? 1.0 : 0.0,
              child: Container(
                color: palette.canvasBg.withValues(alpha: 0.86),
                child: Center(
                  child: AnimatedScale(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutBack,
                    scale: _draggingOsFile ? 1.0 : 0.94,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 38,
                        vertical: 30,
                      ),
                      decoration: BoxDecoration(
                        color: palette.panelBg,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: primary, width: 1.8),
                        boxShadow: [
                          BoxShadow(
                            color: primary.withValues(alpha: 0.25),
                            blurRadius: 36,
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.file_download_outlined,
                            size: 44,
                            color: primary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            zh
                                ? '松手导入 NovelAI 原图参数'
                                : 'Drop NovelAI PNG to Import Metadata',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            zh ? '自动解析正向/负面提示词、多角色站位、模型、采样器与 Seed' : 'Automatically parses prompts, characters, coords, model, sampler & seed',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: palette.mutedText),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Keeps a visited page mounted without losing scroll/edit state while pausing
/// offscreen tickers and providing a crisp 180ms fade + subtle vertical slide.
class _LazyAnimatedPage extends StatelessWidget {
  const _LazyAnimatedPage({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Offstage(
      offstage: !active,
      child: TickerMode(
        enabled: active,
        child: TweenAnimationBuilder<double>(
          key: ValueKey(active),
          tween: Tween(begin: active ? 0.0 : 1.0, end: 1.0),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) {
            return Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, (1 - t) * 5),
                child: child,
              ),
            );
          },
          child: child,
        ),
      ),
    );
  }
}

class _FramelessSidebar extends StatelessWidget {
  const _FramelessSidebar({
    required this.controller,
    required this.extended,
    required this.allowExtended,
  });

  final AppController controller;
  final bool extended;
  final bool allowExtended;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final cs = Theme.of(context).colorScheme;
    final zh = controller.strings.zh;
    final isMac = DesktopPlatform.isMacOS;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      width: extended ? 192 : 66,
      color: palette.sidebarBg,
      child: Column(
        children: [
          // Top draggable window zone (on macOS, native traffic lights float here!)
          DragToMoveArea(
            child: SizedBox(height: isMac ? 40 : 14, width: double.infinity),
          ),
          // Brand Mark
          Padding(
            padding: EdgeInsets.symmetric(horizontal: extended ? 14 : 15),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [cs.primary, cs.secondary],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: [
                      BoxShadow(
                        color: cs.primary.withValues(alpha: 0.25),
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    size: 16,
                    color: cs.onPrimary,
                  ),
                ),
                if (extended) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'NovelAI',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                height: 1.15,
                              ),
                        ),
                        Text(
                          'Studio Desktop',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.mutedText,
                            fontSize: 10,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          for (final dest in AppDestination.values)
            _SidebarNavItem(
              icon: dest.icon,
              selectedIcon: dest.selectedIcon,
              label: dest.label(zh),
              extended: extended,
              selected: controller.destination == dest,
              onTap: () => controller.selectDestination(dest),
            ),
          const Spacer(),
          if (allowExtended)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: controller.toggleSidebar,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.elevatedBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: palette.hairline),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          extended
                              ? Icons.keyboard_double_arrow_left_rounded
                              : Icons.keyboard_double_arrow_right_rounded,
                          size: 15,
                          color: palette.mutedText,
                        ),
                        if (extended) ...[
                          const SizedBox(width: 6),
                          Text(
                            zh ? '收起导航' : 'Collapse',
                            style: TextStyle(
                              fontSize: 11,
                              color: palette.mutedText,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  const _SidebarNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.extended,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool extended;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final onSurface = Theme.of(context).colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      child: Tooltip(
        message: widget.extended ? '' : widget.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              height: 36,
              padding: EdgeInsets.symmetric(
                horizontal: widget.extended ? 10 : 0,
              ),
              decoration: BoxDecoration(
                color: widget.selected
                    ? palette.accentSoft
                    : (_hovered ? palette.hoverBg : Colors.transparent),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                mainAxisAlignment: widget.extended
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  if (widget.extended)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      width: 3,
                      height: widget.selected ? 16 : 0,
                      margin: const EdgeInsets.only(right: 9),
                      decoration: BoxDecoration(
                        color: primary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  Icon(
                    widget.selected ? widget.selectedIcon : widget.icon,
                    size: 17,
                    color: widget.selected
                        ? primary
                        : (_hovered ? onSurface : palette.mutedText),
                  ),
                  if (widget.extended) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: widget.selected
                              ? onSurface
                              : palette.mutedText,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Single unified 44px frameless draggable titlebar — zero stacked double bars!
class _UnifiedFramelessTopBar extends StatelessWidget {
  const _UnifiedFramelessTopBar({
    required this.controller,
    required this.onOpenGuide,
  });

  final AppController controller;
  final VoidCallback onOpenGuide;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final zh = controller.strings.zh;
    final sub = controller.subscription;
    final dest = controller.destination;
    final mod = DesktopPlatform.primaryModifierLabel;

    return Container(
      height: 44,
      color: palette.sidebarBg,
      child: Row(
        children: [
          const SizedBox(width: 12),
          // Contextual left controls based on active workspace
          if (dest == AppDestination.studio) ...[
            StudioTopPill(
              icon: Icons.tune_rounded,
              label: zh ? '参数' : 'Params',
              active: controller.showParamsPane,
              onTap: controller.toggleParamsPane,
            ),
            const SizedBox(width: 5),
            StudioTopPill(
              icon: Icons.drag_indicator_rounded,
              label: zh ? '词块抽屉' : 'Snippets',
              tooltip: '$mod+K',
              active: controller.showSnippetsDrawer,
              onTap: controller.toggleSnippetsDrawer,
            ),
            const SizedBox(width: 8),
            StudioSegment<bool>(
              compact: true,
              items: [
                (
                  value: true,
                  label: zh ? '积木块' : 'Blocks',
                  icon: Icons.view_agenda_outlined,
                ),
                (
                  value: false,
                  label: zh ? '纯文本' : 'Raw',
                  icon: Icons.notes_rounded,
                ),
              ],
              selected: controller.useBlocksMode,
              onChanged: controller.setUseBlocksMode,
            ),
            if (controller.canUndoStudio) ...[
              const SizedBox(width: 8),
              StudioTopPill(
                icon: Icons.undo_rounded,
                label: zh ? '撤回' : 'Undo',
                accent: true,
                onTap: controller.undoStudioChange,
              ),
            ],
          ] else if (dest == AppDestination.workshop) ...[
            StudioSegment<int>(
              compact: true,
              items: [
                (
                  value: 0,
                  label: zh
                      ? '词块库 (${controller.snippets.length})'
                      : 'Snippets (${controller.snippets.length})',
                  icon: Icons.widgets_outlined,
                ),
                (
                  value: 1,
                  label: zh ? 'AI 转提示词' : 'AI Converter',
                  icon: Icons.auto_fix_high_outlined,
                ),
                (
                  value: 2,
                  label: zh
                      ? '整套预设 (${controller.presets.length})'
                      : 'Presets (${controller.presets.length})',
                  icon: Icons.bookmarks_outlined,
                ),
              ],
              selected: controller.workshopTabIndex,
              onChanged: controller.setWorkshopTabIndex,
            ),
          ] else ...[
            Text(
              dest.label(zh),
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
            ),
          ],

          // Flexible draggable titlebar spacer (drag anywhere here to move window!)
          const Expanded(child: DragToMoveArea(child: SizedBox.expand())),

          // Right global utility cluster
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => controller.selectDestination(AppDestination.account),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: controller.isLoggedIn
                      ? palette.accentSoft
                      : palette.elevatedBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: controller.isLoggedIn
                        ? primary.withValues(alpha: 0.4)
                        : palette.hairline,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: controller.isLoggedIn
                            ? const Color(0xFF4ADE80)
                            : palette.mutedText,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      controller.isLoggedIn
                          ? '${sub?.tier.enLabel ?? 'NAI'} · ${sub?.totalAnlas ?? 0} Anlas'
                          : (zh ? '登录 NovelAI' : 'Sign In'),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: controller.isLoggedIn
                            ? primary
                            : palette.mutedText,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 7),
          // 5-Theme Visual Orb Popover
          PopupMenuButton<AppThemePreset>(
            tooltip: zh ? '切换 5 套主题' : 'Switch Theme',
            initialValue: controller.themePreset,
            onSelected: controller.setThemePreset,
            itemBuilder: (ctx) => AppThemePreset.values
                .map(
                  (preset) => PopupMenuItem(
                    value: preset,
                    child: Row(
                      children: [
                        Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: preset.previewBg,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: preset.previewAccent,
                              width: 3,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              zh ? preset.zhLabel : preset.enLabel,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              zh ? preset.zhDesc : preset.enDesc,
                              style: TextStyle(
                                fontSize: 11,
                                color: palette.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: palette.elevatedBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.hairline),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      color: controller.themePreset.previewAccent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    zh
                        ? controller.themePreset.zhLabel.split(' ').last
                        : controller.themePreset.enLabel,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          StudioTopPill(
            icon: Icons.translate_rounded,
            label: zh ? '中' : 'EN',
            tooltip: zh ? '切换中 / English' : 'Switch Language',
            onTap: controller.toggleLanguage,
          ),
          const SizedBox(width: 4),
          StudioTopPill(
            icon: Icons.help_outline_rounded,
            tooltip: zh ? '交互指南与快捷键' : 'Guide & Shortcuts',
            onTap: onOpenGuide,
          ),
          const SizedBox(width: 8),
          const WindowsCaptionControls(),
        ],
      ),
    );
  }
}
