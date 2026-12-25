import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/services/usage_analytics.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/studio_controls.dart';

class AccountUsagePage extends StatefulWidget {
  const AccountUsagePage({super.key, required this.controller});

  final AppController controller;

  @override
  State<AccountUsagePage> createState() => _AccountUsagePageState();
}

class _AccountUsagePageState extends State<AccountUsagePage> {
  bool _useEmailLogin = false;
  bool _obscureSecret = true;
  final TextEditingController _tokenCtrl = TextEditingController();
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  late final TextEditingController _customCostCtrl;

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
    final zh = widget.controller.strings.zh;
    try {
      if (_useEmailLogin) {
        await widget.controller.loginWithEmailPassword(
          email: _emailCtrl.text,
          password: _passwordCtrl.text,
        );
        _passwordCtrl.clear();
      } else {
        await widget.controller.loginWithToken(_tokenCtrl.text);
        _tokenCtrl.clear();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh ? '登录成功，已同步账号订阅与 Anlas 余额' : 'Signed in and synced subscription',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final zh = c.strings.zh;
    final sub = c.subscription;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final summary = UsageAnalytics.summarize(c.usageEvents);
    final series = UsageAnalytics.dailySeries(c.usageEvents, days: 14);
    final maxImages = series.fold<int>(1, (acc, p) => max(acc, p.images));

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

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
                  const SizedBox(height: 14),
                  if (!_useEmailLogin) ...[
                    Text(
                      zh
                          ? '获取方式：登录 NovelAI 官网 → 右上角 Settings → Account → Get Persistent API Token（以 pst- 开头）。'
                          : 'Get your token in NovelAI Web → Settings → Account → Get Persistent API Token (starts with pst-).',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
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
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _emailCtrl,
                      decoration: InputDecoration(
                        labelText: zh ? 'NovelAI 注册邮箱' : 'Email',
                      ),
                    ),
                    const SizedBox(height: 10),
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
                          ),
                          onPressed: () =>
                              setState(() => _obscureSecret = !_obscureSecret),
                        ),
                      ),
                      onSubmitted: (_) => _submitLogin(),
                    ),
                  ],
                  if (c.authError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      c.authError!,
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: c.isAuthenticating ? null : _submitLogin,
                      icon: c.isAuthenticating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.login_rounded, size: 18),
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
              title: zh ? '当前已登录账号' : 'Connected NovelAI Account',
              subtitle: sub?.accountHint ?? 'API Token',
              trailing: Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: c.isAuthenticating
                        ? null
                        : () => c.refreshSubscription(),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(zh ? '刷新余额' : 'Refresh'),
                  ),
                  TextButton.icon(
                    onPressed: c.logout,
                    icon: Icon(
                      Icons.logout_rounded,
                      size: 16,
                      color: colorScheme.error,
                    ),
                    label: Text(
                      zh ? '退出登录' : 'Sign Out',
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                ],
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _MetricTile(
                    label: zh ? '订阅套餐' : 'Subscription Tier',
                    value: sub?.tier.enLabel ?? '-',
                    sublabel: (sub?.active ?? false)
                        ? (zh ? '生效中' : 'Active')
                        : (zh ? '未激活' : 'Inactive'),
                  ),
                  _MetricTile(
                    label: zh ? '总 Anlas 余额' : 'Total Anlas',
                    value: '$totalAnlas',
                    sublabel: zh
                        ? '订阅 ${sub?.fixedAnlas ?? 0} + 另购 ${sub?.purchasedAnlas ?? 0}'
                        : 'Sub ${sub?.fixedAnlas ?? 0} + Paid ${sub?.purchasedAnlas ?? 0}',
                    highlight: true,
                  ),
                  _MetricTile(
                    label: zh ? '今日出图' : 'Today',
                    value: '${summary.dayImages}',
                    sublabel: zh
                        ? '${summary.dayBatches} 批 · 约 ${summary.dayCost} Anlas'
                        : '${summary.dayBatches} batches · ~${summary.dayCost} Anlas',
                  ),
                  _MetricTile(
                    label: zh ? '本月出图' : 'This Month',
                    value: '${summary.monthImages}',
                    sublabel: zh
                        ? '${summary.monthBatches} 批 · 约 ${summary.monthCost} Anlas'
                        : '${summary.monthBatches} batches · ~${summary.monthCost} Anlas',
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          // Capacity Forecast Card
          SectionCard(
            title: zh ? '可生成张数预测' : 'Remaining Capacity Forecast',
            subtitle: zh
                ? 'Opus 订阅下 1024×1024 以内且 ≤28 步单张免费生成，付费高分辨率按 Anlas 余额估算'
                : 'Opus users get free single generations up to 1024×1024 at ≤28 steps',
            trailing: SizedBox(
              width: 140,
              child: TextField(
                controller: _customCostCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: zh ? '自定义单价' : 'Custom Cost',
                ),
                onChanged: (v) {
                  final n = int.tryParse(v);
                  if (n != null && n > 0) c.setCustomEstimateCost(n);
                },
              ),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: estCostTiers.map((tier) {
                final count = totalAnlas ~/ tier.unit;
                return Container(
                  width: 148,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${tier.label} (${tier.unit})',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        zh ? '约 $count 张' : '~$count imgs',
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),
          // 14-Day Trend Bar Chart
          SectionCard(
            title: zh ? '近 14 天生图趋势' : '14-Day Generation Trend',
            subtitle: zh
                ? '按本地已记录的成功生图批次汇总'
                : 'Aggregated from locally recorded generation batches',
            child: SizedBox(
              height: 180,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: series.map((pt) {
                  final ratio = pt.images / maxImages;
                  return Expanded(
                    child: Tooltip(
                      message: zh
                          ? '${pt.dateKey}\n出图: ${pt.images} 张 (${pt.batches} 批)\n估算消耗: ${pt.cost} Anlas'
                          : '${pt.dateKey}\nImages: ${pt.images} (${pt.batches} batches)\nEst. Cost: ${pt.cost} Anlas',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              pt.images > 0 ? '${pt.images}' : '',
                              style: textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                              ),
                            ),
                            const SizedBox(height: 4),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              height: max(6.0, 120.0 * ratio),
                              decoration: BoxDecoration(
                                color: pt.images > 0
                                    ? colorScheme.primary
                                    : colorScheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              pt.label,
                              style: textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                color: colorScheme.onSurfaceVariant,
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
          ),
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.sublabel,
    this.highlight = false,
  });

  final String label;
  final String value;
  final String sublabel;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: 190,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlight
            ? colorScheme.primaryContainer.withValues(alpha: 0.4)
            : colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlight ? colorScheme.primary : colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            sublabel,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
