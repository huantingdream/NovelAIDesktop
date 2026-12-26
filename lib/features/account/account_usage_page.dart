import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/account_models.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/story_models.dart';
import '../../core/services/usage_analytics.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/responsive_pair.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/studio_controls.dart';
import '../../shared/widgets/tier_badge.dart';
import '../../shared/widgets/usage_charts.dart';

class AccountUsagePage extends StatefulWidget {
  const AccountUsagePage({super.key, required this.controller});

  final AppController controller;

  @override
  State<AccountUsagePage> createState() => _AccountUsagePageState();
}

class _AccountUsagePageState extends State<AccountUsagePage> {
  bool _useEmailLogin = false;
  bool _obscureSecret = true;
  int _trendDays = 14; // 7, 14, 30
  bool _trendShowCost = false; // false: Images, true: Anlas
  int _donutTab = 0; // 0: Models, 1: Free vs Paid

  final TextEditingController _tokenCtrl = TextEditingController();
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  late final TextEditingController _customCostCtrl;

  static const List<Color> _chartPalette = [
    Color(0xFF7C8CFF),
    Color(0xFF56C9A8),
    Color(0xFFF0DC9C),
    Color(0xFFE77CA8),
    Color(0xFF5BB7F5),
    Color(0xFFB794F4),
  ];

