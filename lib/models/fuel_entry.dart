import 'package:intl/intl.dart';

import '../utils/app_date.dart';
import '../utils/app_number.dart';
import 'fuel_log.dart';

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

  static const _receipt = [
    EntryField.liters,
    EntryField.costs,
    EntryField.price,
  ];

  void change(EntryField field, String value) {
    _scanned.remove(field);
    _text[field] = value;
    if (!_receipt.contains(field)) return;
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
    for (final target in _receipt) {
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
