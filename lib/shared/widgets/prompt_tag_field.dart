import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/generation_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/tag_suggestions.dart';
import '../../core/theme/app_theme.dart';

/// A multiline prompt field with suggestions scoped to user edits. Merely
/// focusing a draft or loading an image must never trigger a tag request.
class PromptTagField extends StatefulWidget {
  const PromptTagField({
    super.key,
    required this.app,
    required this.controller,
    required this.minLines,
    required this.maxLines,
    required this.style,
    required this.decoration,
    this.onChanged,
    this.enabled = true,
    this.model,
  });

  final AppController app;
  final TextEditingController controller;
  final int minLines;
  final int maxLines;
  final TextStyle style;
  final InputDecoration decoration;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final NaiModel? model;

  @override
  State<PromptTagField> createState() => _PromptTagFieldState();
}

class _PromptTagFieldState extends State<PromptTagField> {
  final _focus = FocusNode();
  final _highlight = GlobalKey();
  final _layerLink = LayerLink();
  final _overlay = OverlayPortalController();
  bool _navigated = false;
  Timer? _debounce;
  int _serial = 0;
  int _index = 0;
  bool _composing = false;
  List<TagSuggestion> _items = const [];
  (NaiModel, int)? _requestScope;
  (NaiModel, int) get _scope => (
    widget.model ?? widget.app.config.model,
    widget.app.tagSuggestionRevision,
  );
  bool get _available =>
      widget.enabled &&
      _focus.hasFocus &&
      widget.app.tagSuggestionsEnabled &&
      widget.app.isLoggedIn;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
    widget.controller.addListener(_editingValueChanged);
  }

  @override
  void didUpdateWidget(covariant PromptTagField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_editingValueChanged);
      widget.controller.addListener(_editingValueChanged);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.app != widget.app ||
        !_available ||
        (_requestScope != null && _requestScope != _scope)) {
      _composing = false;
      _cancel(rebuild: false, deferOverlayHide: true);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_editingValueChanged);
    _focus.dispose();
    super.dispose();
  }

  void _cancel({bool rebuild = true, bool deferOverlayHide = false}) {
    _debounce?.cancel();
    _serial++;
    _requestScope = null;
    _navigated = false;
    if (_overlay.isShowing) {
      if (deferOverlayHide) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _requestScope == null && _overlay.isShowing) {
            _overlay.hide();
          }
        });
      } else {
        _overlay.hide();
      }
    }
    if (_items.isEmpty) return;
    _items = const [];
    if (rebuild) setState(() {});
  }

  void _focusChanged() {
    if (_focus.hasFocus) return;
    _composing = false;
    _cancel();
  }

  void _editingValueChanged() {
    _cancel();
    // An IME can commit a candidate just by clearing its composing range,
    // without firing TextField.onChanged a second time.
    if (_composing && widget.controller.value.composing.isCollapsed) {
      _composing = false;
      _schedule();
    }
  }

  void _onChanged(String text) {
    _composing = !widget.controller.value.composing.isCollapsed;
    widget.onChanged?.call(text);
    if (!_composing) _schedule();
  }

  void _schedule() {
    if (!_available) return;
    final value = widget.controller.value;
    final fragment = TagFragment.atCursor(value);
    if (fragment == null) return;
    _debounce?.cancel();
    final serial = ++_serial;
    _requestScope = _scope;
    bool current() =>
        mounted &&
        serial == _serial &&
        _available &&
        _requestScope == _scope &&
        widget.controller.value == value;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      if (!current()) return;
      final results = await widget.app.suggestTags(fragment, _scope.$1);
      if (!current() || results.isEmpty) return;
      setState(() {
        _index = 0;
        _navigated = false;
        _items = results;
      });
      if (!_overlay.isShowing && mounted) _overlay.show();
      _reveal();
    });
  }

  void _reveal({bool backwards = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _highlight.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        alignmentPolicy: backwards
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  void _accept(int index) {
    if (!_available || _requestScope != _scope || index >= _items.length) {
      return;
    }
    final value = widget.controller.value;
    final fragment = TagFragment.atCursor(value);
    if (fragment == null) return;
    final next = fragment.replace(value, _items[index].tag);
    _cancel();
    widget.controller.value = next;
    widget.onChanged?.call(next.text);
    _focus.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (_items.isEmpty ||
        !_available ||
        _requestScope != _scope ||
        event is KeyUpEvent ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        !widget.controller.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
      case LogicalKeyboardKey.arrowDown:
        final previous = _index;
        final delta = event.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 1;
        setState(() {
          _index = (_index + delta) % _items.length;
          _navigated = true;
        });
        _reveal(backwards: _index < previous);
      case LogicalKeyboardKey.tab:
        _accept(_index);
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        if (!_navigated) return KeyEventResult.ignored;
        _accept(_index);
      case LogicalKeyboardKey.escape:
        _cancel();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final color = Theme.of(context).colorScheme.primary;
    final zh = widget.app.strings.zh;
    return Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onKeyEvent: _onKey,
      child: OverlayPortal(
        controller: _overlay,
        overlayChildBuilder: (overlayCtx) {
          if (_items.isEmpty) return const SizedBox.shrink();
          final renderBox = context.findRenderObject() as RenderBox?;
          final media = MediaQuery.of(overlayCtx);
          final spaceBelow = renderBox == null
              ? 300.0
              : (media.size.height -
                    media.viewInsets.bottom -
                    renderBox
                        .localToGlobal(Offset(0, renderBox.size.height))
                        .dy);
          final flipUp = spaceBelow < 160.0;
          return CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: flipUp ? Alignment.topLeft : Alignment.bottomLeft,
            followerAnchor: flipUp ? Alignment.bottomLeft : Alignment.topLeft,
            offset: Offset(0, flipUp ? -4 : 4),
            child: Align(
              alignment: flipUp ? Alignment.bottomLeft : Alignment.topLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.min(
                    MediaQuery.sizeOf(overlayCtx).width - 24,
                    560,
                  ),
                ),
                child: Material(
                  color: palette.panelBg,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(9),
                  clipBehavior: Clip.antiAlias,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: palette.hairline),
                    ),
                    child: TextFieldTapRegion(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: SingleChildScrollView(
                              primary: false,
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (var i = 0; i < _items.length; i++)
                                    _chip(i, palette, color, zh),
                                ],
                              ),
                            ),
                          ),
                          if (!DesktopPlatform.isMobile)
                            Tooltip(
                              message: zh
                                  ? '↑↓ 选择，Tab 插入，Esc 收起'
                                  : '↑↓ select, Tab insert, Esc dismiss',
                              child: Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Text(
                                  '↑↓ Tab',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: palette.mutedText,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        child: CompositedTransformTarget(
          link: _layerLink,
          child: TextField(
            focusNode: _focus,
            controller: widget.controller,
            minLines: widget.minLines,
            maxLines: widget.maxLines,
            enabled: widget.enabled,
            decoration: widget.decoration,
            style: widget.style,
            onChanged: _onChanged,
          ),
        ),
      ),
    );
  }

  Widget _chip(int index, StudioPalette palette, Color color, bool zh) {
    final item = _items[index];
    final selected = _index == index;
    final percent = (item.confidence * 100).round();
    final info = zh ? '模型熟悉度 $percent%' : 'Tag knowledge $percent%';
    return Semantics(
      key: selected ? _highlight : null,
      button: true,
      selected: selected,
      child: Tooltip(
        message: item.count > 0 ? '$info · ${item.count}' : info,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => _accept(index),
            child: Container(
              margin: const EdgeInsets.only(right: 5),
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: DesktopPlatform.isMobile ? 10 : 5,
              ),
              decoration: BoxDecoration(
                color: selected ? palette.accentSoft : palette.inputBg,
                border: Border.all(color: selected ? color : palette.hairline),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Row(
                children: [
                  Text(
                    item.tag,
                    style: TextStyle(
                      fontSize: 12,
                      color: selected ? color : null,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Icon(
                    Icons.circle,
                    size: 8,
                    color: color.withValues(alpha: .22 + .78 * item.confidence),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
