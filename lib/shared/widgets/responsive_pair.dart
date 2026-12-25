import 'package:material_ui/material_ui.dart';

/// Keeps adjacent details and controls together until the available width
/// would squeeze the text. A zero flex uses the child's natural row width.
class ResponsivePair extends StatelessWidget {
  const ResponsivePair({
    super.key,
    required this.first,
    required this.second,
    required this.minRowWidth,
    this.firstFlex = 1,
    this.secondFlex = 0,
    this.spacing = 8,
    this.rowAlignment = CrossAxisAlignment.center,
  });

  final Widget first;
  final Widget second;
  final double minRowWidth;
  final int firstFlex;
  final int secondFlex;
  final double spacing;
  final CrossAxisAlignment rowAlignment;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    return LayoutBuilder(
      builder: (_, box) {
        if (box.maxWidth < minRowWidth * scale.clamp(1.0, double.infinity)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: spacing,
            children: [first, second],
          );
        }
        return Row(
          crossAxisAlignment: rowAlignment,
          spacing: spacing,
          children: [
            if (firstFlex == 0)
              first
            else
              Expanded(flex: firstFlex, child: first),
            if (secondFlex == 0)
              second
            else
              Expanded(flex: secondFlex, child: second),
          ],
        );
      },
    );
  }
}
