import 'fuel_log.dart';

/// An additive comparison against a specific database snapshot. File order
/// and the multiplicity of identical entries are both significant.
class ImportPlan {
  final List<FuelLog> additions;

  /// Stored counterpart of each incoming row, in file order. Null means
  /// this copy is missing. ZIP restores use this to attach photos even
  /// when an earlier CSV import assigned different IDs.
  final List<FuelLog?> matches;
  final int incompleteCount;
  final int duplicateCount;
  final int conflictCount;

  int get newCount => additions.length;
  int get existingCount => matches.length - newCount;

  const ImportPlan._({
    required this.additions,
    required this.matches,
    required this.incompleteCount,
    required this.duplicateCount,
    required this.conflictCount,
  });

  factory ImportPlan.compare({
    required Iterable<FuelLog> stored,
    required Iterable<FuelLog> incoming,
  }) {
    final remaining = <_Content, Map<String?, List<FuelLog>>>{};
    final variants = <(String, int), Set<_Content>>{};
    for (final log in stored) {
      final key = _content(log);
      final byTime = remaining[key] ??= {};
      (byTime[log.createdAt] ??= []).add(log);
      (variants[(log.date, log.totalKm)] ??= {}).add(key);
    }

    final rows = incoming.toList(growable: false);
    final matches = List<FuelLog?>.filled(rows.length, null);
    final seen = <_Content>{};
    var duplicates = 0;
    // Both sides are newest first. Match oldest copies first so any new
    // copies inserted with higher local IDs remain in the same order.
    for (var index = rows.length - 1; index >= 0; index--) {
      final log = rows[index];
      final issues = log.importIssues;
      if (issues.isNotEmpty) throw FuelLogValidationException(issues);

      final key = _content(log);
      if (!seen.add(key)) duplicates++;
      // When only one of two identical JSON copies exists, keep the missing
      // copy's timestamp. A timestamp alone never causes an extra insert.
      final time = log.createdAt;
      if (time != null) {
        matches[index] = _take(remaining[key], time);
      }
    }

    for (var index = rows.length - 1; index >= 0; index--) {
      if (matches[index] != null) continue;
      final byTime = remaining[_content(rows[index])];
      if (byTime != null && byTime.isNotEmpty) {
        matches[index] = _take(byTime, byTime.keys.last);
      }
    }

    // CSV omits timestamps, while newly restored ZIP copies retain them.
    // Keep ties stable across the next restore by pairing indistinguishable
    // rows in local ID order. New copies receive the highest IDs.
    if (duplicates > 0) {
      final groups = <(_Content, String?), List<int>>{};
      for (final (index, log) in rows.indexed) {
        (groups[(_content(log), log.createdAt)] ??= []).add(index);
      }
      for (final group in groups.values) {
        if (group.length == 1) continue;
        final copies = group.map((i) => matches[i]).toList()
          ..sort((a, b) {
            if (a == null || b == null) {
              return a == b ? 0 : (a == null ? -1 : 1);
            }
            return (b.id ?? 0).compareTo(a.id ?? 0);
          });
        for (final (i, index) in group.indexed) {
          matches[index] = copies[i];
        }
      }
    }

    final additions = <FuelLog>[];
    var incomplete = 0;
    var conflicts = 0;
    for (final (index, log) in rows.indexed) {
      if (matches[index] != null) continue;
      final key = _content(log);
      final atOdometer = variants[(log.date, log.totalKm)] ??= {};
      atOdometer.add(key);
      if (atOdometer.length > 1) conflicts++;
      if (!log.isValidForStatistics) incomplete++;
      additions.add(log);
    }
    return ImportPlan._(
      additions: List.unmodifiable(additions),
      matches: List.unmodifiable(matches),
      incompleteCount: incomplete,
      duplicateCount: duplicates,
      conflictCount: conflicts,
    );
  }
}

FuelLog? _take(Map<String?, List<FuelLog>>? byTime, String? time) {
  final copies = byTime?[time];
  if (copies == null) return null;
  final log = copies.removeLast();
  if (copies.isEmpty) byTime!.remove(time);
  return log;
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
