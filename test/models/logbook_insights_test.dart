import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:dieseldusel/models/logbook_insights.dart';
import 'package:flutter_test/flutter_test.dart';

FuelLog _log(
  String date, {
  double km = 700,
  double liters = 49,
  double costs = 80,
  double? computer,
  int? id,
}) => FuelLog(
  id: id,
  date: date,
  totalKm: 100000,
  tripKm: km,
  liters: liters,
  costs: costs,
  euroPerLiter: 0,
  consumptionBordcomputer: computer,
);

/// Logbook reads are newest first.
LogbookInsights _insights(List<FuelLog> logs) => LogbookInsights(
  Logbook(logs.toList()..sort((a, b) => b.date.compareTo(a.date))),
);

String _month(int year, int month) =>
    '$year-${month.toString().padLeft(2, '0')}';

void main() {
  group('periods', () {
    test('twelve months are whole calendar months up to the newest stop', () {
      final range = periodRange(
        StatsPeriod.recent,
        DateTime.utc(2021, 12, 5),
        DateTime.utc(2026, 12, 19),
      );
      expect(
        range,
        DayRange(DateTime.utc(2026, 1), DateTime.utc(2026, 12, 19)),
      );
      expect(
        previousRange(
          StatsPeriod.recent,
          DateTime.utc(2021, 12, 5),
          DateTime.utc(2026, 12, 19),
        ),
        DayRange(DateTime.utc(2025, 1), DateTime.utc(2025, 12, 19)),
      );
    });

    test('a running year is compared up to the same day only', () {
      final oldest = DateTime.utc(2024, 1, 3);
      final newest = DateTime.utc(2026, 3, 10);
      expect(
        previousRange(const StatsPeriod.year(2026), oldest, newest),
        DayRange(DateTime.utc(2025), DateTime.utc(2025, 3, 10)),
      );
      expect(
        previousRange(const StatsPeriod.year(2025), oldest, newest),
        DayRange(DateTime.utc(2024), DateTime.utc(2024, 12, 31)),
      );
    });

    test('nothing is compared with a year the logbook does not cover', () {
      final oldest = DateTime.utc(2021, 12, 5);
      final newest = DateTime.utc(2026, 12, 19);
      expect(
        previousRange(const StatsPeriod.year(2022), oldest, newest),
        isNull,
      );
      expect(
        previousRange(const StatsPeriod.year(2023), oldest, newest),
        isNotNull,
      );
      expect(previousRange(StatsPeriod.all, oldest, newest), isNull);
      // Two weeks of tolerance, not more.
      DayRange? from(int day) => previousRange(
        const StatsPeriod.year(2023),
        DateTime.utc(2022, 1, day),
        newest,
      );
      expect(from(15), isNotNull);
      expect(from(16), isNull);
    });

    test('a leap day ends on 28 February one year earlier', () {
      expect(yearEarlier(DateTime.utc(2024, 2, 29)), DateTime.utc(2023, 2, 28));
      expect(yearEarlier(DateTime.utc(2025, 2, 28)), DateTime.utc(2024, 2, 28));
    });

    test('stops after the same day of the previous year stay out', () {
      final insights = _insights([
        for (var m = 1; m <= 12; m++) _log('${_month(2025, m)}-01'),
        for (var m = 1; m <= 3; m++) _log('${_month(2026, m)}-10', costs: 90),
      ]).of(const StatsPeriod.year(2026));
      expect(insights.stats.validLogCount, 3);
      expect(insights.previous!.validLogCount, 3);
      expect(insights.previous!.totalCosts, 240);
      expect(insights.isPartialYear, isTrue);
    });

    test('too few stops are no basis for a comparison', () {
      final insights = _insights([
        _log('2025-01-01'),
        _log('2025-02-01'),
        for (var m = 1; m <= 3; m++) _log('${_month(2026, m)}-10'),
      ]);
      expect(insights.of(const StatsPeriod.year(2026)).previous, isNull);
    });

    test('lists every year with valid stops, newest first', () {
      final insights = _insights([
        _log('2022-05-01'),
        _log('2023-05-01', liters: 0),
        _log('2024-05-01'),
      ]);
      expect(insights.periods.map((p) => p.label), [
        '12 Monate',
        'Gesamt',
        '2024',
        '2022',
      ]);
    });
  });

  group('sums', () {
    test('months are weighted and empty months stay visible', () {
      final insights = _insights([
        _log('2026-01-04', km: 1000, liters: 60, costs: 120),
        _log('2026-01-20', km: 500, liters: 15, costs: 15),
        _log('2026-04-02', costs: 81),
      ]).of(const StatsPeriod.year(2026));
      expect(insights.buckets, hasLength(12));
      final january = insights.buckets.first;
      expect(january.stats!.averagePricePerLiter, 1.8);
      expect(january.stats!.averageConsumption, 5);
      expect(january.costs, 135);
      expect(insights.buckets[1].stats, isNull);
      // January to April, two of them without a stop.
      expect(insights.monthlyCosts, 216 / 4);
    });

    test('the whole logbook is grouped by year', () {
      final insights = _insights([
        _log('2022-12-05'),
        _log('2024-02-05'),
        _log('2024-03-05'),
      ]).of(StatsPeriod.all);
      expect(insights.buckets.map((b) => b.costs), [80, 0, 160]);
      expect(insights.monthlyCosts, 240 / 16);
      expect(insights.previous, isNull);
    });

    test('the trip computer is judged by the same trips only', () {
      final deviation = ComputerDeviation.fromLogs([
        _log('2026-01-01', km: 1000, liters: 70, computer: 6.5),
        _log('2026-01-10', km: 500, liters: 40, computer: 8),
        // No reading: must not shift the calculated side.
        _log('2026-01-20', km: 500, liters: 100),
        _log('2026-01-21', km: 500, liters: 0, computer: 3),
      ])!;
      expect(deviation.stops, 2);
      expect(deviation.computer, closeTo(7, 1e-9));
      expect(deviation.calculated, closeTo(110 / 15, 1e-9));
      expect(deviation.difference, closeTo(7 - 110 / 15, 1e-9));
      expect(ComputerDeviation.fromLogs([_log('2026-01-01')]), isNull);
    });
  });

  group('records', () {
    final ordinary = [
      for (var i = 0; i < 24; i++)
        _log(
          '${_month(2024 + i ~/ 12, i % 12 + 1)}-05',
          km: 560.0 + i * 12,
          liters: 42.0 + i * 0.7,
          costs: (42 + i * 0.7) * (1.55 + i % 5 * 0.05),
          id: i,
        ),
    ];

    test('errors, legacy zeroes and merged fillings never win', () {
      final broken = [
        _log('2024-06-01', liters: 0, costs: 0),
        _log('2024-06-02', costs: 0),
        _log('2024-06-03', km: 1645.6, liters: 111.6, costs: 190),
        _log('2024-06-04', costs: 8),
        _log('2024-06-05', km: 7000),
      ];
      final clean = _insights(ordinary).of(StatsPeriod.all).records;
      final records = _insights([
        ...ordinary,
        ...broken,
      ]).of(StatsPeriod.all).records;
      expect(clean.conspicuous, isEmpty);
      expect(records.conspicuous, broken.skip(2));
      expect(records.thriftiest!.id, clean.thriftiest!.id);
      expect(records.cheapest!.id, clean.cheapest!.id);
      expect(records.priciest!.id, clean.priciest!.id);
      expect(records.longest!.id, clean.longest!.id);
      expect(records.longest!.tripKm, 836);
    });

    test('an honest long trip and a cheap litre remain records', () {
      final records = _insights([
        ...ordinary,
        _log('2025-07-01', km: 980, liters: 58, costs: 95, id: 100),
        _log('2025-07-02', liters: 50, costs: 65, id: 101),
      ]).of(StatsPeriod.all).records;
      expect(records.longest!.id, 100);
      expect(records.thriftiest!.id, 100);
      expect(records.cheapest!.id, 101);
      expect(records.conspicuous, isEmpty);
    });

    test('a small top-up is no thrifty trip', () {
      final records = _insights([
        ...ordinary,
        _log('2025-07-01', km: 420, liters: 20, costs: 33, id: 100),
      ]).of(StatsPeriod.all).records;
      expect(records.thriftiest!.id, isNot(100));
    });

    test('the first of two identical entries keeps the record', () {
      final records = LogbookRecords.fromLogs([
        _log('2025-01-01', id: 1),
        _log('2025-01-01', id: 2),
      ], RecordGuard(ordinary));
      expect(records.longest!.id, 1);
      expect(records.priciest!.id, 1);
    });

    test('a few stops have records without any fence', () {
      final records = _insights([
        _log('2025-01-01', km: 200, id: 1),
        _log('2025-02-01', km: 900, id: 2),
      ]).of(StatsPeriod.all).records;
      expect(records.longest!.id, 2);
      expect(records.conspicuous, isEmpty);
    });
  });
}
