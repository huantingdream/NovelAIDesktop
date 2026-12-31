import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart' show kReleaseMode, listEquals;
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/shortcut_bindings.dart';
import '../../core/models/story_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/window_chrome.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_update_dialog.dart';
import '../../shared/widgets/app_update_tasks.dart';
import '../../shared/widgets/interactive_guide_dialog.dart';
import '../../shared/widgets/sparkle_update.dart';
import '../../shared/widgets/studio_controls.dart';
import '../../shared/widgets/studio_image_picker.dart';
import '../../shared/widgets/tier_badge.dart';
import '../account/account_usage_page.dart';
import '../gallery/gallery_page.dart';
import '../library/library_manager_page.dart';
import '../settings/settings_page.dart';
import '../story/story_studio_page.dart';
import '../studio/draft_recovery_dialog.dart';
import '../studio/studio_page.dart';
import 'drive_sync_indicator.dart';

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell>
    with WidgetsBindingObserver {
  (bool, bool, bool, bool, bool)? _windowPreferences;

  void _configureWindow() {
    if (!DesktopPlatform.isMacOS && !DesktopPlatform.isWindows) return;
    final c = widget.controller;
    final preferences = (
      c.closeToTray,
      c.alwaysShowTrayIcon,
      c.rememberWindow,
      c.startMinimized,
      c.strings.zh,
    );
    if (preferences == _windowPreferences) return;
    _windowPreferences = preferences;
    unawaited(
      WindowChrome.configure(
        closeToTray: c.closeToTray,
        alwaysShowTrayIcon: c.alwaysShowTrayIcon,
        rememberWindow: c.rememberWindow,
        startMinimized: c.startMinimized,
        zh: c.strings.zh,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _configureWindow();
    widget.controller.addListener(_configureWindow);
    WidgetsBinding.instance.addObserver(this);
    if (kReleaseMode || widget.controller.pendingStudioDraft != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await askToRestoreStudioDraft(context, widget.controller);
        if (mounted && kReleaseMode) {
          AppUpdateDialog.check(context, widget.controller, automatic: true);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant DesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_configureWindow);
      widget.controller.addListener(_configureWindow);
    }
    _configureWindow();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_configureWindow);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<AppExitResponse>? _exitRequest;

  @override
  Future<AppExitResponse> didRequestAppExit() =>
      _exitRequest ??= _requestExit().whenComplete(() {
        _exitRequest = null;
      });

  Future<AppExitResponse> _requestExit() async {
    final c = widget.controller;
    final updating = SparkleUpdate.active;
    final alreadyFailed = c.saveFailed;
    final focus = FocusManager.instance;
    final previous = focus.primaryFocus;
    KeyEventResult blockKeys(KeyEvent _) => KeyEventResult.handled;
    // Cover all routes, including editors opened in dialogs. Never wait for
    // a frame here: a hidden tray window may not be producing any frames.
    final barrier = OverlayEntry(
      builder: (_) => Stack(
        children: [
          const ModalBarrier(dismissible: false, color: Color(0x44000000)),
          Center(
            child: CircularProgressIndicator(
              semanticsLabel: c.strings.t('正在保存', 'Saving'),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(barrier);
    focus.addEarlyKeyEventHandler(blockKeys);
    try {
      previous?.unfocus();
      // A final IME commit or a generation already in progress can land
      // after the first snapshot. Retry once, then keep the app open if
      // content is still changing instead of exiting with a stale write.
      for (var pass = 0; pass < 2; pass++) {
        final saving = c.saveNow();
        final stories = c.stories;
        if (!await saving || !mounted) break;
        c.flushStoryEdits?.call();
        if (listEquals(stories, c.stories)) {
          if (updating) {
            // Preserve the recovery checkpoint across a Sparkle restart.
            await c.flushStudioDraft();
            if ((c.draftRecoveryEnabled && c.draftRecoveryFailed) ||
                AppTaskProgress.active(c).isNotEmpty) {
              break;
            }
          } else {
            await c.finishStudioSession();
          }
          return AppExitResponse.exit;
        }
      }
    } finally {
      focus.removeEarlyKeyEventHandler(blockKeys);
      barrier.remove();
      barrier.dispose();
    }
    await WindowChrome.showWindow();
    if (!mounted) return AppExitResponse.cancel;
    if (previous?.context?.mounted == true) previous!.requestFocus();
    if (alreadyFailed && c.saveFailed && !updating) {
      final t = c.strings.t;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t('仍未保存成功', 'Changes are still unsaved')),
          content: Text(
            t(
              '建议先在设置中导出备份。强制退出会丢失未保存的修改，磁盘原存档将保持不变。',
              'Export a backup from Settings first. Quitting now loses unsaved changes and keeps the file on disk.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('放弃修改并退出', 'Discard changes and quit')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('返回', 'Go back')),
            ),
          ],
        ),
      );
      return discard == true ? AppExitResponse.exit : AppExitResponse.cancel;
    }
    return AppExitResponse.cancel;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.controller.setAppBackgrounded(state != AppLifecycleState.resumed);
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      // Detaching can mean the OS reclaimed a view. Only a confirmed exit
      // may remove the pending recovery checkpoint.
      widget.controller.setSubscriptionPollingPaused(true);
      widget.controller.flushPendingPersist();
    }
    if (state == AppLifecycleState.resumed) {
      widget.controller.setSubscriptionPollingPaused(false);
      unawaited(widget.controller.refreshSystemProxy());
    }
  }

  bool _draggingOsFile = false;

  /// True lazy mounting for all destinations & story studio.
  final Set<int> _mountedPages = {0};
  final _imageStudio = GlobalKey<StudioPageState>();
  final _storyStudio = GlobalKey<StoryStudioPageState>();
  bool _mountedStoryStudio = false;

  bool get _droppingInStory =>
      widget.controller.destination == AppDestination.studio &&
      widget.controller.studioMode == StudioWorkspaceMode.story;

  Future<void> _handleOsDrop(DropDoneDetails details) async {
    setState(() => _draggingOsFile = false);
    if (_exitRequest != null) {
      _storyStudio.currentState?.showStoryDrop(null);
      return;
    }
    if (_droppingInStory) {
      await _storyStudio.currentState?.dropStoryPictures(
        details.files,
        details.globalPosition,
      );
      return;
    }
    _storyStudio.currentState?.showStoryDrop(null);
    final first = details.files.firstOrNull;
    if (first != null) {
      final name = first.name.toLowerCase();
      if (name.endsWith('.naiv4vibe') || name.endsWith('.naiv4vibebundle')) {
        try {
          final bytes = await first.readAsBytes();
          if (!mounted) return;
          await importVibes(context, widget.controller, bytes: bytes);
        } catch (_) {
          if (mounted) {
            showStudioFeedback(
              context,
              widget.controller.strings.t('无法读取风格文件', 'Cannot read vibe file'),
            );
          }
        }
        return;
      }
      if (['.jpg', '.jpeg', '.webp'].any(name.endsWith)) {
        await chooseStudioImageUse(
          context,
          widget.controller,
          first.readAsBytes,
        );
        return;
      }
    }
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
      if (!mounted) return;
      final meta = PngMetadataParser.tryParse(bytes);
      if (meta == null) {
        await chooseStudioImageUse(
          context,
          widget.controller,
          () async => bytes,
        );
        return;
      }
      widget.controller.importMetadataToStudio(meta);
      widget.controller.selectDestination(AppDestination.studio);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '已拖入解析「${file.name}」参数并载入创作台'
                : 'Imported metadata from ${file.name} into Studio',
          ),
          persist: false,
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
      builder: (_) => InteractiveGuideDialog(
        zh: widget.controller.strings.zh,
        shortcuts: widget.controller.workflow.shortcuts,
      ),
    );
  }

  Widget _buildPageByIndex(int index) {
    final c = widget.controller;
    return switch (index) {
      0 => _buildCreationHub(c),
      1 => LibraryManagerPage(controller: c),
      2 => GalleryPage(controller: c),
      3 => AccountUsagePage(controller: c),
      _ => SettingsPage(controller: c),
    };
  }

  Widget _buildCreationHub(AppController c) {
    final isStory = c.studioMode == StudioWorkspaceMode.story;
    if (isStory) _mountedStoryStudio = true;
    return Stack(
      fit: StackFit.expand,
      children: [
        _OffstageGatedPage(
          key: const ValueKey('studio-image'),
          active: !isStory,
          builder: (_) => StudioPage(key: _imageStudio, controller: c),
        ),
        if (_mountedStoryStudio)
          _OffstageGatedPage(
            key: const ValueKey('studio-story'),
            active: isStory,
            builder: (_) => StoryStudioPage(key: _storyStudio, controller: c),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        // The shell owns the Scaffold, including notices already visible during a
        // resize. Leave the transparent margins available for clicks underneath.
        final width = MediaQuery.sizeOf(context).width;
        final side = ((width - 368) / 2).clamp(12.0, double.infinity);
        final c = widget.controller;
        // Once a side margin fits the inspector at its widest, the
        // notice can sit beside it. The compact layout has a full-width footer.
        final aboveControls =
            side < StudioPage.maxInspectorWidth &&
            c.destination == AppDestination.studio &&
            c.studioMode == StudioWorkspaceMode.image;
        final bottom = aboveControls
            ? (c.isClientQueueBatchRunning ? 120.0 : 64.0)
            : 14.0;
        return SnackBarTheme(
          data: SnackBarTheme.of(
            context,
          ).copyWith(insetPadding: EdgeInsets.fromLTRB(side, 0, side, bottom)),
          child: _buildWorkspace(context),
        );
      },
    );
  }

  Widget _buildWorkspace(BuildContext context) {
    final c = widget.controller;
    final currentIdx = c.destination.index;
    _mountedPages.add(currentIdx);

    final keys = ShortcutBindings(c.workflow.shortcuts);
    final shortcuts = <ShortcutActivator, VoidCallback>{
      for (final dest in AppDestination.values)
        keys.activator(ShortcutAction.values.byName(dest.name)): () =>
            c.selectDestination(dest),
      keys.activator(ShortcutAction.toggleLibrary): c.toggleLibraryPane,
      keys.activator(ShortcutAction.openSnippets): () {
        c.selectDestination(AppDestination.studio);
        c.setStudioMode(StudioWorkspaceMode.image);
        c.setLibraryTabIndex(0);
      },
      // Focus can still be in the top bar or the navigation rail.
      if (c.destination == AppDestination.studio)
        keys.activator(ShortcutAction.submit): () {
          if (c.studioMode == StudioWorkspaceMode.story) {
            _storyStudio.currentState?.submitShortcut();
          } else {
            _imageStudio.currentState?.submitShortcut();
          }
        },
    };

    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final zh = c.strings.zh;
    final isMobileLayout =
        MediaQuery.sizeOf(context).width < 760 || DesktopPlatform.isMobile;

    final notice = c.saveFailed || c.archivePermissionLost
        ? Material(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    c.saveFailed
                        ? (c.stateConflict
                              ? c.strings.t(
                                  '磁盘存档已变化，已阻止覆盖。请先导出备份，再重新打开。',
                                  'State changed on disk. Export a backup before reopening.',
                                )
                              : c.strings.t(
                                  '本地保存失败，请检查磁盘和权限后重试。',
                                  'Save failed. Check storage and permissions, then retry.',
                                ))
                        : c.strings.t(
                            '存图目录授权已失效，请在设置中重新选择。',
                            'Choose the output folder again in Settings.',
                          ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                      fontSize: 12,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: c.saveFailed && !c.stateConflict
                      ? c.saveNow
                      : () {
                          c.setSettingsTabIndex(c.saveFailed ? 3 : 1);
                          c.selectDestination(AppDestination.settings);
                        },
                  child: Text(
                    c.saveFailed && !c.stateConflict
                        ? c.strings.t('重试', 'Retry')
                        : c.strings.t('设置', 'Settings'),
                  ),
                ),
              ],
            ),
          )
        : null;
    final pageStack = Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < AppDestination.values.length; i++)
          if (_mountedPages.contains(i))
            _LazyAnimatedPage(
              key: ValueKey(i),
              active: currentIdx == i,
              builder: (_) => _buildPageByIndex(i),
            ),
      ],
    );

    if (isMobileLayout) {
      // Landscape keyboards can leave less than 200 logical pixels for
      // the entire page. Keep the active form above the keyboard.
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final hideTopBar =
          keyboard > 0 && MediaQuery.sizeOf(context).height - keyboard < 240;
      return CallbackShortcuts(
        bindings: shortcuts,
        child: Scaffold(
          backgroundColor: palette.canvasBg,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                if (notice != null && !hideTopBar) notice,
                if (!hideTopBar) ...[
                  _MobileTopBar(controller: c, onOpenGuide: _openGuide),
                  Container(height: 1, color: palette.hairline),
                ],
                Expanded(child: pageStack),
              ],
            ),
          ),
          bottomNavigationBar: _MobileBottomNavBar(controller: c),
        ),
      );
    }

    final desktopBody = Stack(
      children: [
        CallbackShortcuts(
          bindings: shortcuts,
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: palette.canvasBg,
              body: Row(
                children: [
                  _SleekIconRail(controller: c, onOpenGuide: _openGuide),
                  Container(width: 1, color: palette.hairline),
                  Expanded(
                    child: Column(
                      children: [
                        _FramelessTopBar(
                          controller: c,
                          onOpenGuide: _openGuide,
                        ),
                        Container(height: 1, color: palette.hairline),
                        ?notice,
                        Expanded(child: pageStack),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Frosted OS File Dropzone Overlay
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
                      horizontal: 36,
                      vertical: 28,
                    ),
                    decoration: BoxDecoration(
                      color: palette.panelBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: primary, width: 1.6),
                      boxShadow: [
                        BoxShadow(
                          color: primary.withValues(alpha: 0.22),
                          blurRadius: 32,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.file_download_outlined,
                          size: 40,
                          color: primary,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          zh
                              ? '松手导入 NovelAI 原图参数'
                              : 'Drop NovelAI PNG to Import Metadata',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          zh ? '自动解析正向/负面提示词、多角色站位、模型、采样器与 Seed' : 'Parses prompts, characters, coords, model, sampler & seed',
                          style: Theme.of(context).textTheme.bodySmall,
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
    );

    return DropTarget(
      onDragEntered: (event) {
        if (_droppingInStory) {
          _storyStudio.currentState?.showStoryDrop(event.globalPosition);
        } else {
          setState(() => _draggingOsFile = true);
        }
      },
      onDragUpdated: (event) {
        if (_droppingInStory) {
          _storyStudio.currentState?.showStoryDrop(event.globalPosition);
        }
      },
      onDragExited: (_) {
        _storyStudio.currentState?.showStoryDrop(null);
        setState(() => _draggingOsFile = false);
      },
      onDragDone: _handleOsDrop,
      child: desktopBody,
    );
  }
}

class _OffstageGatedPage extends StatefulWidget {
  const _OffstageGatedPage({
    super.key,
    required this.active,
    required this.builder,
  });

  final bool active;
  final WidgetBuilder builder;

  @override
  State<_OffstageGatedPage> createState() => _OffstageGatedPageState();
}

class _OffstageGatedPageState extends State<_OffstageGatedPage> {
  Widget? _cached;

  @override
  Widget build(BuildContext context) {
    if (widget.active || _cached == null) {
      _cached = widget.builder(context);
    }
    return Offstage(
      offstage: !widget.active,
      child: TickerMode(enabled: widget.active, child: _cached!),
    );
  }
}

class _LazyAnimatedPage extends StatefulWidget {
  const _LazyAnimatedPage({
    super.key,
    required this.active,
    required this.builder,
  });

  final bool active;
  final WidgetBuilder builder;

  @override
  State<_LazyAnimatedPage> createState() => _LazyAnimatedPageState();
}

class _LazyAnimatedPageState extends State<_LazyAnimatedPage>
    with SingleTickerProviderStateMixin {
  Widget? _cached;
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 170),
    value: 1.0,
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _anim,
    curve: Curves.easeOutCubic,
  );

  @override
  void didUpdateWidget(covariant _LazyAnimatedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) {
      _anim.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.active || _cached == null) {
      _cached = widget.builder(context);
    }
    return Offstage(
      offstage: !widget.active,
      child: TickerMode(
        enabled: widget.active,
        child: AnimatedBuilder(
          animation: _curve,
          builder: (context, child) {
            final t = _curve.value;
            return Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, (1 - t) * 4),
                child: child,
              ),
            );
          },
          child: _cached!,
        ),
      ),
    );
  }
}

