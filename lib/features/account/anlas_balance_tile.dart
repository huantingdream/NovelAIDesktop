import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

class AnlasBalanceTile extends StatelessWidget {
  const AnlasBalanceTile({
    super.key,
    required this.total,
    required this.fixed,
    required this.paid,
    required this.zh,
  });

  final int total;
  final int fixed;
  final int paid;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final title = zh ? '总 Anlas 余额' : 'Total Anlas Balance';
    final fixedLabel = zh ? '订阅' : 'Subscription';
    final paidLabel = zh ? '另购' : 'Purchased';
    final ratio = total > 0 ? (fixed / total).clamp(0.0, 1.0) : 0.0;
    final tenths = (ratio * 1000).round();

    String share(int amount, int parts) {
      if (total <= 0) return '—';
      if (amount > 0 && parts == 0) return '<0.1%';
      if (amount < total && parts == 1000) return '>99.9%';
      return '${(parts / 10).toStringAsFixed(parts % 10 == 0 ? 0 : 1)}%';
    }

    final fixedShare = share(fixed, tenths);
    final paidShare = share(paid, 1000 - tenths);
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: [
        '$title $total',
        '$fixedLabel $fixed${total > 0 ? ' ($fixedShare)' : ''}',
        '$paidLabel $paid${total > 0 ? ' ($paidShare)' : ''}',
      ].join(zh ? '，' : ', '),
      child: Container(
        constraints: const BoxConstraints(minHeight: 142),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.accentSoft,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.primary.withValues(alpha: 0.35)),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final diameter = math.min(116.0, box.maxWidth * 0.40);
            final gap = box.maxWidth < 300 ? 12.0 : 20.0;
            final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
            final compact = box.maxWidth - diameter - gap < 200 * scale;

            Widget legend(
              String label,
              Color color,
              int value,
              String percent,
            ) {
              final name = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(2.5),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      style: const TextStyle(fontSize: 12, height: 1.2),
                    ),
                  ),
                ],
              );
              final amount = FittedBox(
                fit: BoxFit.scaleDown,
                child: Text.rich(
                  TextSpan(
                    text: '$value',
                    style: StudioFonts.monoStyle(
                      size: 13,
                      weight: FontWeight.w700,
                      color: colors.onSurface,
                      height: 1.2,
                    ),
                    children: [
                      TextSpan(
                        text: '  $percent',
                        style: StudioFonts.monoStyle(
                          size: 11.5,
                          color: palette.mutedText,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                ),
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    name,
                    Padding(
                      padding: const EdgeInsets.only(left: 15),
                      child: amount,
                    ),
                  ],
                );
              }
              return Row(
                spacing: 8,
                children: [
                  name,
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: amount,
                    ),
                  ),
                ],
              );
            }

            return Row(
              spacing: gap,
              children: [
                SizedBox.square(
                  dimension: diameter,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: CircularProgressIndicator(
                          value: ratio,
                          padding: EdgeInsets.zero,
                          strokeWidth: diameter * 0.1,
                          strokeAlign:
                              CircularProgressIndicator.strokeAlignInside,
                          strokeCap: StrokeCap.butt,
                          trackGap: 0,
                          color: colors.primary,
                          backgroundColor: total > 0 && paid > 0
                              ? colors.secondary
                              : palette.hairline,
                        ),
                      ),
                      SizedBox.square(
                        dimension: diameter * 0.67,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 2,
                            children: [
                              Text(
                                '$total',
                                style: StudioFonts.monoStyle(
                                  size: 22,
                                  weight: FontWeight.w700,
                                  color: colors.primary,
                                  height: 1.1,
                                ),
                              ),
                              Text(
                                'Anlas',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: palette.mutedText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: compact ? 8 : 12,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.bolt_rounded,
                            size: 15,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              title,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ],
                      ),
                      legend(fixedLabel, colors.primary, fixed, fixedShare),
                      legend(paidLabel, colors.secondary, paid, paidShare),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
