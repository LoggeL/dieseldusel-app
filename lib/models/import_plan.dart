import 'fuel_log.dart';

/// An additive comparison against a specific database snapshot. File order
/// and the multiplicity of identical entries are both significant.
class ImportPlan {
  final List<FuelLog> additions;
  final int existingCount;
  final int incompleteCount;
  final int duplicateCount;
  final int conflictCount;

  int get newCount => additions.length;

  const ImportPlan._({
    required this.additions,
    required this.existingCount,
    required this.incompleteCount,
    required this.duplicateCount,
    required this.conflictCount,
  });

  factory ImportPlan.compare({
    required Iterable<FuelLog> stored,
    required Iterable<FuelLog> incoming,
  }) {
    final remaining = <_Content, int>{};
    final timestamps = <(_Content, String), int>{};
    final variants = <(String, int), Set<_Content>>{};
    for (final log in stored) {
      final key = _content(log);
      remaining[key] = (remaining[key] ?? 0) + 1;
      if (log.createdAt case final time?) {
        final stamp = (key, time);
        timestamps[stamp] = (timestamps[stamp] ?? 0) + 1;
      }
      (variants[(log.date, log.totalKm)] ??= {}).add(key);
    }

    final seen = <_Content>{};
    final pending = <FuelLog>[];
    var existing = 0;
    var duplicates = 0;
    for (final log in incoming) {
      final issues = log.importIssues;
      if (issues.isNotEmpty) throw FuelLogValidationException(issues);

      final key = _content(log);
      if (!seen.add(key)) duplicates++;
      // When only one of two identical JSON copies exists, keep the missing
      // copy's timestamp. A timestamp alone never causes an extra insert.
      final time = log.createdAt;
      if (time != null && _consume(timestamps, (key, time))) {
        _consume(remaining, key);
        existing++;
      } else {
        pending.add(log);
      }
    }

    final additions = <FuelLog>[];
    var incomplete = 0;
    var conflicts = 0;
    for (final log in pending) {
      final key = _content(log);
      if (_consume(remaining, key)) {
        existing++;
        continue;
      }

      final atOdometer = variants[(log.date, log.totalKm)] ??= {};
      atOdometer.add(key);
      if (atOdometer.length > 1) conflicts++;
      if (!log.isValidForStatistics) incomplete++;
      additions.add(log);
    }
    return ImportPlan._(
      additions: List.unmodifiable(additions),
      existingCount: existing,
      incompleteCount: incomplete,
      duplicateCount: duplicates,
      conflictCount: conflicts,
    );
  }
}

bool _consume<K>(Map<K, int> counts, K key) {
  final available = counts[key] ?? 0;
  if (available == 0) return false;
  counts[key] = available - 1;
  return true;
}

// Use the eight lossless export fields. Local row IDs and creation timestamps
// do not identify an entry across devices or a CSV round trip.
typedef _Content = (
  String,
  int,
  double,
  double,
  double,
  double,
  double?,
  String,
);

_Content _content(FuelLog log) => (
  log.date,
  log.totalKm,
  log.tripKm,
  log.liters,
  log.costs,
  log.euroPerLiter,
  log.consumptionBordcomputer,
  log.note,
);
