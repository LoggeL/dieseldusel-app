import 'dart:math' as math;

import 'fuel_log.dart';
import 'fuel_log_statistics.dart';
import 'logbook.dart';

/// Pure calculations behind the statistics page. Every average is a sum
/// divided by a sum ([FuelLogStatistics]), never a mean of means.

/// The time span chosen on the statistics page.
class StatsPeriod {
  const StatsPeriod.year(int this.year) : isAll = false;
  const StatsPeriod._({required this.isAll}) : year = null;

  /// The twelve calendar months up to the newest valid stop.
  static const recent = StatsPeriod._(isAll: false);
  static const all = StatsPeriod._(isAll: true);

  final int? year;
  final bool isAll;

  String get label => isAll ? 'Gesamt' : (year?.toString() ?? '12 Monate');

  @override
  bool operator ==(Object other) =>
      other is StatsPeriod && other.year == year && other.isAll == isAll;

  @override
  int get hashCode => Object.hash(year, isAll);
}

/// An inclusive range of calendar days in UTC, so no day is 23 hours long.
class DayRange {
  const DayRange(this.start, this.end);

  final DateTime start;
  final DateTime end;

  bool contains(DateTime day) => !day.isBefore(start) && !day.isAfter(end);

  @override
  bool operator ==(Object other) =>
      other is DayRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => '$start – $end';
}

/// Valid logs carry an ISO calendar date.
DateTime logDay(FuelLog log) => DateTime.parse('${log.date.trim()}T00:00:00Z');

/// The same calendar day one year earlier. 29 February becomes the 28th.
DateTime yearEarlier(DateTime day) {
  final lastOfMonth = DateTime.utc(day.year - 1, day.month + 1, 0).day;
  return DateTime.utc(day.year - 1, day.month, math.min(day.day, lastOfMonth));
}

/// The days a period covers, never beyond the [newest] stop.
DayRange periodRange(StatsPeriod period, DateTime oldest, DateTime newest) {
  if (period.isAll) return DayRange(oldest, newest);
  if (period.year case final year?) {
    final end = DateTime.utc(year, 12, 31);
    return DayRange(DateTime.utc(year), end.isAfter(newest) ? newest : end);
  }
  return DayRange(DateTime.utc(newest.year, newest.month - 11), newest);
}

/// The same section of the calendar one year earlier, or null when the
/// logbook does not cover it. A first stop within two weeks of its start is
/// accepted: that is one ordinary refuelling interval.
DayRange? previousRange(StatsPeriod period, DateTime oldest, DateTime newest) {
  if (period.isAll) return null;
  final current = periodRange(period, oldest, newest);
  final start = yearEarlier(current.start);
  if (oldest.isAfter(start.add(const Duration(days: 14)))) return null;
  return DayRange(start, yearEarlier(current.end));
}

/// One bar: a calendar month, or a calendar year for the whole logbook.
class PeriodBucket {
  const PeriodBucket(this.start, this.stats, {required this.isYear});

  final DateTime start;
  final bool isYear;

  /// Null when nothing valid was recorded in this span.
  final FuelLogStatistics? stats;

  double get costs => stats?.totalCosts ?? 0;
}

/// How far the trip computer is off over the same stops and kilometres.
class ComputerDeviation {
  const ComputerDeviation({
    required this.computer,
    required this.calculated,
    required this.stops,
  });

  /// Uses only stops that have both values. Otherwise the two averages would
  /// describe different trips.
  static ComputerDeviation? fromLogs(Iterable<FuelLog> logs) {
    final stats = FuelLogStatistics.fromLogs(
      logs.where((log) => (log.consumptionBordcomputer ?? 0) > 0),
    );
    if (stats.validLogCount == 0) return null;
    return ComputerDeviation(
      computer: stats.averageBordcomputerConsumption,
      calculated: stats.averageConsumption,
      stops: stats.validLogCount,
    );
  }

  final double computer;
  final double calculated;
  final int stops;

  /// Negative when the trip computer promises less than was refuelled.
  double get difference => computer - calculated;
}

