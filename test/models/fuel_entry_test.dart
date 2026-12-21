import 'package:dieseldusel/models/fuel_entry.dart';
import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/scan_session.dart';
import 'package:flutter_test/flutter_test.dart';

FuelLog _stored() => FuelLog(
  id: 8,
  date: '2021-08-03',
  totalKm: 120000,
  tripKm: 321.678,
  liters: 42.03589,
  costs: 78.9876,
  euroPerLiter: 1.87907,
  consumptionBordcomputer: 7.923,
  note: '  Original\n  ',
  createdAt: '2021-08-03 14:31:00',
);

void main() {
  test('editing a note preserves metadata and all original decimals', () {
    final original = _stored();
    final entry = FuelEntry(original);
    expect(entry.hasChanges, isFalse);
    expect(entry.text(EntryField.liters), '42,03589');
    expect(entry.text(EntryField.trip), '321,678');
    expect(entry.toLog().toBackupMap(), original.toBackupMap());
    entry.note = 'Anderer Text';
    expect(entry.hasChanges, isTrue);
    expect(entry.toLog().toBackupMap(), {
      ...original.toBackupMap(),
      'note': 'Anderer Text',
    });
  });

  test('explicit zeros can stay unchanged while correcting another field', () {
    final original = _stored().copyWith(
      liters: 0,
      costs: 0,
      euroPerLiter: 0,
      consumptionBordcomputer: 0,
    );
    final entry = FuelEntry(original)
      ..change(EntryField.liters, '33,71')
      ..change(EntryField.costs, '59,25');
    expect(entry.canCalculate, EntryField.price);
    expect(entry.text(EntryField.price), '0');
    expect(entry.toLog().toBackupMap(), {
      ...original.toBackupMap(),
      'liters': 33.71,
      'costs': 59.25,
    });
    entry.calculate();
    expect(entry.calculated, EntryField.price);
    expect(entry.toLog().euroPerLiter, 1.758);
  });

  test(
    'numeric input is strict for new values including previously positive fields',
    () {
      final entry = FuelEntry();
      for (final field in EntryField.values) {
        entry.change(field, '0');
        expect(entry.error(field), isNotNull);
        entry.change(field, 'abc');
        expect(entry.error(field), isNotNull);
      }
      expect(entry.toLog, throwsStateError);
      final stored = FuelEntry(_stored())..change(EntryField.costs, '0');
      expect(stored.toLog, throwsStateError);
      stored.change(EntryField.costs, '82,37');
      stored.change(EntryField.computer, '');
      expect(stored.toLog().consumptionBordcomputer, isNull);
      expect(stored.toLog().note, _stored().note);
      expect(stored.toLog().liters, _stored().liters);
    },
  );

  test(
    'computed values track input, clear on missing inputs and respect overrides',
    () {
      final entry = FuelEntry()
        ..change(EntryField.odometer, '120.123')
        ..change(EntryField.trip, '500,0')
        ..change(EntryField.liters, '40')
        ..change(EntryField.price, '1.999');
      expect(entry.calculated, EntryField.costs);
      expect(entry.toLog().totalKm, 120123);
      expect(entry.toLog().costs, 79.96);
      expect(entry.consumption, 8);
      entry.change(EntryField.price, '');
      expect(entry.text(EntryField.costs), isEmpty);
      entry.change(EntryField.price, '2');
      expect(entry.toLog().costs, 80);
      entry.change(EntryField.costs, '79,99');
      entry.change(EntryField.price, '2,1');
      expect(entry.calculated, isNull);
      expect(entry.toLog().costs, 79.99);
    },
  );

  test(
    'scans accept localized values, ignore foreign fields and prefill only read values',
    () {
      final session = ScanSession()
        ..accept(ScanKind.receipt, 'receipt', {
          'date': '03.06.2026',
          'total_cost': '81,60',
          'price_per_liter': '2,04',
          'total_km': 14,
        });
      final partial = FuelEntry(session.toDraft());
      expect(partial.text(EntryField.odometer), isEmpty);
      expect(partial.text(EntryField.trip), isEmpty);
      expect(partial.calculated, EntryField.liters);
      expect(partial.text(EntryField.liters), '40');
      expect(partial.toLog, throwsStateError);
      session.accept(ScanKind.dashboard, 'dashboard', {
        'date': '2000-01-01',
        'total_km': '122.123',
        'trip_km': '511,7',
        'consumption': '6,5',
      });
      final log = FuelEntry(session.toDraft()).toLog();
      expect(session.complete, isTrue);
      expect(session.firstImage, 'receipt');
      expect(session.secondImage, 'dashboard');
      expect(log.totalKm, 122123);
      expect(log.tripKm, 511.7);
      expect(log.consumptionBordcomputer, 6.5);
      expect(log.date, '2026-06-03');
      expect(log.liters, 40);
    },
  );

  test('failed retries preserve prior scans and never round an odometer', () {
    final session = ScanSession()
      ..accept(ScanKind.dashboard, 'first', {'total_km': 33210, 'trip_km': 180})
      ..accept(ScanKind.receipt, 'second', {
        'liters': 22.0643,
        'total_cost': 40.12,
      });
    expect(
      () => session.accept(ScanKind.dashboard, 'retry', {
        'total_km': 33210.7,
        'trip_km': 'NaN',
        'consumption': -6,
        'liters': 1,
      }),
      throwsFormatException,
    );
    expect(session.firstImage, 'first');
    expect(session.toDraft()!.totalKm, 33210);
    session.accept(ScanKind.dashboard, 'retry2', {'total_km': 33500});
    expect(session.firstImage, 'retry2');
    expect(session.value(EntryField.trip), isNull);
    expect(session.toDraft()!.liters, 22.0643);
    expect(session.toDraft()!.totalKm, 33500);
  });
}
