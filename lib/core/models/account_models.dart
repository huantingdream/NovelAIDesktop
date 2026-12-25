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

class AccountSubscription {
  const AccountSubscription({
    required this.tier,
    required this.active,
    required this.fixedAnlas,
    required this.purchasedAnlas,
    this.expiresAt,
    this.checkedAt,
    this.accountHint,
  });

  final SubscriptionTier tier;
  final bool active;
  final int fixedAnlas;
  final int purchasedAnlas;
  final DateTime? expiresAt;
  final DateTime? checkedAt;
  final String? accountHint;

  int get totalAnlas => fixedAnlas + purchasedAnlas;

  Map<String, dynamic> toJson() => {
    'tier': tier.name,
    'active': active,
    'fixedAnlas': fixedAnlas,
    'purchasedAnlas': purchasedAnlas,
    'expiresAt': expiresAt?.millisecondsSinceEpoch,
    'checkedAt': checkedAt?.millisecondsSinceEpoch,
    'accountHint': accountHint,
  };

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
      accountHint: json['accountHint']?.toString(),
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
