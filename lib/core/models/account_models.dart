enum SubscriptionTier {
  paper('Paper', '免费版'),
  tablet('Tablet', 'Tablet'),
  scroll('Scroll', 'Scroll'),
  opus('Opus', 'Opus');

  const SubscriptionTier(this.enLabel, this.zhLabel);
  final String enLabel;
  final String zhLabel;

  static SubscriptionTier fromTierInt(int tier) {
    return switch (tier) {
      1 => tablet,
      2 => scroll,
      3 => opus,
      _ => paper,
    };
  }
}

/// NovelAI's optional `usagelimit.Status` at [AccountSubscription.checkedAt].
class OpusUsage {
  const OpusUsage({
    required this.percent,
    required this.purchasedPercent,
    required this.isNegative,
    required this.timeUntilNextPercent,
  });

  /// The server can report a value above 100.
  final int percent;
  final int purchasedPercent;

  /// The server's unavailable flag is independent of the displayed percentage.
  final bool isNegative;

  /// Seconds to gain one percentage point from the observed level.
  /// Zero indicates that replenishment is paused above the cap.
  final int timeUntilNextPercent;

  Map<String, dynamic> toJson() => {
    'percent': percent,
    'purchasedPercent': purchasedPercent,
    'isNegative': isNegative,
    'timeUntilNextPercent': timeUntilNextPercent,
  };

  /// A missing or invalid measurement leaves the subscription usable.
  static OpusUsage? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    int? whole(Object? value) {
      if (value is! num || !value.isFinite || value < 0) return null;
      final number = value.toInt();
      return number == value ? number : null;
    }

    final percent = whole(json['percent']);
    final purchased = whole(json['purchasedPercent']);
    final negative = json['isNegative'];
    final seconds = whole(json['timeUntilNextPercent']);
    if (percent == null ||
        purchased == null ||
        purchased > 400 ||
        negative is! bool ||
        seconds == null) {
      return null;
    }
    return OpusUsage(
      percent: percent,
      purchasedPercent: purchased,
      isNegative: negative,
      timeUntilNextPercent: seconds,
    );
  }
}

bool? _flag(Object? value) => value is bool ? value : null;

int? _integer(Object? value) => value is int ? value : null;

DateTime? _timestamp(Object? value) {
  if (value is! int || value <= 0 || value > 8640000000000000) return null;
  final ms = value < 1000000000000 ? value * 1000 : value;
  return DateTime.fromMillisecondsSinceEpoch(ms);
}

String? _knownLabel(Object? value, Set<String> allowed) {
  if (value is! String) return null;
  final label = value.trim().toLowerCase();
  return allowed.contains(label) ? label : null;
}

class SubscriptionPerks {
  const SubscriptionPerks({
    this.maxPriorityActions,
    this.startPriority,
    this.contextTokens,
    this.unlimitedMaxPriority,
    this.moduleTrainingSteps,
  });

  final int? maxPriorityActions;
  final int? startPriority;
  final int? contextTokens;
  final bool? unlimitedMaxPriority;
  final int? moduleTrainingSteps;

  static SubscriptionPerks? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return SubscriptionPerks(
      maxPriorityActions: _integer(json['maxPriorityActions']),
      startPriority: _integer(json['startPriority']),
      contextTokens: _integer(json['contextTokens']),
      unlimitedMaxPriority: _flag(json['unlimitedMaxPriority']),
      moduleTrainingSteps: _integer(json['moduleTrainingSteps']),
    );
  }

  Map<String, dynamic> toJson() => {
    if (maxPriorityActions != null) 'maxPriorityActions': maxPriorityActions,
    if (startPriority != null) 'startPriority': startPriority,
    if (contextTokens != null) 'contextTokens': contextTokens,
    if (unlimitedMaxPriority != null)
      'unlimitedMaxPriority': unlimitedMaxPriority,
    if (moduleTrainingSteps != null) 'moduleTrainingSteps': moduleTrainingSteps,
  };
}

/// Safe, in-memory summary of the untyped paymentProcessorData object.
class PaymentDetails {
  const PaymentDetails({
    this.status,
    this.nextPaymentAt,
    this.cancelAtPeriodEnd,
  });

  final String? status;
  final DateTime? nextPaymentAt;
  final bool? cancelAtPeriodEnd;