/// Decides which stops may appear as a personal best.
///
/// A record is the most extreme value, so it is also where a typing error or
/// a forgotten stop ends up first. Tukey's fences are robust against that:
/// quartiles hardly move when a few entries are wrong. A stop is conspicuous
/// if its volume, distance, consumption or price lies more than twice the
/// spread outside the middle half of the whole logbook. The usual 1.5 would
/// reject honest long trips, 3 lets two merged fillings through. The spread
/// is at least a fifth of the median, so a very regular logbook does not
/// condemn small deviations. Conspicuous stops still count in all totals.
class RecordGuard {
  factory RecordGuard(Iterable<FuelLog> logs) {
    final valid = logs.where((log) => log.isValidForStatistics).toList();
    return RecordGuard._(
      liters: _Fence([for (final log in valid) log.liters]),
      distance: _Fence([for (final log in valid) log.tripKm]),
      consumption: _Fence([
        for (final log in valid) log.consumptionCalculated!,
      ]),
      price: _Fence([for (final log in valid) log.costs / log.liters]),
    );
  }

  const RecordGuard._({
    required _Fence liters,
    required _Fence distance,
    required _Fence consumption,
    required _Fence price,
  }) : _liters = liters,
       _distance = distance,
       _consumption = consumption,
       _price = price;

  final _Fence _liters;
  final _Fence _distance;
  final _Fence _consumption;
  final _Fence _price;

  bool isPlausible(FuelLog log) =>
      log.isValidForStatistics &&
      _liters.allows(log.liters) &&
      _distance.allows(log.tripKm) &&
      _consumption.allows(log.consumptionCalculated!) &&
      _price.allows(log.costs / log.liters);

  /// Topping up less than half of the usual volume says little about the
  /// consumption of that trip, because the tank was not filled to the brim.
  bool isFullEnough(FuelLog log) => log.liters >= _liters.median / 2;
}

class _Fence {
  factory _Fence(List<double> values) {
    // Quartiles of a handful of stops mean nothing yet.
    if (values.length < 8) {
      return const _Fence._(double.negativeInfinity, double.infinity, 0);
    }
    values.sort();
    final q1 = _quantile(values, 0.25);
    final median = _quantile(values, 0.5);
    final q3 = _quantile(values, 0.75);
    final reach = 2 * math.max(q3 - q1, median * 0.2);
    return _Fence._(q1 - reach, q3 + reach, median);
  }

  const _Fence._(this.low, this.high, this.median);

  final double low;
  final double high;
  final double median;

  bool allows(double value) => value >= low && value <= high;

  static double _quantile(List<double> sorted, double q) {
    final position = (sorted.length - 1) * q;
    final below = position.floor();
    final above = position.ceil();
    return sorted[below] + (sorted[above] - sorted[below]) * (position - below);
  }
}

/// Personal bests of a period. On a tie the earlier stop keeps its record,
/// so a duplicated entry changes nothing.
class LogbookRecords {
  const LogbookRecords({
    this.thriftiest,
    this.cheapest,
    this.priciest,
    this.longest,
    this.conspicuous = const [],
  });

  factory LogbookRecords.fromLogs(List<FuelLog> logs, RecordGuard guard) {
    final plausible = logs.where(guard.isPlausible).toList();
    FuelLog? best(double Function(FuelLog) rank, [bool Function(FuelLog)? ok]) {
      FuelLog? winner;
      for (final log in plausible) {
        if (ok != null && !ok(log)) continue;
        if (winner == null || rank(log) > rank(winner)) winner = log;
      }
      return winner;
    }

    return LogbookRecords(
      thriftiest: best((l) => -l.consumptionCalculated!, guard.isFullEnough),
      cheapest: best((l) => -l.costs / l.liters),
      priciest: best((l) => l.costs),
      longest: best((l) => l.tripKm),
      conspicuous: [
        for (final log in logs)
          if (log.isValidForStatistics && !guard.isPlausible(log)) log,
      ],
    );
  }

  final FuelLog? thriftiest;
  final FuelLog? cheapest;
  final FuelLog? priciest;
  final FuelLog? longest;

  /// Valid stops with values too unusual to be sold as a record.
  final List<FuelLog> conspicuous;
}

