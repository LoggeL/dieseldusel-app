import 'fuel_log.dart';

/// Pure, reusable aggregate calculations for fuel logs.
class FuelLogStatistics {
  final double totalCosts;
  final double totalLiters;
  final double totalKm;
  final double averageConsumption;
  final double averageBordcomputerConsumption;
  final double averagePricePerLiter;
  final int validLogCount;
  final int ignoredLogCount;

  const FuelLogStatistics({
    required this.totalCosts,
    required this.totalLiters,
    required this.totalKm,
    required this.averageConsumption,
    required this.averageBordcomputerConsumption,
    required this.averagePricePerLiter,
    required this.validLogCount,
    required this.ignoredLogCount,
  });

  factory FuelLogStatistics.fromLogs(Iterable<FuelLog> logs) {
    var totalCosts = 0.0;
    var totalLiters = 0.0;
    var totalKm = 0.0;
    var bordcomputerWeightedSum = 0.0;
    var bordcomputerKm = 0.0;
    var validLogCount = 0;
    var ignoredLogCount = 0;

    for (final log in logs) {
      if (!log.isValidForStatistics) {
        ignoredLogCount++;
        continue;
      }

      validLogCount++;
      totalCosts += log.costs;
      totalLiters += log.liters;
      totalKm += log.tripKm;

      final bordcomputer = log.consumptionBordcomputer;
      if (bordcomputer != null && bordcomputer > 0) {
        bordcomputerWeightedSum += bordcomputer * log.tripKm;
        bordcomputerKm += log.tripKm;
      }
    }

    return FuelLogStatistics(
      totalCosts: totalCosts,
      totalLiters: totalLiters,
      totalKm: totalKm,
      averageConsumption: totalKm > 0 ? totalLiters / totalKm * 100 : 0,
      averageBordcomputerConsumption: bordcomputerKm > 0
          ? bordcomputerWeightedSum / bordcomputerKm
          : 0,
      averagePricePerLiter: totalLiters > 0 ? totalCosts / totalLiters : 0,
      validLogCount: validLogCount,
      ignoredLogCount: ignoredLogCount,
    );
  }

  Map<String, double> toLegacyMap() {
    return {
      'total_costs': totalCosts,
      'total_liters': totalLiters,
      'avg_consumption': averageConsumption,
      'avg_consumption_bc': averageBordcomputerConsumption,
      'avg_price': averagePricePerLiter,
      'total_km': totalKm,
    };
  }
}
