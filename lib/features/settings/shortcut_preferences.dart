import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/shortcut_bindings.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/responsive_pair.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/studio_controls.dart';

class ShortcutPreferences extends StatelessWidget {
  const ShortcutPreferences({super.key, required this.controller});

  final AppController controller;

  void _assign(BuildContext context, ShortcutAction action, String candidate) {
    final zh = controller.strings.zh;
    final bindings = ShortcutBindings(controller.workflow.shortcuts);
    final conflict = bindings.conflict(action, candidate);
    if (conflict != null) {
      showStudioFeedback(
        context,
        zh
            ? '该组合已用于「${conflict.zh}」，请先修改它。'
            : 'Already assigned to “${conflict.en}”. Change that shortcut first.',
      );
      return;
    }
    final next = ShortcutBindings.sanitize({
      ...bindings.overrides,
      action.name: candidate,
    });
    controller.updateWorkflow(controller.workflow.copyWith(shortcuts: next));
  }

  Future<void> _record(BuildContext context, ShortcutAction action) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (_) => _Recorder(
        action: action,
        bindings: ShortcutBindings(controller.workflow.shortcuts),
        zh: controller.strings.zh,
      ),
    );
    if (choice != null && context.mounted) _assign(context, action, choice);
  }

  @override
  Widget build(BuildContext context) {
    if (!DesktopPlatform.isDesktop) return const SizedBox.shrink();
    final zh = controller.strings.zh;
    final bindings = ShortcutBindings(controller.workflow.shortcuts);
    final mod = DesktopPlatform.primaryModifierLabel;
    return SectionCard(
      title: zh ? '自定义快捷键' : 'Keyboard shortcuts',
      subtitle: zh ? '点击组合键进行录制。主修饰键会自动切换为 macOS 的 ⌘ 或 Windows 的 Ctrl。' : 'Click a shortcut to record it. The primary modifier follows your system, ⌘ on macOS and Ctrl on Windows.',
      trailing: TextButton.icon(
        onPressed: bindings.overrides.isEmpty
            ? null
            : () => controller.updateWorkflow(
                controller.workflow.copyWith(shortcuts: const {}),
              ),
        icon: const Icon(Icons.restore_rounded, size: 16),
        label: Text(zh ? '重置全部快捷键' : 'Reset all shortcuts'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          for (final action in ShortcutAction.values)
            ResponsivePair(
              minRowWidth: 440,
              first: Text(
                action.label(zh),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              second: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    key: ValueKey('shortcut-${action.name}'),
                    onPressed: () => _record(context, action),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: StudioPalette.of(context).inputBg,
                      side: BorderSide(
                        color: StudioPalette.of(context).hairline,
                      ),
                    ),
                    child: Text(
                      bindings.label(action),
                      style: StudioFonts.monoStyle(
                        size: 11.5,
                        weight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('reset-shortcut-${action.name}'),
                    tooltip: zh
                        ? '恢复为 $mod + ${action.key}'
                        : 'Reset to $mod + ${action.key}',
                    onPressed: bindings.overrides.containsKey(action.name)
                        ? () => _assign(context, action, action.original)
                        : null,
                    icon: const Icon(Icons.restore_rounded, size: 16),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Recorder extends StatefulWidget {
  const _Recorder({
    required this.action,
    required this.bindings,
    required this.zh,
  });

  final ShortcutAction action;
  final ShortcutBindings bindings;
  final bool zh;

  @override
  State<_Recorder> createState() => _RecorderState();
}

class _RecorderState extends State<_Recorder> {
  String? _candidate;
  String? _error;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.synthesized) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.pop(context);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab ||
        key == LogicalKeyboardKey.enter &&
            !keyboard.isControlPressed &&
            !keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (const [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.controlRight,
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.metaRight,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.altRight,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.shiftRight,
    ].contains(key)) {
      return KeyEventResult.handled;
    }
    final value = ShortcutBindings.capture(key, keyboard);
    final conflict = value == null
        ? null
        : widget.bindings.conflict(widget.action, value);
    setState(() {
      _candidate = value;
      _error = value == null
          ? (widget.zh
                ? '组合无效或已为编辑、系统操作保留。'
                : 'Invalid combination or reserved for editing or system actions.')
          : conflict == null
          ? null
          : (widget.zh
                ? '已用于「${conflict.zh}」，请换一个组合。'
                : 'Already assigned to “${conflict.en}”. Try another combination.');
    });
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    final mod = DesktopPlatform.primaryModifierLabel;
    final alt = DesktopPlatform.isMacOS ? '⌥' : 'Alt';
    final valid = _error == null && _candidate != null;
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: AlertDialog(
        title: Text(widget.action.label(zh)),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text(
                zh
                    ? '按住 $mod，再按字母、数字、Enter 或 F1–F12。可以同时按 Shift 或 $alt。按 Esc 取消。'
                    : 'Hold $mod and press a letter, number, Enter or F1–F12. Add Shift or $alt if needed. Press Esc to cancel.',
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 16,
                ),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: StudioPalette.of(context).elevatedBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _candidate == null
                        ? StudioPalette.of(context).hairline
                        : (valid
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.error),
                  ),
                ),
                child: Text(
                  _candidate == null
                      ? (zh ? '等待按键…' : 'Listening…')
                      : ShortcutBindings.display(_candidate!),
                  style: StudioFonts.monoStyle(
                    size: 18,
                    weight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            key: const ValueKey('save-shortcut'),
            onPressed: valid ? () => Navigator.pop(context, _candidate) : null,
            child: Text(zh ? '保存' : 'Save'),
          ),
        ],
      ),
    );
  }
}
