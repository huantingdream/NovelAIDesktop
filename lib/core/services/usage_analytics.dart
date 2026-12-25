import '../models/account_models.dart';

abstract final class UsageAnalytics {
  static String _dateKey(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  static UsageSummary summarize(List<UsageEvent> events, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final todayKey = _dateKey(ref);
    final monthPrefix = todayKey.substring(0, 7);

    final unique = {for (final e in events) e.id: e}.values;
    var dayImages = 0;
    var dayBatches = 0;
    var dayCost = 0;
    var monthImages = 0;
    var monthBatches = 0;
    var monthCost = 0;
    var paidImages = 0;
    var paidCost = 0;

    for (final e in unique) {
      final dt = DateTime.fromMillisecondsSinceEpoch(e.timestampMs);
      final k = _dateKey(dt);
      if (e.cost != null && e.cost! > 0 && e.count > 0) {
        paidImages += e.count;
        paidCost += e.cost!;
      }
      if (!k.startsWith(monthPrefix)) continue;
      monthImages += e.count;
      monthBatches++;
      monthCost += e.cost ?? 0;

      if (k == todayKey) {
        dayImages += e.count;
        dayBatches++;
        dayCost += e.cost ?? 0;
      }
    }

    final avg = paidImages > 0
        ? ((paidCost / paidImages) * 10).round() / 10.0
        : null;

    return UsageSummary(
      dayImages: dayImages,
      dayBatches: dayBatches,
      dayCost: dayCost,
      monthImages: monthImages,
      monthBatches: monthBatches,
      monthCost: monthCost,
      avgPerPaidImage: avg,
    );
  }

  static List<DailyUsagePoint> dailySeries(
    List<UsageEvent> events, {
    int days = 14,
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    final buckets = <String, ({int images, int batches, int cost})>{};
    final keys = <String>[];

    for (var offset = days - 1; offset >= 0; offset--) {
      final dt = ref.subtract(Duration(days: offset));
      final k = _dateKey(dt);
      keys.add(k);
      buckets[k] = (images: 0, batches: 0, cost: 0);
    }

    final unique = {for (final e in events) e.id: e}.values;
    for (final e in unique) {
      final dt = DateTime.fromMillisecondsSinceEpoch(e.timestampMs);
      final k = _dateKey(dt);
      final cur = buckets[k];
      if (cur == null) continue;
      buckets[k] = (
        images: cur.images + e.count,
        batches: cur.batches + 1,
        cost: cur.cost + (e.cost ?? 0),
      );
    }

    return keys.map((k) {
      final b = buckets[k]!;
      return DailyUsagePoint(
        dateKey: k,
        label: k.substring(5),
        images: b.images,
        batches: b.batches,
        cost: b.cost,
      );
    }).toList();
  }
}