  @override
  void initState() {
    super.initState();
    _customCostCtrl = TextEditingController(
      text: widget.controller.customEstimateCost.toString(),
    );
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _customCostCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitLogin() async {
    final controller = widget.controller;
    // Keyboard submission can run even while the sign-in button is disabled.
    if (controller.isAuthenticating) return;
    final zh = controller.strings.zh;
    final secret = _useEmailLogin ? _passwordCtrl : _tokenCtrl;
    try {
      if (_useEmailLogin) {
        await controller.loginWithEmailPassword(
          email: _emailCtrl.text,
          password: secret.text,
        );
      } else {
        await controller.loginWithToken(secret.text);
      }
      if (!mounted || !identical(controller, widget.controller)) return;
      secret.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh ? '登录成功，已同步账号订阅与 Anlas 余额' : 'Signed in and synced subscription',
          ),
        ),
      );
    } catch (e) {
      if (!mounted || !identical(controller, widget.controller)) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final sub = c.subscription;
    final palette = StudioPalette.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final insights = UsageAnalytics.buildInsights(c.usageEvents, zh: zh);
    final summary = insights.summary;
    final series = UsageAnalytics.dailySeries(c.usageEvents, days: _trendDays);
    final totalAnlas = sub?.totalAnlas ?? 0;

    final estCostTiers = <({String label, int unit})>[
      if (summary.avgPerPaidImage != null)
        (
          label: zh ? '历史均耗' : 'Avg Paid',
          unit: summary.avgPerPaidImage!.round().clamp(1, 500),
        ),
      (label: '17 Anlas', unit: 17),
      (label: '20 Anlas', unit: 20),
      (label: '28 Anlas', unit: 28),
      (label: zh ? '自定义' : 'Custom', unit: c.customEstimateCost),
    ];

    final donutSlices = _donutTab == 0
        ? insights.modelSlices.asMap().entries.map((e) {
            return (
              label: e.value.label,
              value: e.value.images,
              ratio: e.value.ratio,
              color: _chartPalette[e.key % _chartPalette.length],
            );
          }).toList()
        : [
            if (insights.freeImages > 0)
              (
                label: zh ? 'Opus 免费出图' : 'Opus Free',
                value: insights.freeImages,
                ratio: insights.freeRatio,
                color: const Color(0xFF56C9A8),
              ),
            if (insights.paidImages > 0)
              (
                label: zh ? '付费 Anlas 出图' : 'Paid Anlas',
                value: insights.paidImages,
                ratio: 1.0 - insights.freeRatio,
                color: colorScheme.primary,
              ),
          ];

    final expiresHint = () {
      final exp = sub?.expiresAt;
      if (exp == null) {
        return (sub?.active ?? false)
            ? (zh ? '生效中' : 'Active')
            : (zh ? '未激活' : 'Inactive');
      }
      final daysLeft = exp.difference(DateTime.now()).inDays;
      if (daysLeft >= 0) {
        return zh ? '剩余 $daysLeft 天到期' : '$daysLeft days left';
      }
      return zh ? '已过期' : 'Expired';
    }();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Account Card (Sign-in OR Connected Overview)
          if (!c.isLoggedIn)
            SectionCard(
              title: zh ? '登录 NovelAI 账号' : 'Sign In to NovelAI',
              subtitle: zh ? '支持官方 Persistent API Token（最安全推荐）或邮箱密码本地派生密钥登录' : 'Use Persistent API Token (recommended) or Email + Password (Blake2b + Argon2id)',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: StudioSegment<bool>(
                      items: [
                        (
                          value: false,
                          icon: Icons.key_rounded,
                          label: zh
                              ? 'Persistent API Token（推荐）'
                              : 'Persistent Token',
                        ),
                        (
                          value: true,
                          icon: Icons.mail_outline_rounded,
                          label: zh ? '邮箱 + 密码登录' : 'Email & Password',
                        ),
                      ],
                      selected: _useEmailLogin,
                      onChanged: (v) => setState(() => _useEmailLogin = v),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!_useEmailLogin) ...[
                    Text(
                      zh
                          ? '获取方式：登录 NovelAI 官网 → 右上角 Settings → Account → Get Persistent API Token（以 pst- 开头）。'
                          : 'Get your token in NovelAI Web → Settings → Account → Get Persistent API Token (starts with pst-).',
                      style: textTheme.bodySmall,
                    ),
                    const SizedBox(height: 9),
                    TextField(
                      controller: _tokenCtrl,
                      obscureText: _obscureSecret,
                      decoration: InputDecoration(
                        labelText: 'Persistent API Token',
                        hintText: 'pst-xxxxxxxxxxxxxxxx...',
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscureSecret
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 17,
                          ),
                          onPressed: () =>
                              setState(() => _obscureSecret = !_obscureSecret),
                        ),
                      ),
                      onSubmitted: (_) => _submitLogin(),
                    ),
                  ] else ...[
                    Text(
                      zh
                          ? '密码不会以明文发送，本机使用 NovelAI 官方 Blake2b + Argon2id 算法派生 Access Key 后换取登录令牌。'
                          : 'Your password is never sent in plaintext; Access Key is derived locally via Blake2b + Argon2id.',
                      style: textTheme.bodySmall,
                    ),
                    const SizedBox(height: 9),
                    TextField(
                      controller: _emailCtrl,
                      decoration: InputDecoration(
                        labelText: zh ? 'NovelAI 注册邮箱' : 'Email',
                      ),
                    ),
                    const SizedBox(height: 9),
                    TextField(
                      controller: _passwordCtrl,
                      obscureText: _obscureSecret,
                      decoration: InputDecoration(
                        labelText: zh ? '密码' : 'Password',
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscureSecret
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 17,
                          ),
                          onPressed: () =>
                              setState(() => _obscureSecret = !_obscureSecret),
                        ),
                      ),
                      onSubmitted: (_) => _submitLogin(),
                    ),
                  ],
                  if (c.authError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      c.authError!,
                      style: TextStyle(color: colorScheme.error, fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: c.isAuthenticating ? null : _submitLogin,
                      icon: c.isAuthenticating
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.login_rounded, size: 16),
                      label: Text(
                        c.isAuthenticating
                            ? (zh ? '验证中...' : 'Signing in...')
                            : (zh ? '验证并登录' : 'Verify & Sign In'),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            SectionCard(
              title: zh ? '账号概览与实时余额' : 'Account & Live Balance',
              subtitle: sub?.accountHint ?? 'Persistent API Token',
              trailing: Wrap(
                spacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: c.isAuthenticating
                        ? null
                        : () async {
                            await c.refreshSubscription();
                            if (!context.mounted ||
                                !identical(c, widget.controller)) {
                              return;
                            }
                            final error = c.authError;
                            if (error != null && c.isLoggedIn) {
                              showStudioFeedback(context, error);
                            }
                          },
                    icon: const Icon(Icons.refresh_rounded, size: 15),
                    label: Text(zh ? '刷新余额' : 'Refresh'),
                  ),
                  TextButton.icon(
                    onPressed: c.logout,
                    icon: Icon(
                      Icons.logout_rounded,
                      size: 15,
                      color: colorScheme.error,
                    ),
                    label: Text(
                      zh ? '退出' : 'Sign Out',
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                ],
              ),
              child: ResponsivePair(
                minRowWidth: 550,
                spacing: 10,
                rowAlignment: CrossAxisAlignment.start,
                firstFlex: 3,
                secondFlex: 4,
                first: MembershipTierCard(
                  subscription: sub,
                  expiresHint: expiresHint,
                  zh: zh,
                ),
                second: _AnlasBalanceTile(
                  total: totalAnlas,
                  fixed: sub?.fixedAnlas ?? 0,
                  paid: sub?.purchasedAnlas ?? 0,
                  zh: zh,
                ),
              ),
            ),

          const SizedBox(height: 12),

          // 2. 6-KPI Analytics Hero Grid (always visible — shows synced history even offline!)
          LayoutBuilder(
            builder: (ctx, box) {
              final cols = box.maxWidth >= 1020
                  ? 5
                  : (box.maxWidth >= 680 ? 3 : 2);
              final tileW = (box.maxWidth - (cols - 1) * 10) / cols;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: tileW,
                    child: _KpiTile(
                      label: zh ? '今日出图' : 'Today',
                      value: '${summary.dayImages}',
                      sublabel: zh
                          ? '${summary.dayBatches} 批 · ${summary.dayCost} Anlas'
                          : '${summary.dayBatches} batches · ${summary.dayCost} Anlas',
                      icon: Icons.today_outlined,
                      accent: colorScheme.primary,
                    ),
                  ),
                  SizedBox(
                    width: tileW,
                    child: _KpiTile(
                      label: zh ? '近 7 天出图' : 'Last 7 Days',
                      value: '${insights.last7DaysImages}',
                      sublabel: zh
                          ? '约 ${insights.last7DaysCost} Anlas'
                          : '~${insights.last7DaysCost} Anlas',
                      icon: Icons.date_range_outlined,
                    ),
                  ),
                  SizedBox(
                    width: tileW,
                    child: _KpiTile(
                      label: zh ? '本月出图' : 'This Month',
                      value: '${summary.monthImages}',
                      sublabel: zh
                          ? '${summary.monthBatches} 批 · ${summary.monthCost} Anlas'
                          : '${summary.monthBatches} batches · ${summary.monthCost} Anlas',
                      icon: Icons.calendar_month_outlined,
                    ),
                  ),
                  SizedBox(
                    width: tileW,
                    child: _KpiTile(
                      label: zh ? '累计创作' : 'All Time',
                      value: '${insights.totalImages}',
                      sublabel: zh
                          ? '活跃 ${insights.activeDays} 天 · 连更 ${insights.currentStreakDays} 天'
                          : '${insights.activeDays} active days · ${insights.currentStreakDays}d streak',
                      icon: Icons.auto_awesome_outlined,
                      accent: colorScheme.secondary,
                    ),
                  ),
                  SizedBox(
                    width: tileW,
                    child: _KpiTile(
                      label: zh ? '免费占比 / 付费均耗' : 'Free Ratio / Avg',
                      value: '${(insights.freeRatio * 100).round()}%',
                      sublabel: summary.avgPerPaidImage != null
                          ? (zh
                                ? '付费单张均耗 ${summary.avgPerPaidImage} Anlas'
                                : 'Paid avg ${summary.avgPerPaidImage} Anlas')
                          : (zh
                                ? '峰值日 ${insights.peakDayImages} 张'
                                : 'Peak day ${insights.peakDayImages} imgs'),
                      icon: Icons.savings_outlined,
                    ),
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: 12),

          // 2.5 Integrated Storytelling Stats & NovelAI Text Model Eligibility
          Builder(
            builder: (_) {
              final totalStoryChars = c.stories.fold<int>(
                0,
                (acc, s) =>
                    acc + StoryTextMetrics.analyze(s.content).effectiveChars,
              );
              final totalLore = c.stories.fold<int>(
                0,
                (acc, s) => acc + s.lorebook.length,
              );
              final totalArt = c.stories.fold<int>(
                0,
                (acc, s) => acc + s.illustrations.length,
              );
              bool unlocked(NaiTextModel m) {
                if (sub == null || !sub.active) return false;
                if (m.tierHint == 'Opus') {
                  return sub.tier == SubscriptionTier.opus;
                }
                return sub.tier != SubscriptionTier.paper;
              }

              return SectionCard(
                title: zh
                    ? '故事写文概览与文本模型权益'
                    : 'Storyteller Overview & Text Models',
                subtitle: zh
                    ? '统一汇总故事库创作规模、AI 续写次数，以及当前订阅对应的 NovelAI 写文模型可用状态'
                    : 'Unified story library metrics, continuations, and NovelAI text model access',
                trailing: FilledButton.tonalIcon(
                  onPressed: () {
                    c.setStudioMode(StudioWorkspaceMode.story);
                    c.selectDestination(AppDestination.studio);
                  },
                  icon: const Icon(Icons.auto_stories_outlined, size: 15),
                  label: Text(zh ? '前往写文' : 'Open Story'),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        _MiniStatPill(
                          label: zh ? '故事总数' : 'Stories',
                          value: '${c.stories.length}',
                        ),
                        _MiniStatPill(
                          label: zh ? '累计正文' : 'Total Chars',
                          value: '$totalStoryChars ${zh ? "字" : "chars"}',
                        ),
                        _MiniStatPill(
                          label: zh ? 'AI 续写' : 'Continuations',
                          value: '${c.storyEvents.length} ${zh ? "次" : "runs"}',
                        ),
                        _MiniStatPill(
                          label: zh ? '设定集 / 插图' : 'Lore / Art',
                          value: '$totalLore / $totalArt',
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final m in NaiTextModel.values)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: unlocked(m)
                                  ? const Color(0x1E4ADE80)
                                  : palette.inputBg,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: unlocked(m)
                                    ? const Color(0x664ADE80)
                                    : palette.hairline,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  unlocked(m)
                                      ? Icons.check_circle_rounded
                                      : Icons.lock_outline_rounded,
                                  size: 12,
                                  color: unlocked(m)
                                      ? const Color(0xFF4ADE80)
                                      : palette.mutedText,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    '${m.id} (${m.tierHint})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: StudioFonts.monoStyle(
                                      size: 10.5,
                                      color: unlocked(m)
                                          ? const Color(0xFF4ADE80)
                                          : palette.mutedText,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),

          const SizedBox(height: 12),

          // 3. Interactive Multi-Range Area + Bar Trend Chart
          SectionCard(
            title: zh ? '生图与消耗趋势分析' : 'Generation & Anlas Trend',
            subtitle: zh
                ? '悬停曲线查看每日详细出图数、批次数与估算 Anlas 消耗（包含同步自 Chrome 插件的历史记录）'
                : 'Hover chart points for exact daily images, batches, and Anlas usage',
            trailing: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                StudioSegment<bool>(
                  compact: true,
                  items: [
                    (value: false, label: zh ? '出图张数' : 'Images', icon: null),
                    (value: true, label: zh ? 'Anlas 消耗' : 'Anlas', icon: null),
                  ],
                  selected: _trendShowCost,
                  onChanged: (v) => setState(() => _trendShowCost = v),
                ),
                StudioSegment<int>(
                  compact: true,
                  items: [
                    (value: 7, label: zh ? '7天' : '7D', icon: null),
                    (value: 14, label: zh ? '14天' : '14D', icon: null),
                    (value: 30, label: zh ? '30天' : '30D', icon: null),
                  ],
                  selected: _trendDays,
                  onChanged: (v) => setState(() => _trendDays = v),
                ),
              ],
            ),
            child: UsageTrendChart(
              series: series,
              showCost: _trendShowCost,
              zh: zh,
            ),
          ),

          const SizedBox(height: 12),

          // 4. Side-by-Side Breakdown: Donut Ring (Model / Free-Paid) + 24h Rhythm
          LayoutBuilder(
            builder: (ctx, box) {
              final donutCard = SectionCard(
                title: zh ? '模型与计费构成' : 'Model & Billing Breakdown',
                subtitle: zh
                    ? '按生图张数统计各模型使用占比与免费/付费结构'
                    : 'Share of images by model and free vs paid generation',
                trailing: StudioSegment<int>(
                  compact: true,
                  items: [
                    (value: 0, label: zh ? '按模型' : 'Models', icon: null),
                    (value: 1, label: zh ? '免费/付费' : 'Free/Paid', icon: null),
                  ],
                  selected: _donutTab,
                  onChanged: (v) => setState(() => _donutTab = v),
                ),
                child: UsageDonutChart(
                  slices: donutSlices,
                  centerValue: '${insights.totalImages}',
                  centerLabel: zh ? '总张数' : 'Total',
                ),
              );

              final peakLabel = insights.peakHour != null
                  ? '${insights.peakHour!.toString().padLeft(2, '0')}:00–${((insights.peakHour! + 1) % 24).toString().padLeft(2, '0')}:00'
                  : '-';
              final rhythmCard = SectionCard(
                title: zh ? '24 小时创作节律' : '24-Hour Creation Rhythm',
                subtitle: zh
                    ? '活跃高峰时段：$peakLabel · 日均 ${insights.avgPerActiveDay} 张（活跃日）'
                    : 'Peak hour: $peakLabel · Avg ${insights.avgPerActiveDay} imgs/active day',
                child: HourlyRhythmChart(
                  hourlyCounts: insights.hourlyCounts,
                  zh: zh,
                ),
              );

              if (box.maxWidth >= 880) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: donutCard),
                    const SizedBox(width: 12),
                    Expanded(child: rhythmCard),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [donutCard, const SizedBox(height: 12), rhythmCard],
              );
            },
          ),

          const SizedBox(height: 12),

          // 5. 90-Day GitHub-Style Activity Heatmap + Capacity Forecast
          LayoutBuilder(
            builder: (ctx, box) {
              final heatmapCard = SectionCard(
                title: zh ? '90 天创作热力图' : '90-Day Activity Heatmap',
                subtitle: insights.peakDayKey != null
                    ? (zh
                          ? '单日最高产出：${insights.peakDayKey}（${insights.peakDayImages} 张）'
                          : 'Best day: ${insights.peakDayKey} (${insights.peakDayImages} imgs)')
                    : (zh
                          ? '开始生图或同步 Drive 后自动点亮'
                          : 'Lights up as you generate'),
                child: ActivityHeatmap90Days(
                  days: insights.heatmap91Days,
                  zh: zh,
                ),
              );

              final maxForecast = estCostTiers.fold<int>(
                1,
                (acc, t) => max(acc, totalAnlas ~/ t.unit),
              );
              final forecastCard = SectionCard(
                title: zh ? '可生成张数预测' : 'Remaining Capacity Forecast',
                subtitle: zh
                    ? 'Opus 下 V4.5/V4/V3 标准图（≤1024² · ≤28 步单张）无限免费，V5 享自动恢复免费额度（用尽后扣 Anlas）；超限/多张按余额估算'
                    : 'Opus: V4.5 & older unlimited free, V5 uses recharging free quota (≤1024² @ ≤28 steps)',
                trailing: SizedBox(
                  width: 112,
                  child: TextField(
                    controller: _customCostCtrl,
                    keyboardType: TextInputType.number,
                    style: StudioFonts.monoStyle(
                      size: 11.5,
                      color: colorScheme.onSurface,
                    ),
                    decoration: InputDecoration(
                      labelText: zh ? '自定义单价' : 'Custom',
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v);
                      if (n != null && n > 0) c.setCustomEstimateCost(n);
                    },
                  ),
                ),
                child: Column(
                  children: [
                    for (final tier in estCostTiers) ...[
                      Builder(
                        builder: (_) {
                          final count = totalAnlas ~/ tier.unit;
                          final ratio = maxForecast > 0
                              ? (count / maxForecast).clamp(0.0, 1.0)
                              : 0.0;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 8,
                                  runSpacing: 3,
                                  children: [
                                    Text(
                                      '${tier.label} (${tier.unit} Anlas)',
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    Text(
                                      zh ? '约 $count 张' : '~$count imgs',
                                      style: StudioFonts.monoStyle(
                                        size: 11.5,
                                        weight: FontWeight.w700,
                                        color: colorScheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(3),
                                  child: LinearProgressIndicator(
                                    value: totalAnlas > 0 ? ratio : 0.0,
                                    minHeight: 4.5,
                                    backgroundColor: palette.inputBg,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      colorScheme.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              );

              if (box.maxWidth >= 880) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: heatmapCard),
                    const SizedBox(width: 12),
                    Expanded(flex: 5, child: forecastCard),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  heatmapCard,
                  const SizedBox(height: 12),
                  forecastCard,
                ],
              );
            },
          ),

          if (c.usageEvents.isNotEmpty) ...[
            const SizedBox(height: 12),
            SectionCard(
              title: zh
                  ? '近期出图明细（最近 ${min(15, c.usageEvents.length)} 批）'
                  : 'Recent Batches (Last ${min(15, c.usageEvents.length)})',
              child: Column(
                children: [
                  for (final e in c.usageEvents.take(15))
                    Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 8,
                      ),
                      margin: const EdgeInsets.only(bottom: 4),
                      decoration: BoxDecoration(
                        color: palette.inputBg,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: palette.hairline),
                      ),
                      child: ResponsivePair(
                        minRowWidth: 380,
                        spacing: 5,
                        first: Wrap(
                          spacing: 12,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              DateTime.fromMillisecondsSinceEpoch(e.timestampMs)
                                  .toLocal()
                                  .toString()
                                  .substring(0, 16),
                              style: StudioFonts.monoStyle(
                                size: 11,
                                color: palette.mutedText,
                              ),
                            ),
                            Text(
                              (e.modelId ?? '').isEmpty
                                  ? (zh ? '历史同步记录' : 'Synced batch')
                                  : NaiModel.fromIdOrLabel(e.modelId!)
                                        .shortLabel,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        second: Wrap(
                          spacing: 8,
                          runSpacing: 3,
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: palette.elevatedBg,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                zh ? '${e.count} 张' : '${e.count} imgs',
                                style: StudioFonts.monoStyle(size: 10.5),
                              ),
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(minWidth: 86),
                              child: Text(
                                (e.cost ?? 0) == 0
                                    ? (NaiModel.fromIdOrLabel(e.modelId ?? '')
                                                  .opusFreePolicy ==
                                              OpusFreePolicy.rechargingQuota
                                          ? (zh ? 'V5 免费额度' : 'V5 Quota')
                                          : (zh ? 'Opus 无限免费' : 'Opus Free'))
                                    : '-${e.cost} Anlas',
                                textAlign: TextAlign.right,
                                style: StudioFonts.monoStyle(
                                  size: 11,
                                  weight: FontWeight.w600,
                                  color: (e.cost ?? 0) == 0
                                      ? (NaiModel.fromIdOrLabel(e.modelId ?? '')
                                                    .opusFreePolicy ==
                                                OpusFreePolicy.rechargingQuota
                                            ? const Color(0xFFF59E0B)
                                            : const Color(0xFF56C9A8))
                                      : colorScheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    required this.sublabel,
    required this.icon,
    this.accent,
  });

  final String label;
  final String value;
  final String sublabel;
  final IconData icon;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final fg = accent ?? Theme.of(context).colorScheme.onSurface;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.panelBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13.5, color: accent ?? palette.mutedText),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: palette.mutedText),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: StudioFonts.monoStyle(
                size: 19,
                weight: FontWeight.w700,
                color: fg,
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sublabel,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: palette.mutedText),
          ),
        ],
      ),
    );
  }
}

class _AnlasBalanceTile extends StatelessWidget {
  const _AnlasBalanceTile({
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
    final cs = Theme.of(context).colorScheme;
    final fixedRatio = total > 0 ? (fixed / total).clamp(0.0, 1.0) : 0.0;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.accentSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 3,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bolt_rounded, size: 14, color: cs.primary),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        zh ? '总 Anlas 余额' : 'Total Anlas Balance',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.mutedText,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  zh ? '订阅 $fixed + 另购 $paid' : 'Sub $fixed + Paid $paid',
                  style: StudioFonts.monoStyle(
                    size: 10.5,
                    color: palette.mutedText,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '$total',
            style: StudioFonts.monoStyle(
              size: 19,
              weight: FontWeight.w700,
              color: cs.primary,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: Row(
              children: [
                if (fixed > 0)
                  Expanded(
                    flex: max(1, (fixedRatio * 100).round()),
                    child: Container(height: 5, color: cs.primary),
                  ),
                if (paid > 0)
                  Expanded(
                    flex: max(1, ((1 - fixedRatio) * 100).round()),
                    child: Container(height: 5, color: cs.secondary),
                  ),
                if (total == 0)
                  Expanded(
                    child: Container(height: 5, color: palette.hairline),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniStatPill extends StatelessWidget {
  const _MiniStatPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.inputBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: palette.mutedText)),
          const SizedBox(width: 7),
          Text(
            value,
            style: StudioFonts.monoStyle(
              size: 12,
              weight: FontWeight.w700,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
