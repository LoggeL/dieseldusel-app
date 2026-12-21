import '../utils/app_date.dart';
import '../utils/app_number.dart';
import 'fuel_entry.dart';
import 'fuel_log.dart';

enum ScanKind { dashboard, receipt }

/// Accept only values that belong to this photo. A failed retry leaves the
/// earlier result intact, a successful retry cannot mix two different photos.
class ScanSession {
  final _photos = <ScanKind, String>{};
  final _values = <EntryField, num>{};
  String? _date;

  String? get date => _date;
  bool get isEmpty => _photos.isEmpty;
  bool get complete => _photos.length == ScanKind.values.length;
  String? get firstImage => _photos.values.firstOrNull;
  String? get secondImage => complete ? _photos.values.last : null;
  bool has(ScanKind kind) => _photos.containsKey(kind);
  num? value(EntryField field) => _values[field];

  static const dashboard = {
    EntryField.odometer: 'total_km',
    EntryField.trip: 'trip_km',
    EntryField.computer: 'consumption',
  };

  static const receipt = {
    EntryField.liters: 'liters',
    EntryField.costs: 'total_cost',
    EntryField.price: 'price_per_liter',
  };

  static Iterable<EntryField> fields(ScanKind kind) =>
      (kind == ScanKind.dashboard ? dashboard : receipt).keys;

  void accept(ScanKind kind, String path, Map<String, dynamic> data) {
    final keys = kind == ScanKind.dashboard ? dashboard : receipt;
    final values = <EntryField, num>{};
    for (final field in keys.keys) {
      final raw = data[keys[field]];
      if (raw is! num && raw is! String) continue;
      final value = field == EntryField.odometer
          ? tryParseAppInt(raw)
          : tryParseAppDouble(raw);
      if (value != null && value > 0 && value <= field.limit) {
        values[field] = value;
      }
    }
    final rawDate = data['date'];
    final date =
        kind == ScanKind.receipt &&
            rawDate is String &&
            tryParseAppDate(rawDate) != null
        ? normalizeAppDate(rawDate)
        : null;
    if (values.isEmpty && date == null) {
      throw FormatException(
        kind == ScanKind.dashboard
            ? 'Keine Werte erkannt. Fotografiere die Anzeigen ohne Spiegelungen.'
            : 'Keine Werte erkannt. Fotografiere den ganzen Beleg bei gutem Licht.',
      );
    }
    _photos[kind] = path;
    if (kind == ScanKind.receipt) _date = date;
    for (final field in keys.keys) {
      _values.remove(field);
    }
    _values.addAll(values);
  }

  /// Never persisted directly. The entry form shows missing values as blanks,
  /// computes a missing receipt value where possible and validates before save.
  FuelLog? toDraft() {
    if (isEmpty) return null;
    return FuelLog(
      date: _date ?? '',
      totalKm: value(EntryField.odometer)?.toInt() ?? 0,
      tripKm: value(EntryField.trip)?.toDouble() ?? 0,
      liters: value(EntryField.liters)?.toDouble() ?? 0,
      costs: value(EntryField.costs)?.toDouble() ?? 0,
      euroPerLiter: value(EntryField.price)?.toDouble() ?? 0,
      consumptionBordcomputer: value(EntryField.computer)?.toDouble(),
    );
  }
}