/// Fixed 72px macOS-native icon rail: fits traffic lights cleanly above,
/// crisp 54×46 rounded tiles with buttery smooth hover & active states.
class _SleekIconRail extends StatelessWidget {
  const _SleekIconRail({required this.controller, required this.onOpenGuide});

  final AppController controller;
  final VoidCallback onOpenGuide;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final cs = Theme.of(context).colorScheme;
    final zh = controller.strings.zh;
    final isMac = DesktopPlatform.isMacOS;

    return Container(
      width: 72,
      color: palette.sidebarBg,
      child: Column(
        children: [
          // Top draggable window safe-zone hosting macOS traffic lights cleanly
          WindowDragArea(
            child: SizedBox(height: isMac ? 38 : 12, width: double.infinity),
          ),
          // Compact Brand Emblem
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [cs.primary, cs.secondary],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(9),
              boxShadow: [
                BoxShadow(
                  color: cs.primary.withValues(alpha: 0.22),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(
              Icons.auto_awesome_rounded,
              size: 15,
              color: cs.onPrimary,
            ),
          ),
          const SizedBox(height: 16),
          for (final dest in AppDestination.values)
            Tooltip(
              message: ShortcutBindings(controller.workflow.shortcuts)
                  .label(ShortcutAction.values.byName(dest.name)),
              child: _RailTile(
                icon: dest.icon,
                selectedIcon: dest.selectedIcon,
                label: dest.label(zh),
                selected: controller.destination == dest,
                onTap: () => controller.selectDestination(dest),
              ),
            ),
          const Spacer(),
          _RailUtilityIcon(
            icon: Icons.help_outline_rounded,
            tooltip: zh ? '桌面交互与快捷键指南' : 'Guide & Shortcuts',
            onTap: onOpenGuide,
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

class _RailTile extends StatefulWidget {
  const _RailTile({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_RailTile> createState() => _RailTileState();
}

class _RailTileState extends State<_RailTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final onSurface = Theme.of(context).colorScheme.onSurface;

    // Never lerp from `Colors.transparent` (alpha-0 black) -> tinted surface,
    // which causes a mid-frame grey flash on mouse enter/leave.
    final bg = widget.selected
        ? palette.accentSoft
        : (_hovered ? palette.hoverBg : palette.hoverBg.withValues(alpha: 0.0));
    final borderColor = widget.selected
        ? primary.withValues(alpha: 0.28)
        : primary.withValues(alpha: 0.0);
    final iconColor = widget.selected
        ? primary
        : (_hovered ? onSurface : palette.mutedText);
    final labelColor = widget.selected
        ? primary
        : (_hovered ? onSurface : palette.mutedText);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: SizedBox(
        width: 72,
        height: 46,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Crisp left edge active indicator
            Positioned(
              left: 0,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                width: 3,
                height: widget.selected ? 18 : 0,
                decoration: BoxDecoration(
                  color: primary,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(3),
                  ),
                ),
              ),
            ),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap,
                child: Container(
                  width: 56,
                  height: 44,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: borderColor, width: 1),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        widget.selected ? widget.selectedIcon : widget.icon,
                        size: 17,
                        color: iconColor,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: labelColor,
                          height: 1.05,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailUtilityIcon extends StatefulWidget {
  const _RailUtilityIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_RailUtilityIcon> createState() => _RailUtilityIconState();
}

class _RailUtilityIconState extends State<_RailUtilityIcon> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final onSurface = Theme.of(context).colorScheme.onSurface;

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _hovered
                  ? palette.hoverBg
                  : palette.hoverBg.withValues(alpha: 0.0),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              widget.icon,
              size: 17,
              color: _hovered ? onSurface : palette.mutedText,
            ),
          ),
        ),
      ),
    );
  }
}

