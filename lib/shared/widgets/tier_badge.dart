import 'package:material_ui/material_ui.dart';

import '../../core/models/account_models.dart';
import '../../core/theme/app_theme.dart';

/// Four-tier visual hierarchy for NovelAI memberships:
/// - Paper  : Subtle neutral silver/slate
/// - Tablet : Crisp cerulean / cyan tint
/// - Scroll : Royal amethyst / violet luminescence
/// - Opus   : Prestigious champagne / obsidian gold gradient with crown emblem
class TierVisualStyle {
  const TierVisualStyle({
    required this.accent,
    required this.foreground,
    required this.border,
    required this.gradient,
    required this.glowColor,
    required this.icon,
    required this.zhTitle,
    required this.enTitle,
    required this.zhPerks,
    required this.enPerks,
    required this.prestigious,
  });

  final Color accent;
  final Color foreground;
  final Color border;
  final List<Color> gradient;
  final Color glowColor;
  final IconData icon;
  final String zhTitle;
  final String enTitle;
  final List<String> zhPerks;
  final List<String> enPerks;
  final bool prestigious;

  String title(bool zh) => zh ? zhTitle : enTitle;
  List<String> perks(bool zh) => zh ? zhPerks : enPerks;

  static TierVisualStyle of(
    SubscriptionTier tier, {
    required bool active,
    required bool isDark,
  }) {
    final effective = active ? tier : SubscriptionTier.paper;
    switch (effective) {
      case SubscriptionTier.opus:
        return TierVisualStyle(
          accent: const Color(0xFFF59E0B),
          foreground: isDark
              ? const Color(0xFFFDE68A)
              : const Color(0xFF92400E),
          border: isDark ? const Color(0xCCF59E0B) : const Color(0xFFD97706),
          gradient: isDark
              ? const [Color(0x36F59E0B), Color(0x1FFDE68A), Color(0x2EB45309)]
              : const [Color(0x33FEF3C7), Color(0x55FDE68A), Color(0x33F59E0B)],
          glowColor: const Color(0x55F59E0B),
          icon: Icons.workspace_premium_rounded,
          zhTitle: 'Opus 尊享会员',
          enTitle: 'Opus Prestige',
          zhPerks: const [
            'V4.5及以下无限免费',
            'V5 享自动恢复免费额度',
            'Xialong、GLM-4.6 与 Erato',
            '10,000 月度 Anlas',
          ],
          enPerks: const [
            'Unlimited V4.5 & Older',
            'V5 Recharging Quota',
            'Xialong, GLM-4.6 and Erato',
            '10,000 Monthly Anlas',
          ],
          prestigious: true,
        );
      case SubscriptionTier.scroll:
        return TierVisualStyle(
          accent: const Color(0xFFA855F7),
          foreground: isDark
              ? const Color(0xFFE9D5FF)
              : const Color(0xFF6B21A8),
          border: isDark ? const Color(0xB3A855F7) : const Color(0xFF9333EA),
          gradient: isDark
              ? const [Color(0x2EA855F7), Color(0x1EC084FC)]
              : const [Color(0x28F3E8FF), Color(0x38DDD6FE)],
          glowColor: const Color(0x3DA855F7),
          icon: Icons.stars_rounded,
          zhTitle: 'Scroll 高级会员',
          enTitle: 'Scroll Tier',
          zhPerks: const ['Kayra 写文', '1,000 月度 Anlas'],
          enPerks: const ['Kayra Story', '1,000 Monthly Anlas'],
          prestigious: true,
        );
      case SubscriptionTier.tablet:
        return TierVisualStyle(
          accent: const Color(0xFF06B6D4),
          foreground: isDark
              ? const Color(0xFFA5F3FC)
              : const Color(0xFF0E7490),
          border: isDark ? const Color(0x9922D3EE) : const Color(0xFF0891B2),
          gradient: isDark
              ? const [Color(0x2606B6D4), Color(0x1622D3EE)]
              : const [Color(0x22CFFAFE), Color(0x33A5F3FC)],
          glowColor: const Color(0x2E06B6D4),
          icon: Icons.auto_awesome_rounded,
          zhTitle: 'Tablet 进阶会员',
          enTitle: 'Tablet Tier',
          zhPerks: const ['Kayra 写文', '1,000 月度 Anlas'],
          enPerks: const ['Kayra Story', '1,000 Monthly Anlas'],
          prestigious: false,
        );
      case SubscriptionTier.paper:
        return TierVisualStyle(
          accent: const Color(0xFF94A3B8),
          foreground: isDark
              ? const Color(0xFFCBD5E1)
              : const Color(0xFF475569),
          border: isDark ? const Color(0x4494A3B8) : const Color(0x6694A3B8),
          gradient: isDark
              ? const [Color(0x1494A3B8), Color(0x0A94A3B8)]
              : const [Color(0x14E2E8F0), Color(0x1ECBD5E1)],
          glowColor: const Color(0x00000000),
          icon: Icons.person_outline_rounded,
          zhTitle: 'Paper 免费版',
          enTitle: 'Paper (Free)',
          zhPerks: const ['按 Anlas 付费生图'],
          enPerks: const ['Pay-as-you-go Anlas'],
          prestigious: false,
        );
    }
  }
}