  static String? processorName(Object? value) => _knownLabel(value, const {
    'paddle',
    'stripe',
    'paypal',
    'braintree',
    'fastspring',
    'xsolla',
    'apple',
    'app_store',
    'google_play',
    'gift',
    'gift_key',
  });

  static PaymentDetails? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final status = _knownLabel(json['status'], const {
      'active',
      'trialing',
      'past_due',
      'canceled',
      'cancelled',
      'paused',
      'incomplete',
      'incomplete_expired',
      'unpaid',
      'expired',
      'pending',
      'suspended',
    });
    final payment = json['nextPaymentAt'];
    final next = payment is String && payment.contains('T')
        ? DateTime.tryParse(payment)
        : _timestamp(payment);
    final cancel = _flag(json['cancelAtPeriodEnd']);
    if (status == null && next == null && cancel == null) return null;
    return PaymentDetails(
      status: status,
      nextPaymentAt: next,
      cancelAtPeriodEnd: cancel,
    );
  }
}

class AccountPriority {
  const AccountPriority({
    this.maxPriorityActions,
    this.nextRefillAt,
    this.taskPriority,
  });

  final int? maxPriorityActions;
  final DateTime? nextRefillAt;
  final num? taskPriority;

  factory AccountPriority.fromJson(Map<String, dynamic> json) {
    final priority = json['taskPriority'];
    return AccountPriority(
      maxPriorityActions: _integer(json['maxPriorityActions']),
      nextRefillAt: _timestamp(json['nextRefillAt']),
      taskPriority: priority is num && priority.isFinite ? priority : null,
    );
  }
}

class AccountInformation {
  const AccountInformation({
    this.emailVerified,
    this.emailVerificationLetterSent,
    this.hasPlaintextEmail,
    this.maskedEmail,
    this.allowMarketingEmails,
    this.trialActivated,
    this.trialActionsLeft,
    this.trialImagesLeft,
    this.accountCreatedAt,
    this.banStatus,
    this.hasBanMessage,
    this.needsAddressChange,
    this.loginMethod,
  });

  final bool? emailVerified;
  final bool? emailVerificationLetterSent;
  final bool? hasPlaintextEmail;
  final String? maskedEmail;
  final bool? allowMarketingEmails;
  final bool? trialActivated;
  final int? trialActionsLeft;
  final int? trialImagesLeft;
  final DateTime? accountCreatedAt;
  final String? banStatus;
  final bool? hasBanMessage;
  final bool? needsAddressChange;
  final String? loginMethod;

  /// Mask both parts, including addresses from older subscription caches.
  static String? maskEmail(Object? value) {
    if (value is! String) return null;
    final parts = value.trim().split('@');
    if (parts.length != 2 ||
        parts.any((p) => p.isEmpty || p.contains(RegExp(r'\s')))) {
      return null;
    }
    String mask(String part) {
      final first = RegExp(r'^[A-Za-z0-9]').stringMatch(part);
      return '${first ?? ''}***';
    }

    return '${mask(parts.first)}@${mask(parts.last)}';
  }

  factory AccountInformation.fromJson(Map<String, dynamic> json) {
    final message = json['banMessage'];
    return AccountInformation(
      emailVerified: _flag(json['emailVerified']),
      emailVerificationLetterSent: _flag(json['emailVerificationLetterSent']),
      hasPlaintextEmail: _flag(json['hasPlaintextEmail']),
      maskedEmail: maskEmail(json['plainTextEmail']),
      allowMarketingEmails: _flag(json['allowMarketingEmails']),
      trialActivated: _flag(json['trialActivated']),
      trialActionsLeft: _integer(json['trialActionsLeft']),
      trialImagesLeft: _integer(json['trialImagesLeft']),
      accountCreatedAt: _timestamp(json['accountCreatedAt']),
      banStatus: _knownLabel(json['banStatus'], const {
        'none',
        'ok',
        'active',
        'unbanned',
        'not_banned',
        'banned',
        'restricted',
        'suspended',
        'temporary',
        'permanent',
        'warning',
        'warned',
      }),
      hasBanMessage: message is String
          ? message.trim().isNotEmpty
          : message == null && json.containsKey('banMessage')
          ? false
          : null,
      needsAddressChange: _flag(json['needsAddressChange']),
      loginMethod: _knownLabel(json['loginMethod'], const {
        'email',
        'password',
        'email_password',
        'key',
        'access_key',
        'token',
        'google',
        'apple',
        'discord',
        'oauth',
        'passkey',
      }),
    );
  }
}

