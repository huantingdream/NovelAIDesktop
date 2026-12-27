import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/account_models.dart';
import '../../core/theme/app_theme.dart';
import 'official_account_links.dart';

String formatAccountTime(DateTime value) =>
    value.toLocal().toString().split('.').first;

class AccountDetails extends StatefulWidget {
  const AccountDetails({super.key, required this.controller});

  final AppController controller;

  @override
  State<AccountDetails> createState() => _AccountDetailsState();
}

class _AccountDetailsState extends State<AccountDetails> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = c.strings.t;
    final sub = c.subscription;
    final info = c.accountInformation;
    final priority = c.accountPriority;
    final remaining = priority?.maxPriorityActions;
    final loading = c.accountDetailsLoading;
    final failed = c.accountDetailsRefreshFailed || c.subscriptionRefreshFailed;
    final summary = [
      if (loading)
        t('正在更新账号详情…', 'Updating account details…')
      else if (failed)
        t(
          '部分信息刷新失败，可能显示上次记录。',
          'Some details failed to refresh and may be out of date.',
        )
      else ...[
        if (sub?.active == true && sub?.perks?.unlimitedMaxPriority == true)
          t('最高优先级不限次数', 'Unlimited top priority')
        else if (remaining != null)
          t('优先任务剩余 $remaining 次', '$remaining priority actions left'),
        if (info?.trialActivated == true) t('试用已激活', 'Trial activated'),
        if (info?.emailVerified == false) t('邮箱待验证', 'Email unverified'),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Semantics(
              expanded: _expanded,
              child: TextButton.icon(
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 17,
                ),
                label: Text(t('账号详情', 'Account details')),
              ),
            ),
            if (summary.isNotEmpty)
              Text(
                summary.join(' · '),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: failed
                      ? Theme.of(context).colorScheme.error
                      : StudioPalette.of(context).mutedText,
                ),
              ),
          ],
        ),
        if (_expanded) _buildGroups(context),
        OfficialAccountLinks(
          zh: c.strings.zh,
          signedIn: true,
          onBillingVisit: c.setBillingVisitPending,
        ),
      ],
    );
  }

  Widget _buildGroups(BuildContext context) {
    final c = widget.controller;
    final t = c.strings.t;
    final sub = c.subscription;
    final perks = sub?.perks;
    final priority = c.accountPriority;
    final info = c.accountInformation;
    final payment = sub?.paymentDetails;
    final unlimited =
        sub?.active == true && perks?.unlimitedMaxPriority == true;
    final restriction = switch (info?.banStatus) {
      'none' || 'ok' || 'not_banned' => t('无', 'None'),
      'unbanned' => t('已解除', 'Lifted'),
      'warning' || 'warned' => t('警告', 'Warning'),
      'restricted' => t('受限', 'Restricted'),
      'suspended' => t('已暂停', 'Suspended'),
      'temporary' => t('临时限制', 'Temporary'),
      'permanent' => t('永久限制', 'Permanent'),
      'banned' => t('已封禁', 'Banned'),
      'active' => t('生效中', 'Active'),
      _ => null,
    };
    final processor = switch (sub?.paymentProcessor) {
      'paddle' => 'Paddle',
      'paypal' => 'PayPal',
      'stripe' => 'Stripe',
      'braintree' => 'Braintree',
      'fastspring' => 'FastSpring',
      'xsolla' => 'Xsolla',
      'apple' => 'Apple',
      'app_store' => 'App Store',
      'google_play' => 'Google Play',
      'gift' => t('礼品', 'Gift'),
      'gift_key' => t('礼品码', 'Gift key'),
      _ => null,
    };
    final login = switch (info?.loginMethod) {
      'email' => t('邮箱', 'Email'),
      'password' => t('密码', 'Password'),
      'email_password' => t('邮箱和密码', 'Email and password'),
      'access_key' || 'key' => t('访问密钥', 'Access key'),
      'passkey' => t('通行密钥', 'Passkey'),
      'token' => 'Token',
      'oauth' => 'OAuth',
      'google' => 'Google',
      'apple' => 'Apple',
      'discord' => 'Discord',
      _ => null,
    };
    final status = switch (payment?.status) {
      'active' => t('生效中', 'Active'),
      'trialing' => t('试用中', 'Trialing'),
      'past_due' => t('已逾期', 'Past due'),
      'canceled' || 'cancelled' => t('已取消', 'Canceled'),
      'paused' => t('已暂停', 'Paused'),
      'incomplete' => t('未完成', 'Incomplete'),
      'incomplete_expired' => t('未完成且已过期', 'Incomplete and expired'),
      'unpaid' => t('未支付', 'Unpaid'),
      'expired' => t('已过期', 'Expired'),
      'pending' => t('处理中', 'Pending'),
      'suspended' => t('已挂起', 'Suspended'),
      _ => null,
    };
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final hint = theme.bodySmall?.copyWith(color: palette.mutedText);

    Widget field(String label, Object value) {
      final description = switch (value) {
        bool flag => flag ? t('是', 'Yes') : t('否', 'No'),
        DateTime time => formatAccountTime(time),
        _ => '$value',
      };
      return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(label, style: hint),
          if (value is bool)
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Icon(
                  value
                      ? Icons.check_circle_rounded
                      : Icons.remove_circle_outline_rounded,
                  size: 13,
                  color: value ? colors.primary : palette.mutedText,
                ),
                Text(description, style: theme.labelMedium),
              ],
            )
          else
            Text(description, style: theme.labelMedium),
        ],
      );
    }

    List<Widget> fields(Map<String, Object?> values) => [
      for (final entry in values.entries)
        if (entry.value != null) field(entry.key, entry.value!),
    ];

    final groups = <Widget>[];
    void group(IconData icon, String title, List<Widget> rows) {
      if (rows.isEmpty) return;
      groups.add(
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.elevatedBg,
            border: Border.all(color: palette.hairline),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Row(
                spacing: 6,
                children: [
                  Icon(icon, color: colors.primary, size: 16),
                  Expanded(child: Text(title, style: theme.titleSmall)),
                ],
              ),
              ...rows,
            ],
          ),
        ),
      );
    }

    group(
      Icons.workspace_premium_outlined,
      t('订阅权益', 'Subscription perks'),
      fields({
        t('宽限期', 'Grace period'): sub?.isGracePeriod,
        t('订阅到期时间', 'Subscription expiry'): sub?.expiresAt,
        t('账号通用上下文', 'General account context'): perks?.contextTokens,
        t('模型训练步数', 'Module training steps'): perks?.moduleTrainingSteps,
        t('初始优先级', 'Starting priority'): perks?.startPriority,
        (unlimited
                ? t('订阅优先次数记录', 'Priority actions on record')
                : t('最高优先级次数上限', 'Top-priority action limit')):
            perks?.maxPriorityActions,
        t('最高优先级不限次数', 'Unlimited top priority'): perks?.unlimitedMaxPriority,
      }),
    );

    final left = priority?.maxPriorityActions;
    final limit = perks?.maxPriorityActions;
    final counts = fields({
      t('当前优先级', 'Current priority'): priority?.taskPriority,
      (unlimited
              ? t('优先次数（服务端计数）', 'Priority actions (server count)')
              : t('剩余优先次数', 'Priority actions left')):
          left,
    });
    // A priority counter can still be present on an unlimited subscription.
    // Only draw a gauge if the service supplies a valid finite allowance.
    final ratio =
        perks?.unlimitedMaxPriority == false &&
            limit != null &&
            limit > 0 &&
            left != null &&
            left >= 0 &&
            left <= limit
        ? left / limit
        : null;
    group(Icons.bolt_rounded, t('任务优先级', 'Task priority'), [
      if (unlimited || ratio != null)
        Row(
          spacing: 12,
          children: [
            _PriorityGauge(ratio: ratio, zh: c.strings.zh),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  if (unlimited)
                    Text(
                      t('次数不限', 'Unlimited'),
                      style: theme.titleSmall?.copyWith(
                        color: colors.secondary,
                      ),
                    ),
                  ...counts,
                ],
              ),
            ),
          ],
        )
      else
        ...counts,
      if (priority?.nextRefillAt case final DateTime time)
        field(t('下次补充优先次数', 'Next priority refill'), time),
      if (unlimited && left != null)
        Text(
          t(
            '最高优先级不限次数，此计数仅为服务端记录。',
            'Top priority is unlimited. The server count is informational.',
          ),
          style: hint,
        ),
      if (priority?.nextRefillAt != null && sub?.tier == SubscriptionTier.opus)
        Text(
          t(
            '优先次数与 V5 生图额度分别恢复。',
            'Priority actions and V5 image quota refill separately.',
          ),
          style: hint,
        ),
    ]);

    final actions = info?.trialActionsLeft;
    final images = info?.trialImagesLeft;
    final textLabel = t('剩余写文次数', 'Text actions left');
    final imageLabel = t('剩余试用图片', 'Trial images left');
    group(Icons.auto_awesome_outlined, t('试用额度', 'Trial allowance'), [
      if (info?.trialActivated case final bool trial)
        field(t('已激活试用', 'Trial activated'), trial),
      if (actions != null && images != null && actions >= 0 && images >= 0)
        _TrialComparison(
          actions: actions,
          images: images,
          textLabel: textLabel,
          imageLabel: imageLabel,
        )
      else
        ...fields({textLabel: actions, imageLabel: images}),
    ]);
    group(
      Icons.person_outline_rounded,
      t('账号状态', 'Account status'),
      fields({
        t('创建时间', 'Created'): info?.accountCreatedAt,
        t('登录方式', 'Login method'): login,
        t('账号类型编号', 'Account type code'): sub?.accountType,
        t('新客户', 'New customer'): sub?.isNewCustomer,
        t('账号限制', 'Account restrictions'): restriction,
        t('有限制通知', 'Restriction notice present'): info?.hasBanMessage,
      }),
    );
    group(
      Icons.mail_outline_rounded,
      t('邮箱与通知', 'Email and notifications'),
      fields({
        t('邮箱已验证', 'Email verified'): info?.emailVerified,
        t('验证邮件已发送', 'Verification email sent'):
            info?.emailVerificationLetterSent,
        t('服务端保存明文邮箱', 'Email stored in plain text'): info?.hasPlaintextEmail,
        t('允许营销邮件', 'Marketing emails allowed'): info?.allowMarketingEmails,
        t('需要更新地址', 'Address update needed'): info?.needsAddressChange,
      }),
    );
    group(
      Icons.credit_card_rounded,
      t('支付摘要', 'Billing summary'),
      fields({
        t('支付渠道', 'Payment processor'): processor,
        t('使用 PayPal', 'Uses PayPal'): sub?.isPaypal,
        t('支付平台订阅状态', 'Billing status'): status,
        t('下次付款时间', 'Next payment'): payment?.nextPaymentAt,
        t('到期后取消', 'Cancel at period end'): payment?.cancelAtPeriodEnd,
      }),
    );
    if (groups.isEmpty) {
      return c.accountDetailsLoading
          ? const SizedBox.shrink()
          : Text(
              t('暂无账号详情，请刷新余额。', 'No account details yet. Try Refresh.'),
              style: hint,
            );
    }
    return LayoutBuilder(
      builder: (_, box) {
        final scale = max(1.0, MediaQuery.textScalerOf(context).scale(12) / 12);
        final columns = min(
          groups.length,
          (box.maxWidth / (310 * scale)).floor().clamp(1, 3),
        );
        return Column(
          spacing: 8,
          children: [
            for (var i = 0; i < groups.length; i += columns)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    for (var j = i; j < i + columns; j++)
                      Expanded(
                        child: j < groups.length
                            ? groups[j]
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PriorityGauge extends StatelessWidget {
  const _PriorityGauge({required this.ratio, required this.zh});

  // A null value represents an explicitly unlimited entitlement.
  final double? ratio;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final value = ratio;
    if (value == null) {
      return CircleAvatar(
        radius: 28,
        backgroundColor: colors.secondary.withValues(alpha: 0.12),
        child: Icon(
          Icons.all_inclusive_rounded,
          size: 34,
          color: colors.secondary,
        ),
      );
    }
    final percent = switch (value) {
      > 0 && < 0.01 => '<1%',
      > 0.99 && < 1 => '>99%',
      _ => '${(value * 100).round()}%',
    };
    return Semantics(
      container: true,
      label: zh ? '剩余优先次数占比 $percent' : 'Priority actions remaining $percent',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: 62,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CircularProgressIndicator(
              key: const ValueKey('priority-remaining'),
              value: value,
              backgroundColor: colors.primary.withValues(alpha: 0.15),
              color: colors.primary,
              strokeWidth: 6,
              strokeCap: StrokeCap.round,
              strokeAlign: CircularProgressIndicator.strokeAlignInside,
            ),
            Padding(
              padding: const EdgeInsets.all(9),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  percent,
                  style: StudioFonts.monoStyle(
                    size: 15,
                    weight: FontWeight.w700,
                    color: colors.primary,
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

/// These are absolute counts on one scale. The API has no trial totals.
class _TrialComparison extends StatelessWidget {
  const _TrialComparison({
    required this.actions,
    required this.images,
    required this.textLabel,
    required this.imageLabel,
  });

  final int actions;
  final int images;
  final String textLabel;
  final String imageLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final peak = max(actions, images);
    final step = (peak / 4).ceil();
    Widget bar(String label, int count, Color color, IconData icon) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 5,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  Icon(icon, size: 14, color: color),
                  Flexible(
                    child: Text(label, style: theme.textTheme.bodySmall),
                  ),
                ],
              ),
              Text(
                '$count',
                style: StudioFonts.monoStyle(
                  size: 14,
                  color: color,
                  weight: FontWeight.w700,
                ),
              ),
            ],
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              color: StudioPalette.of(context).hairline,
            ),
            child: FractionallySizedBox(
              key: ValueKey(label),
              widthFactor: step == 0 ? 0 : count / (4 * step),
              alignment: Alignment.centerLeft,
              child: Container(
                height: 7,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        bar(textLabel, actions, colors.primary, Icons.edit_note_rounded),
        bar(imageLabel, images, colors.secondary, Icons.image_outlined),
        if (step > 0)
          ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (var tick = 0; tick <= 4; tick++)
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${tick * step}',
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
