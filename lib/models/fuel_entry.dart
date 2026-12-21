import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../utils/app_date.dart';
import '../utils/app_number.dart';
import 'fuel_log.dart';
import 'fuel_log_statistics.dart';
import 'logbook.dart';

enum EntryField {
  odometer('Kilometerstand', 'km', 9999999),
  trip('Trip', 'km', 10000),
  liters('Menge', 'L', 500),
  costs('Betrag', '€', 10000),
  price('Literpreis', '€/L', 10),
  computer('Bordcomputer', 'L/100 km', 100);

  const EntryField(this.label, this.unit, this.limit);

  final String label;
  final String unit;
  final int limit;

  num? read(FuelLog log) => switch (this) {
    odometer => log.totalKm,
    trip => log.tripKm,
    liters => log.liters,
    costs => log.costs,
    price => log.euroPerLiter,
    computer => log.consumptionBordcomputer,
  };
}

/// Form state shared by a new entry, a partial scan and an existing row.
/// An explicit zero in a saved row differs from an unread value in a scan.
class FuelEntry {
  FuelEntry([this.initial]) {
    final log = initial;
    date = log == null ? null : tryParseAppDate(log.date);
    if (!isEditing) date ??= DateTime.now();
    note = log?.note ?? '';
    for (final field in EntryField.values) {
      final value = log == null ? null : field.read(log);
      _text[field] = value == null || (!isEditing && value == 0)
          ? ''
          : _format(value);
    }
    if (!isEditing) _fillMissing();
    _initialText = Map.of(_text);
    _initialDate = date;
  }

  final FuelLog? initial;
  final _text = <EntryField, String>{};
  late final Map<EntryField, String> _initialText;
  late final DateTime? _initialDate;
  late String note;
  DateTime? date;
  EntryField? _calculated;
  final _scanned = <EntryField>{};
  bool _datePicked = false;
  bool _dateScanned = false;

  bool get dateIsDefault => !isEditing && !_datePicked && !_dateScanned;

  void pickDate(DateTime value) {
    date = value;
    _datePicked = true;
  }

  /// Replace only readings that still belong to an earlier scan of the same
  /// type. In particular, keep corrections made while the upload was running.
  void applyScan(
    Iterable<EntryField> sourceFields,
    Map<EntryField, num> values, {
    DateTime? date,
  }) {
    if (isEditing) return;
    if (sourceFields.contains(EntryField.liters)) {
      if (!_datePicked) {
        this.date = date ?? _initialDate;
        _dateScanned = date != null;
      }
      if (_calculated case final previous?) {
        _text[previous] = '';
        _calculated = null;
      }
    }
    for (final field in sourceFields) {
      if (_scanned.remove(field)) _text[field] = '';
      final value = values[field];
      if (value != null && text(field).isEmpty) {
        _text[field] = _format(value);
        _scanned.add(field);
      }
    }
    _fillMissing();
  }

  bool get isEditing => initial?.id != null;
  EntryField? get calculated => _calculated;
  String text(EntryField field) => _text[field]!;
  bool get hasChanges =>
      date != _initialDate ||
      note != (initial?.note ?? '') ||
      _text.keys.any((field) => _text[field] != _initialText[field]);

  bool get hasLegacyZeros =>
      isEditing && EntryField.values.any((field) => field.read(initial!) == 0);

  static String _format(num value) =>
      value.toString().replaceFirst(RegExp(r'\.0$'), '').replaceAll('.', ',');

  num? _value(EntryField field) {
    // Reuse untouched database values, including precision beyond the UI's
    // normal display precision. Only calculated values are rounded.
    if (isEditing && text(field) == _initialText[field]) {
      return field.read(initial!);
    }
    return field == EntryField.odometer
        ? tryParseAppInt(text(field))
        : tryParseAppDouble(text(field));
  }

  /// The number in a field once it is complete and usable, else null.
  double? reading(EntryField field) {
    final value = _value(field);
    return value == null || value <= 0 || error(field) != null
        ? null
        : value.toDouble();
  }

  /// What liters × unit price would cost, but only when all three readings
  /// were entered and the amount clearly contradicts the other two.
  double? get contradictingCosts {
    final liters = reading(EntryField.liters);
    final costs = reading(EntryField.costs);
    final price = reading(EntryField.price);
    if (liters == null || costs == null || price == null) return null;
    final expected = liters * price;
    final tolerance = math.max(0.2, costs * 0.01);
    return (expected - costs).abs() > tolerance ? expected : null;
  }

