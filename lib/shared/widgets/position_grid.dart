import 'package:material_ui/material_ui.dart';

/// Interactive 5×5 visual character coordinate selector (A1..E5, matching
/// NovelAI V4/V4.5/V5 spatial prompting grid).
class PositionGrid extends StatelessWidget {
  const PositionGrid({
    super.key,
    required this.x,
    required this.y,
    required this.enabled,
    required this.onChanged,
  });

  /// 0..100
  final double x;

  /// 0..100
  final double y;
  final bool enabled;
  final void Function(double x, double y) onChanged;

  static const List<String> _cols = ['A', 'B', 'C', 'D', 'E'];
  static const List<double> _centers = [10, 30, 50, 70, 90];

  int _nearestIndex(double value) {
    var bestIdx = 2;
    var bestDist = 999.0;
    for (var i = 0; i < _centers.length; i++) {
      final d = (value - _centers[i]).abs();
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final activeCol = _nearestIndex(x);
    final activeRow = _nearestIndex(y);

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 145,
            height: 145,
            child: GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5,
                mainAxisSpacing: 3,
                crossAxisSpacing: 3,
              ),
              itemCount: 25,
              itemBuilder: (context, index) {
                final row = index ~/ 5;
                final col = index % 5;
                final selected = row == activeRow && col == activeCol;
                final label = '${_cols[col]}${row + 1}';

                return Material(
                  color: selected
                      ? colorScheme.primary
                      : colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(5),
                  child: InkWell(
                    onTap: enabled
                        ? () => onChanged(_centers[col], _centers[row])
                        : null,
                    borderRadius: BorderRadius.circular(5),
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: selected
                              ? colorScheme.primary
                              : colorScheme.outlineVariant,
                        ),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected
                              ? colorScheme.onPrimary
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${_cols[activeCol]}${activeRow + 1} (${x.round()}%, ${y.round()}%)',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
