import 'dart:math';

import '../models/account_models.dart';
import '../models/generation_models.dart';

class ModelUsageSlice {
  const ModelUsageSlice({
    required this.label,
    required this.images,
    required this.batches,
    required this.cost,
    required this.ratio,
  });

  final String label;
  final int images;
  final int batches;
  final int cost;
  final double ratio;
}

class HeatmapDay {
  const HeatmapDay({
    required this.dateKey,
    required this.weekday, // 1=Mon..7=Sun
    required this.images,
    required this.cost,
    required this.level, // 0..4
  });

  final String dateKey;
  final int weekday;
  final int images;
  final int cost;
  final int level;
}

class DetailedUsageInsights {
  const DetailedUsageInsights({
    required this.summary,
    required this.totalImages,
    required this.totalBatches,
    required this.totalCost,
    required this.freeImages,
    required this.paidImages,
    required this.last7DaysImages,
    required this.last7DaysCost,
    required this.activeDays,
    required this.currentStreakDays,
    required this.peakDayKey,
    required this.peakDayImages,
    required this.avgPerActiveDay,
    required this.peakHour,
    required this.hourlyCounts,
    required this.modelSlices,
    required this.heatmap91Days,
  });

  final UsageSummary summary;
  final int totalImages;
  final int totalBatches;
  final int totalCost;
  final int freeImages;
  final int paidImages;
  final int last7DaysImages;
  final int last7DaysCost;
  final int activeDays;
  final int currentStreakDays;
  final String? peakDayKey;
  final int peakDayImages;
  final double avgPerActiveDay;
  final int? peakHour;
  final List<int> hourlyCounts; // length 24
  final List<ModelUsageSlice> modelSlices;
  final List<HeatmapDay> heatmap91Days;

  int get unknownCostImages => totalImages - freeImages - paidImages;

  double get freeRatio =>
      totalImages > 0 ? (freeImages / totalImages).clamp(0.0, 1.0) : 0.0;
}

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

  static DetailedUsageInsights buildInsights(
    List<UsageEvent> events, {
    DateTime? now,
    bool zh = true,
  }) {
    final ref = now ?? DateTime.now();
    final summary = summarize(events, now: ref);
    final unique = {for (final e in events) e.id: e}.values.toList();

    var totalImages = 0;
    var totalBatches = 0;
    var totalCost = 0;
    var freeImages = 0;
    var paidImages = 0;
    var last7Images = 0;
    var last7Cost = 0;

    final byDay = <String, ({int images, int cost})>{};
    final hourly = List<int>.filled(24, 0);
    final byModel = <String, ({int images, int batches, int cost})>{};

    final sevenDaysAgoMs = DateTime(
      ref.year,
      ref.month,
      ref.day,
    ).subtract(const Duration(days: 6)).millisecondsSinceEpoch;

    for (final e in unique) {
      final dt = DateTime.fromMillisecondsSinceEpoch(e.timestampMs);
      final dayKey = _dateKey(dt);
      final cost = e.cost ?? 0;

      totalImages += e.count;
      totalBatches++;
      totalCost += cost;
      if (cost > 0) {
        paidImages += e.count;
      } else if (e.cost == 0) {
        freeImages += e.count;
      }
      if (e.timestampMs >= sevenDaysAgoMs) {
        last7Images += e.count;
        last7Cost += cost;
      }

      final prevDay = byDay[dayKey] ?? (images: 0, cost: 0);
      byDay[dayKey] = (
        images: prevDay.images + e.count,
        cost: prevDay.cost + cost,
      );

      hourly[dt.hour] += e.count;

      final modelLabel = _friendlyModelLabel(e.modelId, zh);
      final prevModel = byModel[modelLabel] ?? (images: 0, batches: 0, cost: 0);
      byModel[modelLabel] = (
        images: prevModel.images + e.count,
        batches: prevModel.batches + 1,
        cost: prevModel.cost + cost,
      );
    }

    // Peak day
    String? peakDayKey;
    var peakDayImages = 0;
    for (final entry in byDay.entries) {
      if (entry.value.images > peakDayImages) {
        peakDayImages = entry.value.images;
        peakDayKey = entry.key;
      }
    }

    // Current daily streak (counting backwards from today or yesterday if today is 0)
    var streak = 0;
    var cursor = DateTime(ref.year, ref.month, ref.day);
    if (!byDay.containsKey(_dateKey(cursor))) {
      cursor = cursor.subtract(const Duration(days: 1));
    }
    while (byDay.containsKey(_dateKey(cursor))) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }

    // Peak hour
    int? peakHour;
    var peakHourCount = 0;
    for (var h = 0; h < 24; h++) {
      if (hourly[h] > peakHourCount) {
        peakHourCount = hourly[h];
        peakHour = h;
      }
    }

    // Model distribution sorted by images desc
    final modelEntries = byModel.entries.toList()
      ..sort((a, b) => b.value.images.compareTo(a.value.images));
    final modelSlices = modelEntries
        .map(
          (e) => ModelUsageSlice(
            label: e.key,
            images: e.value.images,
            batches: e.value.batches,
            cost: e.value.cost,
            ratio: totalImages > 0 ? e.value.images / totalImages : 0.0,
          ),
        )
        .toList();

    // 91-day (13 weeks) activity heatmap ending today
    final rawHeatmapDays =
        <({String key, int weekday, int images, int cost})>[];
    var maxHeat = 0;
    final refDate = DateTime(ref.year, ref.month, ref.day);
    for (var offset = 90; offset >= 0; offset--) {
      final dt = refDate.subtract(Duration(days: offset));
      final k = _dateKey(dt);
      final rec = byDay[k] ?? (images: 0, cost: 0);
      maxHeat = max(maxHeat, rec.images);
      rawHeatmapDays.add((
        key: k,
        weekday: dt.weekday,
        images: rec.images,
        cost: rec.cost,
      ));
    }
    final heatmap = rawHeatmapDays.map((d) {
      var level = 0;
      if (d.images > 0 && maxHeat > 0) {
        final r = d.images / maxHeat;
        if (r >= 0.75) {
          level = 4;
        } else if (r >= 0.45) {
          level = 3;
        } else if (r >= 0.2) {
          level = 2;
        } else {
          level = 1;
        }
      }
      return HeatmapDay(
        dateKey: d.key,
        weekday: d.weekday,
        images: d.images,
        cost: d.cost,
        level: level,
      );
    }).toList();

    final activeDays = byDay.length;
    final avgPerActive = activeDays > 0
        ? ((totalImages / activeDays) * 10).round() / 10.0
        : 0.0;

    return DetailedUsageInsights(
      summary: summary,
      totalImages: totalImages,
      totalBatches: totalBatches,
      totalCost: totalCost,
      freeImages: freeImages,
      paidImages: paidImages,
      last7DaysImages: last7Images,
      last7DaysCost: last7Cost,
      activeDays: activeDays,
      currentStreakDays: streak,
      peakDayKey: peakDayKey,
      peakDayImages: peakDayImages,
      avgPerActiveDay: avgPerActive,
      peakHour: peakHour,
      hourlyCounts: hourly,
      modelSlices: modelSlices,
      heatmap91Days: heatmap,
    );
  }

  static String _friendlyModelLabel(String? raw, bool zh) {
    final clean = (raw ?? '').trim();
    if (clean.isEmpty) {
      return zh ? '历史同步 / 未标注' : 'Synced / Unspecified';
    }
    return NaiModel.fromIdOrLabel(clean).shortLabel;
  }
}