/// Ultra-clean 42px single frameless draggable top bar.
class _FramelessTopBar extends StatelessWidget {
  const _FramelessTopBar({required this.controller, required this.onOpenGuide});

  final AppController controller;
  final VoidCallback onOpenGuide;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final zh = controller.strings.zh;
    final sub = controller.subscription;
    final dest = controller.destination;
    final toggleKey = ShortcutBindings(controller.workflow.shortcuts)
        .label(ShortcutAction.toggleLibrary);

    final width = MediaQuery.sizeOf(context).width;
    final compactBar = width < 1040;
    final iconsOnly = width < 960;
    final compactActions = width < 1180;
    final showSubtitle = dest != AppDestination.studio && width >= 1080;

    return Container(
      height: 42,
      color: palette.sidebarBg,
      child: Row(
        children: [
          const SizedBox(width: 12),
          if (dest == AppDestination.studio) ...[
            StudioTopPill(
              icon: Icons.palette_outlined,
              label: zh ? '生图' : 'Image',
              active: controller.studioMode == StudioWorkspaceMode.image,
              accent: controller.studioMode == StudioWorkspaceMode.image,
              onTap: () => controller.setStudioMode(StudioWorkspaceMode.image),
            ),
            const SizedBox(width: 4),
            StudioTopPill(
              icon: Icons.auto_stories_outlined,
              label: zh ? '写文' : 'Story',
              active: controller.studioMode == StudioWorkspaceMode.story,
              accent: controller.studioMode == StudioWorkspaceMode.story,
              onTap: () => controller.setStudioMode(StudioWorkspaceMode.story),
            ),
            Container(
              width: 1,
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              color: palette.hairline,
            ),
            if (controller.studioMode == StudioWorkspaceMode.image) ...[
              if (width >= 952) ...[
                StudioTopPill(
                  icon: Icons.view_sidebar_outlined,
                  label: iconsOnly
                      ? null
                      : compactBar
                      ? (zh ? '词库' : 'Lib')
                      : (zh ? '词块与预设' : 'Library'),
                  tooltip: iconsOnly
                      ? '${zh ? '词库' : 'Library'} · $toggleKey'
                      : toggleKey,
                  active: controller.showLibraryPane,
                  onTap: controller.toggleLibraryPane,
                ),
                const SizedBox(width: 5),
                StudioTopPill(
                  icon: Icons.edit_note_rounded,
                  tooltip: zh
                      ? '显示或隐藏提示词与生图参数'
                      : 'Show or hide prompts and parameters',
                  label: iconsOnly
                      ? null
                      : compactBar
                      ? (zh ? '右栏' : 'Panel')
                      : (zh ? '编辑栏' : 'Inspector'),
                  active: controller.showParamsPane,
                  onTap: controller.toggleParamsPane,
                ),
              ],
              if (controller.canUndoStudio) ...[
                const SizedBox(width: 6),
                StudioTopPill(
                  icon: Icons.undo_rounded,
                  label: compactActions ? null : (zh ? '撤回' : 'Undo'),
                  tooltip: (controller.undoLabel ?? '').isNotEmpty
                      ? (zh
                            ? '撤回：${controller.undoLabel}'
                            : 'Undo: ${controller.undoLabel}')
                      : (zh ? '撤回' : 'Undo'),
                  accent: true,
                  onTap: controller.undoStudioChange,
                ),
              ],
            ] else ...[
              StudioTopPill(
                icon: Icons.menu_book_outlined,
                label: iconsOnly
                    ? null
                    : compactBar
                    ? (zh ? '书架' : 'Books')
                    : (zh ? '故事书架' : 'Stories'),
                tooltip: iconsOnly
                    ? '${zh ? '书架' : 'Stories'} · $toggleKey'
                    : toggleKey,
                active: controller.showStoryShelfPane,
                onTap: controller.toggleStoryShelfPane,
              ),
              const SizedBox(width: 5),
              StudioTopPill(
                icon: Icons.tune_rounded,
                tooltip: iconsOnly ? (zh ? '参数栏' : 'Inspector') : null,
                label: iconsOnly
                    ? null
                    : compactBar
                    ? (zh ? '参数' : 'Params')
                    : (zh ? '设定与参数' : 'Inspector'),
                active: controller.showStoryInspectorPane,
                onTap: controller.toggleStoryInspectorPane,
              ),
              if (controller.canUndoStory) ...[
                const SizedBox(width: 6),
                StudioTopPill(
                  icon: Icons.undo_rounded,
                  label: compactActions ? null : (zh ? '撤回' : 'Undo'),
                  tooltip: zh ? '撤回' : 'Undo',
                  accent: true,
                  onTap: controller.undoLastStoryContinuation,
                ),
              ],
              if (controller.canRedoStory) ...[
                const SizedBox(width: 4),
                StudioTopPill(
                  icon: Icons.redo_rounded,
                  label: compactActions ? null : (zh ? '重做' : 'Redo'),
                  tooltip: zh ? '重做' : 'Redo',
                  onTap: controller.redoLastStoryChange,
                ),
              ],
            ],
          ] else
            Text(dest.label(zh), style: Theme.of(context).textTheme.titleSmall),
          // A single flexible region absorbs all remaining width, even
          // when the subtitle is short. Keep the controls pinned to the edge.
          Expanded(
            child: LayoutBuilder(
              builder: (context, room) => Row(
                children: [
                  Expanded(
                    child: WindowDragArea(
                      child: showSubtitle
                          ? Container(
                              alignment: Alignment.centerLeft,
                              padding: const EdgeInsets.only(
                                left: 8,
                                right: 24,
                              ),
                              child: Text(
                                dest.subtitle(zh),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            )
                          : const SizedBox.expand(),
                    ),
                  ),
                  if (room.maxWidth >= 64) ...[
                    DriveSyncIndicator(
                      controller: controller,
                      maxWidth: (room.maxWidth - 32).clamp(0.0, 240.0),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          // Tier-differentiated Account & Anlas capsule (Opus Gold / Scroll Violet / Tablet Cyan / Paper Silver)
          // Keep a drag target even when Story shows both Undo and Redo.
          // The capsule falls back to the tier and balance when constrained.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compactActions ? 180 : 310),
            child: TopBarAccountCapsule(
              isLoggedIn: controller.isLoggedIn,
              subscription: sub,
              showUsage: !controller.subscriptionStale && !compactActions,
              zh: zh,
              onTap: () => controller.selectDestination(AppDestination.account),
            ),
          ),
          const SizedBox(width: 6),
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
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: preset.previewBg,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: preset.previewAccent,
                              width: 2.8,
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
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              zh ? preset.zhDesc : preset.enDesc,
                              style: TextStyle(
                                fontSize: 10.5,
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
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: palette.hairline),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: controller.themePreset.previewAccent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  if (!compactActions) ...[
                    const SizedBox(width: 5),
                    Text(
                      zh
                          ? controller.themePreset.zhLabel.split(' ').last
                          : controller.themePreset.enLabel,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 5),
          StudioTopPill(
            icon: Icons.translate_rounded,
            label: zh ? '中' : 'EN',
            tooltip: zh ? '切换语言' : 'Language',
            onTap: controller.toggleLanguage,
          ),
          const SizedBox(width: 8),
          WindowsCaptionControls(closeToTray: controller.closeToTray, zh: zh),
        ],
      ),
    );
  }
}

/// Compact top bar for Android / iOS / narrow screens.
class _MobileTopBar extends StatelessWidget {
  const _MobileTopBar({required this.controller, required this.onOpenGuide});

  final AppController controller;
  final VoidCallback onOpenGuide;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final zh = controller.strings.zh;
    final dest = controller.destination;

    return Container(
      key: const ValueKey('mobile-top-bar'),
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: palette.sidebarBg,
      child: Row(
        children: [
          if (dest == AppDestination.studio)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.47,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StudioTopPill(
                      icon: Icons.palette_outlined,
                      label: zh ? '生图' : 'Image',
                      active:
                          controller.studioMode == StudioWorkspaceMode.image,
                      accent:
                          controller.studioMode == StudioWorkspaceMode.image,
                      onTap: () =>
                          controller.setStudioMode(StudioWorkspaceMode.image),
                    ),
                    const SizedBox(width: 4),
                    StudioTopPill(
                      icon: Icons.auto_stories_outlined,
                      label: zh ? '写文' : 'Story',
                      active:
                          controller.studioMode == StudioWorkspaceMode.story,
                      accent:
                          controller.studioMode == StudioWorkspaceMode.story,
                      onTap: () =>
                          controller.setStudioMode(StudioWorkspaceMode.story),
                    ),
                  ],
                ),
              ),
            )
          else
            Text(
              dest.label(zh),
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          const SizedBox(width: 4),
          if (dest == AppDestination.studio &&
              (controller.studioMode == StudioWorkspaceMode.image
                  ? controller.canUndoStudio
                  : controller.canUndoStory)) ...[
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              tooltip:
                  controller.studioMode == StudioWorkspaceMode.image &&
                      (controller.undoLabel ?? '').isNotEmpty
                  ? (zh
                        ? '撤回：${controller.undoLabel}'
                        : 'Undo: ${controller.undoLabel}')
                  : (zh ? '撤回' : 'Undo'),
              icon: Icon(
                Icons.undo_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              onPressed: () {
                if (controller.studioMode == StudioWorkspaceMode.image) {
                  controller.undoStudioChange();
                } else {
                  controller.undoLastStoryContinuation();
                }
                showStudioFeedback(context, zh ? '已撤回上一步改动' : 'Undone');
              },
            ),
            const SizedBox(width: 2),
          ],
          if (dest == AppDestination.studio &&
              controller.studioMode == StudioWorkspaceMode.story &&
              controller.canRedoStory) ...[
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              tooltip: zh ? '重做' : 'Redo',
              icon: Icon(
                Icons.redo_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              onPressed: () {
                controller.redoLastStoryChange();
                showStudioFeedback(context, zh ? '已重做上一步改动' : 'Redone');
              },
            ),
            const SizedBox(width: 2),
          ],
          Expanded(
            child: LayoutBuilder(
              builder: (context, room) => Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  // The mode switch and undo buttons can leave very little
                  // space. Reserve the balance and help before adding Drive.
                  if (room.maxWidth >= DriveSyncIndicator.mobileIconSize + 96)
                    DriveSyncIndicator(
                      controller: controller,
                      mobile: true,
                      maxWidth: room.maxWidth >= 460
                          ? 220
                          : DriveSyncIndicator.mobileIconSize,
                    ),
                  Flexible(
                    child: TopBarAccountCapsule(
                      isLoggedIn: controller.isLoggedIn,
                      subscription: controller.subscription,
                      showUsage: !controller.subscriptionStale,
                      zh: zh,
                      onTap: () =>
                          controller.selectDestination(AppDestination.account),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            icon: Icon(
              Icons.help_outline_rounded,
              size: 18,
              color: palette.mutedText,
            ),
            onPressed: onOpenGuide,
          ),
        ],
      ),
    );
  }
}

/// Touch-friendly 5-destination bottom navigation bar for Android & iOS.
class _MobileBottomNavBar extends StatelessWidget {
  const _MobileBottomNavBar({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final dest = controller.destination;

    return Container(
      decoration: BoxDecoration(
        color: palette.sidebarBg,
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              for (final item in AppDestination.values)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => controller.selectDestination(item),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          dest == item ? item.selectedIcon : item.icon,
                          size: 21,
                          color: dest == item ? primary : palette.mutedText,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.label(controller.strings.zh),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: dest == item
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: dest == item ? primary : palette.mutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
