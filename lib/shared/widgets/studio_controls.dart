import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/shortcut_bindings.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/window_chrome.dart';
import '../../core/theme/app_theme.dart';

// Keep open menus attached to their original card when sync reorders a list.
int? Function(Key) listIndexById(Iterable<String> ids) {
  final indices = <Key, int>{
    for (final (index, id) in ids.indexed) ValueKey(id): index,
  };
  return (key) => indices[key];
}

/// An editor may still be rebuilding its text fields during the exit animation.
/// Wait for the route to unmount before the caller disposes its controllers.
Future<T?> showEditorDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) async {
  ModalRoute<dynamic>? route;
  final result = await showDialog<T>(
    context: context,
    builder: (ctx) {
      route = ModalRoute.of(ctx);
      return builder(ctx);
    },
  );
  await route?.completed;
  return result;
}

Future<bool> confirmCategoryRemoval(
  BuildContext context, {
  required String name,
  required int count,
  required bool zh,
}) async {
  if (count == 0) return true;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(zh ? '删除分类「$name」？' : 'Delete category “$name”?'),
          content: Text(
            zh
                ? '$count 个词块会保留在「全部」中，分类和子分组归属将清空，换装分支不变。'
                : 'All $count snippets will stay in All, without a category or subgroup. Branches will be preserved.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '删除分类' : 'Delete category'),
            ),
          ],
        ),
      ) ??
      false;
}

void showStudioFeedback(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  Duration? duration,
  bool haptic = true,
  double bottomClearance = 0,
}) {
  if (haptic && DesktopPlatform.isMobile) {
    unawaited(HapticFeedback.selectionClick());
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final hasAction = actionLabel != null && onAction != null;
  messenger.clearSnackBars();
  final width = MediaQuery.sizeOf(context).width;
  final side = ((width - 368) / 2).clamp(14.0, double.infinity);
  messenger.showSnackBar(
    SnackBar(
      content: Text(message, maxLines: 4, overflow: TextOverflow.ellipsis),
      behavior: bottomClearance > 0 ? SnackBarBehavior.floating : null,
      margin: bottomClearance > 0
          ? EdgeInsets.fromLTRB(side, 10, side, bottomClearance + 10)
          : null,
      persist: false,
      duration: duration ?? Duration(milliseconds: hasAction ? 4000 : 2200),
      action: hasAction
          ? SnackBarAction(label: actionLabel, onPressed: onAction)
          : null,
    ),
  );
}

void showDeleteUndo(
  BuildContext context, {
  required String name,
  required bool zh,
  required VoidCallback onUndo,
}) {
  if (DesktopPlatform.isMobile) {
    unawaited(HapticFeedback.mediumImpact());
  }
  showStudioFeedback(
    context,
    zh ? '已删除「$name」' : 'Deleted “$name”',
    actionLabel: zh ? '撤销' : 'Undo',
    onAction: onUndo,
    haptic: false,
  );
}

class StudioParamSlider extends StatelessWidget {
  const StudioParamSlider({
    super.key,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: palette.mutedText),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              valueText,
              style: StudioFonts.monoStyle(
                size: 11.5,
                weight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ],
        ),
        SizedBox(
          height: 24,
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

/// Sleek 34×19 macOS-inspired toggle switch replacing bulky Material switches.
class StudioSwitch extends StatelessWidget {
  const StudioSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final interactive = enabled && onChanged != null;

    return Semantics(
      toggled: value,
      enabled: interactive,
      child: Opacity(
        opacity: interactive ? 1.0 : 0.45,
        child: MouseRegion(
          cursor: interactive
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          child: GestureDetector(
            onTap: interactive ? () => onChanged!(!value) : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              width: 34,
              height: 19,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: value ? primary : palette.hairline,
                borderRadius: BorderRadius.circular(12),
              ),
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 15,
                  height: 15,
                  decoration: BoxDecoration(
                    color: value
                        ? Theme.of(context).colorScheme.onPrimary
                        : Colors.white.withValues(alpha: 0.9),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.2),
                        blurRadius: 3,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact toggle row with label + StudioSwitch.
class StudioSwitchRow extends StatelessWidget {
  const StudioSwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.enabled = true,
  });

  final String label;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final interactive = enabled && onChanged != null;
    return InkWell(
      onTap: interactive ? () => onChanged!(!value) : null,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: interactive ? null : palette.mutedText,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: palette.mutedText, fontSize: 10.5),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            StudioSwitch(
              value: value,
              onChanged: onChanged,
              enabled: interactive,
            ),
          ],
        ),
      ),
    );
  }
}

