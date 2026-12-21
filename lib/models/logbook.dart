import 'fuel_log.dart';
import 'fuel_log_statistics.dart';
import 'scan_photo.dart';

/// One consistent, newest-first database read for all tabs. Periods are
/// calculated only when requested and never mix different reads.
class Logbook {
  Logbook(
    Iterable<FuelLog> entries, {
    Map<int, List<ScanPhoto>> photos = const {},
    this.photoError = false,
  }) : _photos = {
         for (final entry in entries)
           if (photos.containsKey(entry.id))
             entry.id!: List<ScanPhoto>.unmodifiable(photos[entry.id]!),
       },
       logs = List.unmodifiable(entries),
       isLoading = false,
       hasError = false;

  Logbook.loading()
    : _photos = const {},
      photoError = false,
      logs = const [],
      isLoading = true,
      hasError = false;

  Logbook.failed()
    : _photos = const {},
      photoError = false,
      logs = const [],
      isLoading = false,
      hasError = true;

  final Map<int, List<ScanPhoto>> _photos;
  final bool photoError;
  List<ScanPhoto> photosFor(int? id) => _photos[id] ?? const [];
  int get photoCount =>
      _photos.values.fold(0, (n, photos) => n + photos.length);

  final List<FuelLog> logs;
  final bool isLoading;
  final bool hasError;

  late final FuelLogStatistics stats = FuelLogStatistics.fromLogs(logs);
  late final List<FuelLog> validLogs = List.unmodifiable(
    logs.where((log) => log.isValidForStatistics),
  );
  late final Map<String, FuelLogStatistics> months = _periods(7);
  late final Map<String, FuelLogStatistics> years = _periods(4);

  Map<String, FuelLogStatistics> _periods(int prefixLength) {
    final groups = <String, List<FuelLog>>{};
    // Valid logs have an ISO calendar date. Iterating oldest first also
    // produces the ascending order needed by the chart.
    for (final log in validLogs.reversed) {
      final period = log.date.trim().substring(0, prefixLength);
      (groups[period] ??= []).add(log);
    }
    return Map.unmodifiable(
      groups.map(
        (key, logs) => MapEntry(key, FuelLogStatistics.fromLogs(logs)),
      ),
    );
  }
}