/// Top-bar account & Anlas capsule that visually escalates with subscription tier.
class TopBarAccountCapsule extends StatefulWidget {
  const TopBarAccountCapsule({
    super.key,
    required this.isLoggedIn,
    required this.subscription,
    required this.zh,
    required this.onTap,
    this.showUsage = false,
  });

  final bool isLoggedIn;
  final AccountSubscription? subscription;
  final bool zh;
  final VoidCallback onTap;
  final bool showUsage;

  @override
  State<TopBarAccountCapsule> createState() => _TopBarAccountCapsuleState();
}

class _TopBarAccountCapsuleState extends State<TopBarAccountCapsule> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sub = widget.subscription;

    if (!widget.isLoggedIn) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _hovered ? palette.hoverBg : palette.elevatedBg,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: palette.hairline),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: palette.mutedText,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      widget.zh ? '登录账号' : 'Sign In',
                      style: StudioFonts.monoStyle(
                        size: 11,
                        weight: FontWeight.w500,
                        color: palette.mutedText,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final tier = sub?.tier ?? SubscriptionTier.paper;
    final active = sub?.active ?? false;
    final style = TierVisualStyle.of(tier, active: active, isDark: isDark);
    final isOpus = active && tier == SubscriptionTier.opus;
    final balance = sub?.totalAnlas ?? 0;
    final usage = isOpus && widget.showUsage ? sub?.usage : null;
    final quota = usage == null
        ? ''
        : usage.isNegative
        ? (widget.zh ? ' · V5 暂不可用' : ' · V5 unavailable')
        : ' · V5 ${usage.percent}%${usage.purchasedPercent > 0 ? ' + ${usage.purchasedPercent}%' : ''}';
    final label = '${tier.enLabel}${isOpus ? " ★" : ""} · $balance Anlas$quota';
    final labelStyle = StudioFonts.monoStyle(
      size: 11,
      weight: style.prestigious ? FontWeight.w700 : FontWeight.w500,
      color: style.foreground,
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: style.gradient,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered ? style.accent : style.border,
              width: isOpus ? 1.25 : 1.0,
            ),
            boxShadow: style.prestigious
                ? [
                    BoxShadow(
                      color: style.glowColor.withValues(
                        alpha: _hovered ? 0.45 : 0.25,
                      ),
                      blurRadius: isOpus ? 10 : 7,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(style.icon, size: 13.5, color: style.accent),
              const SizedBox(width: 5),
              Flexible(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Keep the tier and the exact balance readable on phones.
                    final compact =
                        constraints.hasBoundedWidth &&
                        TextPainter.computeWidth(
                              text: TextSpan(text: label, style: labelStyle),
                              textDirection: Directionality.of(context),
                              textScaler: MediaQuery.textScalerOf(context),
                            ) >
                            constraints.maxWidth;
                    return FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        compact ? '${tier.enLabel} · $balance' : label,
                        semanticsLabel: label,
                        maxLines: 1,
                        style: labelStyle,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Prominent prestigious tier card used on the Account & Usage page.
class MembershipTierCard extends StatelessWidget {
  const MembershipTierCard({
    super.key,
    required this.subscription,
    required this.expiresHint,
    required this.zh,
  });

  final AccountSubscription? subscription;
  final String expiresHint;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = StudioPalette.of(context);
    final tier = subscription?.tier ?? SubscriptionTier.paper;
    final active = subscription?.active ?? false;
    final style = TierVisualStyle.of(tier, active: active, isDark: isDark);
    final isOpus = active && tier == SubscriptionTier.opus;
    final contextTokens = subscription?.perks?.contextTokens;
    final perks = [
      ...style.perks(zh),
      if (contextTokens != null)
        zh
            ? '通用上下文 $contextTokens tokens'
            : '$contextTokens general context tokens',
    ];

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: style.gradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: style.border, width: isOpus ? 1.5 : 1.1),
        boxShadow: style.prestigious
            ? [
                BoxShadow(
                  color: style.glowColor.withValues(alpha: 0.24),
                  blurRadius: isOpus ? 16 : 10,
                  offset: const Offset(0, 3),
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: style.accent.withValues(alpha: isDark ? 0.22 : 0.16),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: style.accent.withValues(alpha: 0.45),
                  ),
                ),
                child: Icon(style.icon, size: 16, color: style.accent),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      zh ? '会员等级' : 'Membership Tier',
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: palette.mutedText, fontSize: 10.5),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        style.title(zh),
                        maxLines: 1,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: style.foreground,
                              letterSpacing: isOpus ? 0.3 : 0,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
              if (active && tier != SubscriptionTier.paper) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: style.accent.withValues(alpha: isDark ? 0.24 : 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: style.accent.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    isOpus
                        ? (zh ? '旗舰尊享' : 'FLAGSHIP')
                        : (zh ? '生效中' : 'ACTIVE'),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: style.foreground,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            expiresHint,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: palette.mutedText),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final perk in perks)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: palette.panelBg.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: style.border.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    perk,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                      color: style.foreground,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