/// Everything the page shows for one period.
class PeriodInsights {
  const PeriodInsights({
    required this.period,
    required this.logs,
    required this.stats,
    required this.previous,
    required this.isPartialYear,
    required this.buckets,
    required this.monthlyCosts,
    required this.computer,
    required this.records,
  });

  final StatsPeriod period;

  /// Oldest first.
  final List<FuelLog> logs;
  final FuelLogStatistics stats;

  /// The same section one year earlier, null unless fairly comparable.
  final FuelLogStatistics? previous;

  /// The chosen year is still running; [previous] is cut at the same day.
  final bool isPartialYear;
  final List<PeriodBucket> buckets;

  /// Total cost by calendar months between the first and last recorded one.
  final double monthlyCosts;
  final ComputerDeviation? computer;
  final LogbookRecords records;
}

class LogbookInsights {
  /// Requires at least one valid stop.
  LogbookInsights(this.book)
    : _logs = book.validLogs.reversed.toList(growable: false),
      _guard = RecordGuard(book.validLogs);

  /// Both sections need a few stops before a comparison says anything.
  static const minStopsToCompare = 3;

  final Logbook book;
  final List<FuelLog> _logs;
  final RecordGuard _guard;
  final _cache = <StatsPeriod, PeriodInsights>{};

  late final DateTime oldest = logDay(_logs.first);
  late final DateTime newest = logDay(_logs.last);

  late final List<StatsPeriod> periods = List.unmodifiable([
    StatsPeriod.recent,
    StatsPeriod.all,
    for (final year in book.years.keys.toList().reversed)
      StatsPeriod.year(int.parse(year)),
  ]);

  PeriodInsights of(StatsPeriod period) =>
      _cache[period] ??= _calculate(period);

  List<FuelLog> _within(DayRange range) =>
      List.unmodifiable(_logs.where((log) => range.contains(logDay(log))));

  PeriodInsights _calculate(StatsPeriod period) {
    final range = periodRange(period, oldest, newest);
    final logs = _within(range);
    final stats = FuelLogStatistics.fromLogs(logs);
    final before = previousRange(period, oldest, newest);
    final previous = before == null
        ? null
        : FuelLogStatistics.fromLogs(_within(before));
    final comparable =
        previous != null &&
        previous.validLogCount >= minStopsToCompare &&
        stats.validLogCount >= minStopsToCompare;
    final first = range.start.isBefore(oldest) ? oldest : range.start;
    return PeriodInsights(
      period: period,
      logs: logs,
      stats: stats,
      previous: comparable ? previous : null,
      isPartialYear:
          period.year != null &&
          range.end != DateTime.utc(period.year!, 12, 31),
      buckets: period.isAll
          ? yearBuckets(book.years)
          : monthBuckets(book.months, range.start),
      monthlyCosts: stats.totalCosts / monthsBetween(first, range.end),
      computer: ComputerDeviation.fromLogs(logs),
      records: LogbookRecords.fromLogs(logs, _guard),
    );
  }
}

/// Calendar months touched by both days, inclusive.
int monthsBetween(DateTime first, DateTime last) =>
    (last.year - first.year) * 12 + last.month - first.month + 1;

/// Twelve bars from [start]. Months without a stop stay visible as gaps.
List<PeriodBucket> monthBuckets(
  Map<String, FuelLogStatistics> months,
  DateTime start,
) => [
  for (var i = 0; i < 12; i++)
    if (DateTime.utc(start.year, start.month + i) case final month)
      PeriodBucket(
        month,
        months[month.toIso8601String().substring(0, 7)],
        isYear: false,
      ),
];

/// One bar per calendar year, including years without a stop in between.
List<PeriodBucket> yearBuckets(Map<String, FuelLogStatistics> years) {
  if (years.isEmpty) return const [];
  final keys = years.keys.map(int.parse).toList()..sort();
  return [
    for (var year = keys.first; year <= keys.last; year++)
      PeriodBucket(
        DateTime.utc(year),
        years['$year'.padLeft(4, '0')],
        isYear: true,
      ),
  ];
}