/// Refined sliding-pill segmented control without clunky checkmarks.
class StudioSegment<T> extends StatelessWidget {
  const StudioSegment({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
    this.compact = false,
  });

  final List<({T value, String label, IconData? icon})> items;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final primary = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: palette.inputBg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.hairline),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: items.map((item) {
            final isSelected = item.value == selected;
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onChanged(item.value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOutCubic,
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 9 : 12,
                    vertical: compact ? 4 : 5,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? (isDark ? palette.hoverBg : palette.panelBg)
                        : (isDark ? palette.hoverBg : palette.panelBg)
                              .withValues(alpha: 0.0),
                    borderRadius: BorderRadius.circular(7),
                    boxShadow: isSelected && !isDark
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.icon != null) ...[
                        Icon(
                          item.icon,
                          size: 13.5,
                          color: isSelected ? primary : palette.mutedText,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        item.label,
                        style: TextStyle(
                          fontSize: compact ? 11.5 : 12,
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: isSelected ? onSurface : palette.mutedText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

/// Hover-reactive translucent pill button for the unified frameless titlebar.
class StudioTopPill extends StatefulWidget {
  const StudioTopPill({
    super.key,
    required this.icon,
    this.label,
    this.active = false,
    this.accent = false,
    this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String? label;
  final bool active;
  final bool accent;
  final String? tooltip;
  final VoidCallback onTap;

  @override
  State<StudioTopPill> createState() => _StudioTopPillState();
}

class _StudioTopPillState extends State<StudioTopPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final onSurface = Theme.of(context).colorScheme.onSurface;

    final fg = widget.active || widget.accent
        ? primary
        : (_hovered ? onSurface : palette.mutedText);

    final pill = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 28,
          padding: EdgeInsets.symmetric(
            horizontal: widget.label == null ? 7 : 9,
          ),
          decoration: BoxDecoration(
            color: widget.active
                ? palette.accentSoft
                : (_hovered
                      ? palette.hoverBg
                      : palette.hoverBg.withValues(alpha: 0.0)),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: widget.active
                  ? primary.withValues(alpha: 0.42)
                  : primary.withValues(alpha: 0.0),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 14.5, color: fg),
              if (widget.label != null) ...[
                const SizedBox(width: 5),
                Text(
                  widget.label!,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: widget.active
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      return Tooltip(message: widget.tooltip!, child: pill);
    }
    return pill;
  }
}

/// Visual aspect-ratio preset card showing a miniature proportional frame.
class AspectRatioTile extends StatefulWidget {
  const AspectRatioTile({
    super.key,
    required this.label,
    required this.width,
    required this.height,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int width;
  final int height;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<AspectRatioTile> createState() => _AspectRatioTileState();
}

class _AspectRatioTileState extends State<AspectRatioTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final ratio = widget.width / widget.height;
    final iconW = ratio >= 1 ? 15.0 : (15.0 * ratio).clamp(8.0, 15.0);
    final iconH = ratio >= 1 ? (15.0 / ratio).clamp(8.0, 15.0) : 15.0;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: widget.selected
                ? palette.accentSoft
                : (_hovered ? palette.hoverBg : palette.inputBg),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: widget.selected
                  ? primary.withValues(alpha: 0.75)
                  : palette.hairline,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: Center(
                  child: Container(
                    width: iconW,
                    height: iconH,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2.5),
                      border: Border.all(
                        color: widget.selected ? primary : palette.mutedText,
                        width: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: widget.selected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: widget.selected
                          ? primary
                          : Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    '${widget.width}×${widget.height}',
                    style: TextStyle(
                      fontSize: 9.5,
                      color: palette.mutedText,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Signature luminous gradient Generate CTA with keycap shortcut badge.
class StudioGenerateButton extends StatefulWidget {
  const StudioGenerateButton({
    super.key,
    this.shortcuts = const {},
    required this.label,
    required this.costBadge,
    required this.loading,
    required this.onTap,
  });

  final String label;
  final Map<String, String> shortcuts;
  final String costBadge;
  final bool loading;
  final VoidCallback onTap;

  @override
  State<StudioGenerateButton> createState() => _StudioGenerateButtonState();
}

class _StudioGenerateButtonState extends State<StudioGenerateButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final submit = ShortcutBindings(widget.shortcuts)
        .label(ShortcutAction.submit, compact: true);

    return MouseRegion(
      cursor: widget.loading
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.loading ? null : widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: widget.loading
                  ? [
                      cs.primary.withValues(alpha: 0.55),
                      cs.secondary.withValues(alpha: 0.55),
                    ]
                  : [cs.primary, Color.lerp(cs.primary, cs.secondary, 0.42)!],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(9),
            boxShadow: [
              BoxShadow(
                color: cs.primary.withValues(alpha: _hovered ? 0.34 : 0.18),
                blurRadius: _hovered ? 14 : 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.loading)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: cs.onPrimary,
                  ),
                )
              else
                Icon(Icons.auto_awesome_rounded, size: 15, color: cs.onPrimary),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  widget.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 5.5,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: cs.onPrimary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  widget.costBadge,
                  style: TextStyle(
                    color: cs.onPrimary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!DesktopPlatform.isMobile) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4.5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: cs.onPrimary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    submit,
                    style: TextStyle(
                      color: cs.onPrimary.withValues(alpha: 0.9),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Custom minimalist window caption controls rendered on Windows only
/// (macOS uses native traffic lights embedded seamlessly in our sidebar).
class WindowsCaptionControls extends StatefulWidget {
  const WindowsCaptionControls({
    super.key,
    required this.closeToTray,
    required this.zh,
  });

  final bool closeToTray;
  final bool zh;

  @override
  State<WindowsCaptionControls> createState() => _WindowsCaptionControlsState();
}

class _WindowsCaptionControlsState extends State<WindowsCaptionControls>
    with WidgetsBindingObserver {
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshState());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    unawaited(_refreshState());
  }

  Future<void> _refreshState() async {
    if (!DesktopPlatform.isWindows) return;
    final maximized = await WindowChrome.isMaximized();
    if (mounted && maximized != _isMaximized) {
      setState(() => _isMaximized = maximized);
    }
  }

  void _minimize() => unawaited(WindowChrome.minimize());

  Future<void> _toggleMaximize() async {
    final next = await WindowChrome.toggleMaximize();
    if (mounted) setState(() => _isMaximized = next);
  }

  void _close() => unawaited(
    widget.closeToTray
        ? WindowChrome.hideToTray(zh: widget.zh)
        : WindowChrome.close(),
  );

  @override
  Widget build(BuildContext context) {
    if (!DesktopPlatform.isWindows) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _WinBtn(icon: Icons.remove_rounded, onTap: _minimize),
        _WinBtn(
          icon: _isMaximized
              ? Icons.filter_none_rounded
              : Icons.crop_square_rounded,
          size: 13,
          onTap: _toggleMaximize,
        ),
        Tooltip(
          message: widget.closeToTray
              ? (widget.zh ? '隐藏到系统托盘' : 'Hide in system tray')
              : (widget.zh ? '退出' : 'Quit'),
          child: _WinBtn(
            icon: Icons.close_rounded,
            isClose: true,
            onTap: _close,
          ),
        ),
      ],
    );
  }
}

class _WinBtn extends StatefulWidget {
  const _WinBtn({
    required this.icon,
    required this.onTap,
    this.isClose = false,
    this.size = 15,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool isClose;
  final double size;

  @override
  State<_WinBtn> createState() => _WinBtnState();
}

class _WinBtnState extends State<_WinBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final bg = _hovered
        ? (widget.isClose ? const Color(0xFFE81123) : palette.hoverBg)
        : (widget.isClose ? const Color(0xFFE81123) : palette.hoverBg)
              .withValues(alpha: 0.0);
    final fg = _hovered && widget.isClose
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          width: 40,
          height: 42,
          color: bg,
          alignment: Alignment.center,
          child: Icon(widget.icon, size: widget.size, color: fg),
        ),
      ),
    );
  }
}

/// Share the file by URI. Android's clipboard and text intents both use Binder.
Future<void> showSavedExportSheet(
  BuildContext context, {
  required String title,
  required String savedPath,
  required String content,
  required String shareSubject,
  required bool zh,
  String? extraNote,
}) async {
  final palette = StudioPalette.of(context);
  final allowCopy = !DesktopPlatform.isAndroid || content.length <= 128 * 1024;
  String? sheetError;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: palette.panelBg,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    size: 20,
                    color: Theme.of(ctx).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(ctx).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.elevatedBg,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: palette.hairline),
                ),
                child: SelectableText(
                  savedPath,
                  style: StudioFonts.monoStyle(
                    size: 11,
                    color: palette.mutedText,
                  ),
                ),
              ),
              if (extraNote != null && extraNote.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  extraNote,
                  style: Theme.of(ctx).textTheme.bodySmall
                      ?.copyWith(color: palette.mutedText),
                ),
              ],
              if (sheetError != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    sheetError!,
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (allowCopy)
                    OutlinedButton.icon(
                      onPressed: () async {
                        try {
                          await Clipboard.setData(ClipboardData(text: content));
                        } on PlatformException {
                          if (ctx.mounted) {
                            setSheetState(
                              () => sheetError = zh
                                  ? '复制失败，请分享文件。'
                                  : 'Copy failed. Share the file instead.',
                            );
                          }
                          return;
                        }
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        if (!context.mounted) return;
                        showStudioFeedback(
                          context,
                          zh
                              ? '已复制导出内容到剪贴板'
                              : 'Copied exported text to clipboard',
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: Text(zh ? '复制全文' : 'Copy Text'),
                    ),
                  FilledButton.icon(
                    onPressed: () async {
                      final shared = await FileTransferService.shareExport(
                        savedPath,
                      );
                      if (!ctx.mounted) return;
                      if (shared) {
                        Navigator.pop(ctx);
                      } else {
                        setSheetState(
                          () => sheetError = zh ? '无法打开系统分享，文件已保存在上方路径。' : 'Could not open sharing. The file is saved at the path above.',
                        );
                      }
                    },
                    icon: const Icon(Icons.ios_share_rounded, size: 16),
                    label: Text(zh ? '系统分享 / 发送' : 'Share'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Dialog letting mobile & desktop users paste JSON or Markdown text directly
/// from the clipboard without relying on system file pickers.
Future<String?> showPasteImportDialog(
  BuildContext context, {
  required String title,
  required String hintText,
  required String confirmLabel,
  required bool zh,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _PasteImportDialog(
      title: title,
      hintText: hintText,
      confirmLabel: confirmLabel,
      zh: zh,
    ),
  );
}

class _PasteImportDialog extends StatefulWidget {
  const _PasteImportDialog({
    required this.title,
    required this.hintText,
    required this.confirmLabel,
    required this.zh,
  });

  final String title;
  final String hintText;
  final String confirmLabel;
  final bool zh;

  @override
  State<_PasteImportDialog> createState() => _PasteImportDialogState();
}

class _PasteImportDialogState extends State<_PasteImportDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Text(widget.title),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    final pasted = data?.text ?? '';
                    if (pasted.isNotEmpty && mounted) {
                      _ctrl.text = pasted;
                    }
                  },
                  icon: const Icon(Icons.content_paste_rounded, size: 15),
                  label: Text(widget.zh ? '一键粘贴剪贴板' : 'Paste from Clipboard'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _ctrl,
                minLines: 6,
                maxLines: 12,
                style: StudioFonts.monoStyle(
                  size: 11.5,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                decoration: InputDecoration(hintText: widget.hintText),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final raw = _ctrl.text.trim();
            if (raw.isEmpty) return;
            Navigator.pop(context, raw);
          },
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
