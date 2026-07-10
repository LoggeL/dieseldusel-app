import 'package:csv/csv.dart';
import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/fuel_log_statistics.dart';
import 'package:flutter_test/flutter_test.dart';

FuelLog _log({
  required double tripKm,
  required double liters,
  required double costs,
  required double price,
  double? bordcomputer,
  String note = '',
}) {
  return FuelLog(
    date: '2026-03-08',
    totalKm: 150000,
    tripKm: tripKm,
    liters: liters,
    costs: costs,
    euroPerLiter: price,
    consumptionBordcomputer: bordcomputer,
    note: note,
  );
}

void main() {
  test('validated factory reports domain invariant failures', () {
    expect(
      () => FuelLog.validated(
        date: '2026-02-30',
        totalKm: 10,
        tripKm: 0,
        liters: double.nan,
        costs: -1,
        euroPerLiter: 0,
      ),
      throwsA(isA<FuelLogValidationException>()),
    );
  });

  test('statistics are weighted and exclude invalid partial rows', () {
    final stats = FuelLogStatistics.fromLogs([
      _log(tripKm: 100, liters: 10, costs: 20, price: 2, bordcomputer: 8),
      _log(tripKm: 300, liters: 30, costs: 45, price: 1.5, bordcomputer: 6),
      _log(tripKm: 0, liters: 50, costs: 100, price: 2),
    ]);

    expect(stats.validLogCount, 2);
    expect(stats.ignoredLogCount, 1);
    expect(stats.totalLiters, 40);
    expect(stats.totalKm, 400);
    expect(stats.averageConsumption, 10);
    expect(stats.averageBordcomputerConsumption, 6.5);
    expect(stats.averagePricePerLiter, 1.625);
  });

  test('CSV export preserves quoted separators, quotes, and line breaks', () {
    final row = _log(
      tripKm: 100,
      liters: 10,
      costs: 20,
      price: 2,
      note: 'Shell; "Nord"\nZapfsäule 3',
    ).toCsvRow();

    final decoded = const CsvToListConverter(
      fieldDelimiter: ';',
      eol: '\n',
      shouldParseNumbers: false,
    ).convert(row);
    expect(decoded.single[7], 'Shell; "Nord"\nZapfsäule 3');
  });

  test('complete backup serialization retains creation time', () {
    final log = _log(
      tripKm: 100,
      liters: 10,
      costs: 20,
      price: 2,
    ).copyWith(createdAt: '2026-03-08T12:00:00Z');

    expect(log.toBackupMap()['created_at'], '2026-03-08T12:00:00Z');
  });
}