class AccountSubscription {
  const AccountSubscription({
    required this.tier,
    required this.active,
    required this.fixedAnlas,
    required this.purchasedAnlas,
    this.usage,
    this.expiresAt,
    this.checkedAt,
    this.accountHint,
    this.isGracePeriod,
    this.perks,
    this.accountType,
    this.isNewCustomer,
    this.isPaypal,
    this.paymentProcessor,
    this.paymentDetails,
    this.priority,
    this.information,
  });

  final SubscriptionTier tier;
  final bool active;
  final int fixedAnlas;
  final int purchasedAnlas;
  final OpusUsage? usage;
  final DateTime? expiresAt;
  final DateTime? checkedAt;
  final String? accountHint;
  final bool? isGracePeriod;
  final SubscriptionPerks? perks;

  // Account and payment details are only held for the current session.
  final int? accountType;
  final bool? isNewCustomer;
  final bool? isPaypal;
  final String? paymentProcessor;
  final PaymentDetails? paymentDetails;
  final AccountPriority? priority;
  final AccountInformation? information;

  int get totalAnlas => fixedAnlas + purchasedAnlas;

  Map<String, dynamic> toJson() => {
    'tier': tier.name,
    'active': active,
    'fixedAnlas': fixedAnlas,
    'purchasedAnlas': purchasedAnlas,
    if (usage != null) 'usage': usage!.toJson(),
    'expiresAt': expiresAt?.millisecondsSinceEpoch,
    'checkedAt': checkedAt?.millisecondsSinceEpoch,
    'accountHint': _safeHint(accountHint),
    if (isGracePeriod != null) 'isGracePeriod': isGracePeriod,
    if (perks != null) 'perks': perks!.toJson(),
  };

  static String? _safeHint(Object? value) =>
      value == null ? null : AccountInformation.maskEmail(value) ?? 'API Token';

  factory AccountSubscription.fromJson(Map<String, dynamic> json) {
    final tierName = (json['tier'] ?? 'paper').toString();
    final tier = SubscriptionTier.values.firstWhere(
      (t) => t.name == tierName,
      orElse: () => SubscriptionTier.paper,
    );
    return AccountSubscription(
      tier: tier,
      active: json['active'] == true,
      fixedAnlas: (json['fixedAnlas'] as num?)?.toInt() ?? 0,
      purchasedAnlas: (json['purchasedAnlas'] as num?)?.toInt() ?? 0,
      usage: OpusUsage.tryFromJson(json['usage']),
      expiresAt: json['expiresAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json['expiresAt'] as num).toInt(),
            )
          : null,
      checkedAt: json['checkedAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json['checkedAt'] as num).toInt(),
            )
          : null,
      accountHint: _safeHint(json['accountHint']),
      isGracePeriod: _flag(json['isGracePeriod']),
      perks: SubscriptionPerks.tryFromJson(json['perks']),
    );
  }
}

class UsageEvent {
  const UsageEvent({
    required this.id,
    required this.timestampMs,
    required this.count,
    this.cost,
    this.modelId,
  });

  final String id;
  final int timestampMs;
  final int count;
  final int? cost;
  final String? modelId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'time': timestampMs,
    'count': count,
    if (cost != null) 'cost': cost,
    if (modelId != null) 'model': modelId,
  };

  factory UsageEvent.fromJson(Map<String, dynamic> json) {
    return UsageEvent(
      id: (json['id'] ?? '').toString(),
      timestampMs:
          (json['time'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      count: ((json['count'] as num?)?.toInt() ?? 1).clamp(1, 32),
      cost: (json['cost'] as num?)?.toInt(),
      modelId: json['model']?.toString(),
    );
  }
}

class UsageSummary {
  const UsageSummary({
    required this.dayImages,
    required this.dayBatches,
    required this.dayCost,
    required this.monthImages,
    required this.monthBatches,
    required this.monthCost,
    required this.avgPerPaidImage,
  });

  final int dayImages;
  final int dayBatches;
  final int dayCost;
  final int monthImages;
  final int monthBatches;
  final int monthCost;
  final double? avgPerPaidImage;
}

class DailyUsagePoint {
  const DailyUsagePoint({
    required this.dateKey,
    required this.label,
    required this.images,
    required this.batches,
    required this.cost,
  });

  final String dateKey;
  final String label;
  final int images;
  final int batches;
  final int cost;
}
