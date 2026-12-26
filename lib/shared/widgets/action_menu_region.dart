import 'package:material_ui/material_ui.dart';

RelativeRect actionMenuPosition(BuildContext context, Offset? position) {
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  // A lazily built grid or filmstrip may supply a sliver context.
  final anchor = context.findRenderObject();
  final point = position != null
      ? overlay.globalToLocal(position)
      : anchor is RenderBox && anchor.hasSize
      ? anchor.localToGlobal(
          anchor.size.bottomCenter(Offset.zero),
          ancestor: overlay,
        )
      : overlay.size.center(Offset.zero);
  return RelativeRect.fromRect(point & Size.zero, Offset.zero & overlay.size);
}

/// Use the same entries and handlers for a row's context menu and its ⋯ button.
Future<void> showButtonMenuAt<T>(
  BuildContext context,
  Offset position,
  PopupMenuButton<T> button,
) async {
  if (!button.enabled) return;
  final items = button.itemBuilder(context);
  if (items.isEmpty) return;
  button.onOpened?.call();
  final value = await showMenu<T>(
    context: context,
    position: actionMenuPosition(context, position),
    items: items,
    initialValue: button.initialValue,
    shape: button.shape,
    color: button.color,
    elevation: button.elevation,
    constraints: button.constraints,
    surfaceTintColor: button.surfaceTintColor,
    shadowColor: button.shadowColor,
    menuPadding: button.menuPadding,
  );
  if (!context.mounted) return;
  if (value == null) {
    button.onCanceled?.call();
  } else {
    button.onSelected?.call(value);
  }
}

class ActionMenuRegion extends StatefulWidget {
  const ActionMenuRegion({
    super.key,
    required this.builder,
    this.longPress = true,
  });

  final Widget Function(GlobalKey<PopupMenuButtonState<String>> menuKey)
  builder;
  final bool longPress;

  @override
  State<ActionMenuRegion> createState() => _ActionMenuRegionState();
}

class _ActionMenuRegionState extends State<ActionMenuRegion> {
  final _key = GlobalKey<PopupMenuButtonState<String>>();

  void _open(Offset point) {
    final state = _key.currentState;
    if (state != null) showButtonMenuAt(state.context, point, state.widget);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onSecondaryTapUp: (details) => _open(details.globalPosition),
    onLongPressStart: widget.longPress
        ? (details) => _open(details.globalPosition)
        : null,
    child: widget.builder(_key),
  );
}
