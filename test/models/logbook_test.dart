import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'periods and totals use the same complete stops, including duplicates',
    () {
      final stop = FuelLog(
        date: '2025-03-20',
        totalKm: 28000,
        tripKm: 100,
        liters: 10,
        costs: 15,
        euroPerLiter: 0,
        consumptionBordcomputer: 0,
      );
      final source = [
        stop,
        stop,
        stop.copyWith(date: '2025-02-01', liters: 0, costs: 0),
        stop.copyWith(
          date: '2024-12-01',
          tripKm: 300,
          consumptionBordcomputer: 4.5,
        ),
      ];
      final book = Logbook(source);
      source.clear();

      expect(book.logs.length, 4);
      expect(book.validLogs.length, 3);
      expect(book.stats.ignoredLogCount, 1);
      expect(book.stats.averagePricePerLiter, 1.5);
      expect(book.stats.averageBordcomputerConsumption, 4.5);
      expect(book.stats.averageConsumption, 6);
      expect(book.months.keys, ['2024-12', '2025-03']);
      expect(book.years.keys, ['2024', '2025']);
      expect(book.months['2025-03']!.totalLiters, 20);
      expect(book.years['2025']!.totalCosts, 30);
      expect(
        book.years.values.fold(0.0, (n, stats) => n + stats.totalKm),
        book.stats.totalKm,
      );
      expect(book.logs.clear, throwsUnsupportedError);
      expect(book.months.clear, throwsUnsupportedError);
    },
  );
}