  String? error(EntryField field) {
    if (text(field).trim().isEmpty) {
      return field == EntryField.computer ? null : 'Bitte ausfüllen';
    }
    final value = _value(field);
    if (value == null || !value.isFinite) {
      return field == EntryField.odometer ? 'Nur ganze km' : 'Zahl prüfen';
    }
    if (isEditing && field.read(initial!) == value && value >= 0) return null;
    if (value <= 0) return 'Größer als 0';
    if (value > field.limit) return 'Wert prüfen';
    return null;
  }

  double? get consumption {
    final liters = _value(EntryField.liters);
    final trip = _value(EntryField.trip);
    if (liters == null || liters <= 0 || trip == null || trip <= 0) return null;
    return liters / trip * 100;
  }

  static const receiptFields = [
    EntryField.liters,
    EntryField.costs,
    EntryField.price,
  ];

  void change(EntryField field, String value) {
    _scanned.remove(field);
    _text[field] = value;
    if (!receiptFields.contains(field)) return;
    if (_calculated == field) {
      // As soon as a user edits a calculated value it belongs to them.
      _calculated = null;
    } else if (_calculated case final previous?) {
      _text[previous] = '';
      _calculated = null;
    }
    if (value.trim().isNotEmpty) _fillMissing();
  }

  /// A saved zero is only replaced on an explicit calculation request.
  EntryField? get canCalculate {
    for (final target in receiptFields) {
      if ((text(target).trim().isEmpty ||
              (isEditing &&
                  target.read(initial!) == 0 &&
                  _value(target) == 0)) &&
          _result(target) != null) {
        return target;
      }
    }
    return null;
  }

  void _fillMissing() {
    final target = canCalculate;
    if (target != null && text(target).trim().isEmpty) calculate();
  }

  void calculate() {
    final target = canCalculate;
    if (target == null) return;
    _text[target] = _format(_result(target)!);
    _calculated = target;
  }

  double? _result(EntryField target) {
    final liters = _value(EntryField.liters);
    final costs = _value(EntryField.costs);
    final price = _value(EntryField.price);
    final value = switch (target) {
      EntryField.liters
          when costs != null && costs > 0 && price != null && price > 0 =>
        costs / price,
      EntryField.costs
          when liters != null && liters > 0 && price != null && price > 0 =>
        liters * price,
      EntryField.price
          when costs != null && costs > 0 && liters != null && liters > 0 =>
        costs / liters,
      _ => null,
    };
    if (value == null || !value.isFinite || value > target.limit) return null;
    final rounded = double.parse(
      value.toStringAsFixed(target == EntryField.price ? 3 : 2),
    );
    return rounded > 0 ? rounded : null;
  }

  FuelLog toLog() {
    if (date == null ||
        EntryField.values.any((field) => error(field) != null)) {
      throw StateError('Bitte prüfe die markierten Felder.');
    }
    return FuelLog(
      id: initial?.id,
      createdAt: initial?.createdAt,
      date: DateFormat('yyyy-MM-dd').format(date!),
      totalKm: _value(EntryField.odometer)!.toInt(),
      tripKm: _value(EntryField.trip)!.toDouble(),
      liters: _value(EntryField.liters)!.toDouble(),
      costs: _value(EntryField.costs)!.toDouble(),
      euroPerLiter: _value(EntryField.price)!.toDouble(),
      consumptionBordcomputer: _value(EntryField.computer)?.toDouble(),
      note: isEditing ? note : note.trim(),
    );
  }
}

enum ConsumptionOutlier { low, high }

/// How a stop compares with all others before it. [since] is the last stop
/// that was at least as good (or bad); null means there never was one.
class StopVerdict {
  const StopVerdict({
    required this.consumption,
    this.difference,
    this.isFirst = false,
    this.isRecord = false,
    this.since,
  });

  final double consumption;

  /// Positive values are above the driver's own average.
  final double? difference;
  final bool isFirst;
  final bool isRecord;
  final DateTime? since;
}

/// Everything the saved book can contribute to one form. It only ever
/// suggests: the form decides, and nothing here changes a reading.
class EntryHistory {
  EntryHistory(Iterable<FuelLog> logs, {int? exceptId}) {
    final others = [
      for (final log in logs)
        if (exceptId == null || log.id != exceptId) log,
    ];
    _stops = [
      for (final log in others)
        if (tryParseAppDate(log.date) case final date?) (date: date, log: log),
    ]..sort(_byDateThenOdometer);
    final stats = FuelLogStatistics.fromLogs(others);
    average = stats.averageConsumption > 0 ? stats.averageConsumption : null;
    final largest = others.fold(0.0, (n, log) => math.max(n, log.liters));
    fullTank = largest > 0 ? largest : fallbackTank;
  }

  /// A book that is still loading or unreadable is unknown, not empty.
  static EntryHistory? of(Logbook? book, {int? exceptId}) =>
      book == null || book.isLoading || book.hasError
      ? null
      : EntryHistory(book.logs, exceptId: exceptId);

  static const fallbackTank = 80.0;
  static const _longestTrip = 3000;

  late final List<({DateTime date, FuelLog log})> _stops;
  late final double? average;
  late final double fullTank;

  late final _consumptions = [
    for (final stop in _stops)
      if (stop.log.isValidForStatistics)
        (date: stop.date, value: stop.log.consumptionCalculated!),
  ];

  static int _byDateThenOdometer(
    ({DateTime date, FuelLog log}) a,
    ({DateTime date, FuelLog log}) b,
  ) {
    final byDate = a.date.compareTo(b.date);
    return byDate != 0 ? byDate : a.log.totalKm.compareTo(b.log.totalKm);
  }

  static DateTime _day(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  /// The latest stop with a known odometer up to and including [date].
  FuelLog? lastStop([DateTime? date]) {
    for (final stop in _stops.reversed) {
      if (stop.log.totalKm <= 0) continue;
      if (date == null || !stop.date.isAfter(_day(date))) return stop.log;
    }
    return null;
  }

  int? suggestedTrip(FuelEntry entry) {
    final odometer = entry.reading(EntryField.odometer);
    final last = lastStop(entry.date);
    if (odometer == null ||
        last == null ||
        entry.text(EntryField.trip).trim().isNotEmpty) {
      return null;
    }
    final distance = odometer.toInt() - last.totalKm;
    return distance > 0 && distance <= _longestTrip ? distance : null;
  }

  int? suggestedOdometer(FuelEntry entry) {
    final trip = entry.reading(EntryField.trip);
    final last = lastStop(entry.date);
    if (trip == null ||
        trip > _longestTrip ||
        last == null ||
        entry.text(EntryField.odometer).trim().isNotEmpty) {
      return null;
    }
    return last.totalKm + trip.round();
  }

  /// The older stop that already showed more kilometres than this entry.
  FuelLog? higherEarlierStop(FuelEntry entry) {
    final odometer = entry.reading(EntryField.odometer);
    final date = entry.date;
    if (odometer == null || date == null) return null;
    final last = lastStop(_day(date).subtract(const Duration(hours: 1)));
    return last != null && last.totalKm > odometer ? last : null;
  }

  /// Compared with the driver's own spread once there is enough of it.
  ConsumptionOutlier? outlier(FuelEntry entry) {
    final value = entry.consumption;
    if (value == null) return null;
    var low = 2.0;
    var high = 30.0;
    if (_consumptions.length >= 5) {
      final sorted = [for (final item in _consumptions) item.value]..sort();
      final edge = sorted.length ~/ 10;
      low = sorted[edge] * 0.7;
      high = sorted[sorted.length - 1 - edge] * 1.35;
    }
    if (value < low) return ConsumptionOutlier.low;
    if (value > high) return ConsumptionOutlier.high;
    return null;
  }

  /// Records need at least three stops in between to mean anything.
  StopVerdict? verdict(FuelLog saved) {
    final value = saved.consumptionCalculated;
    final date = tryParseAppDate(saved.date);
    if (value == null || date == null) return null;
    final average = this.average;
    if (average == null) {
      return StopVerdict(consumption: value, isFirst: _stops.isEmpty);
    }
    final difference = value - average;
    final earlier = _consumptions.where((item) => !item.date.isAfter(date));
    var beaten = 0;
    DateTime? since;
    for (final item in earlier.toList().reversed) {
      if (difference < 0 ? item.value <= value : item.value >= value) {
        since = item.date;
        break;
      }
      beaten++;
    }
    return StopVerdict(
      consumption: value,
      difference: difference,
      isRecord: beaten >= 3 && difference.abs() >= 0.05,
      since: since,
    );
  }
}
