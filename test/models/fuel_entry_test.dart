import 'package:dieseldusel/models/fuel_entry.dart';
import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/models/scan_session.dart';
import 'package:dieseldusel/widgets/saved_celebration.dart';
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

  const receipt = ScanPhoto(PhotoKind.receipt, 'receipt');
  const dash = ScanPhoto(PhotoKind.dashboard, 'dashboard');
  const older = ScanPhoto(PhotoKind.legacy, 'legacy');

  test('both image types keep their own fields, date and source paths', () {
    final entry = FuelEntry();
    final session = ScanSession(entry)
      ..attach(receipt)
      ..read(receipt, {
        'date': '03.06.2026',
        'total_cost': '81,60',
        'price_per_liter': '2,04',
        'total_km': 14,
      });
    expect(entry.text(EntryField.odometer), isEmpty);
    expect(entry.text(EntryField.trip), isEmpty);
    expect(entry.calculated, EntryField.liters);
    expect(entry.text(EntryField.liters), '40');
    expect(entry.toLog, throwsStateError);
    session
      ..attach(dash)
      ..read(dash, {
        'date': '2000-01-01',
        'total_km': '122.123',
        'trip_km': '511,7',
        'consumption': '6,5',
      });
    final log = entry.toLog();
    expect(session.photos, [dash, receipt]);
    expect(session.toSave, [receipt, dash]);
    expect(log.totalKm, 122123);
    expect(log.tripKm, 511.7);
    expect(log.consumptionBordcomputer, 6.5);
    expect(log.date, '2026-06-03');
    expect(log.liters, 40);
  });

  test(
    'failed or late scans cannot erase photos or change corrected fields',
    () {
      final entry = FuelEntry();
      final session = ScanSession(entry)
        ..attach(dash)
        ..read(dash, {'total_km': 33210, 'trip_km': 180})
        ..attach(receipt)
        ..read(receipt, {'liters': 22.0643, 'total_cost': 40.12});
      expect(
        () => session.read(dash, {
          'total_km': 33210.7,
          'trip_km': 'NaN',
          'consumption': -6,
          'liters': 1,
        }),
        throwsFormatException,
      );
      expect(session.toSave, [dash, receipt]);
      expect(entry.toLog().totalKm, 33210);
      entry.change(EntryField.trip, '182,1');
      const retry = ScanPhoto(PhotoKind.dashboard, 'retry');
      session
        ..attach(retry)
        ..read(retry, {'total_km': 33500, 'trip_km': 200})
        ..read(dash, {'total_km': 10});
      expect(session.toSave, [retry, receipt]);
      expect(entry.toLog().tripKm, 182.1);
      expect(entry.toLog().liters, 22.0643);
      expect(entry.toLog().totalKm, 33500);
    },
  );

  test('receipt never overwrites a manually selected date or typed amount', () {
    final entry = FuelEntry()
      ..pickDate(DateTime(2026, 1, 1))
      ..change(EntryField.costs, '80,00');
    ScanSession(entry)
      ..attach(receipt)
      ..read(receipt, {'date': '2026-01-02', 'liters': 40, 'total_cost': 90});
    expect(entry.date, DateTime(2026, 1, 1));
    expect(entry.text(EntryField.costs), '80,00');
    expect(entry.text(EntryField.price), '2');
  });

  test('stored images and readings are always protected on an edit', () {
    final original = _stored();
    final entry = FuelEntry(original);
    final session = ScanSession(entry)
      ..loadStored([older, dash])
      ..attach(receipt)
      ..read(receipt, {'date': '2026-02-01', 'total_cost': 50})
      ..detach(PhotoKind.dashboard);
    expect(() => session.attach(dash), throwsStateError);
    expect(session.photos, [older, dash, receipt]);
    expect(session.toSave, [receipt]);
    expect(entry.toLog().toBackupMap(), original.toBackupMap());
    session.keepPhotos = false;
    expect(session.toSave, isEmpty);
    session.detach(PhotoKind.receipt);
    expect(session.photos, [older, dash]);
  });

  FuelLog stop(
    String date,
    int km, {
    int id = 1,
    double trip = 800,
    double liters = 56,
  }) => FuelLog(
    id: id,
    date: date,
    totalKm: km,
    tripKm: trip,
    liters: liters,
    costs: 90,
    euroPerLiter: 1.6,
  );
  FuelEntry draft(
    DateTime date, {
    String km = '',
    String trip = '',
    String liters = '',
  }) => FuelEntry()
    ..pickDate(date)
    ..change(EntryField.odometer, km)
    ..change(EntryField.trip, trip)
    ..change(EntryField.liters, liters);

  group('history', () {
    final history = EntryHistory([
      stop('2025-06-01', 0, id: 6),
      stop('2025-05-20', 5000, id: 5),
      stop('2025-05-20', 5600, id: 4),
      stop('kaputt', 99999, id: 3),
      stop('2025-04-01', 4200, id: 2, liters: 61),
    ]);

    test('the last stop ignores zero readings and unreadable dates', () {
      expect(history.lastStop()!.totalKm, 5600);
      expect(history.lastStop(DateTime(2025, 5, 20, 18))!.totalKm, 5600);
      expect(history.lastStop(DateTime(2025, 5, 19))!.totalKm, 4200);
      expect(history.lastStop(DateTime(2020)), isNull);
      expect(history.fullTank, 61);
    });

    test('an unknown book is not an empty one', () {
      expect(EntryHistory.of(null), isNull);
      expect(EntryHistory.of(Logbook.loading()), isNull);
      expect(EntryHistory.of(Logbook.failed()), isNull);
      final empty = EntryHistory.of(Logbook(const []))!;
      expect(empty.fullTank, EntryHistory.fallbackTank);
      expect(empty.average, isNull);
      expect(empty.lastStop(), isNull);
    });

    test('distances are suggested only for an empty, plausible field', () {
      final day = DateTime(2025, 6, 10);
      expect(history.suggestedTrip(draft(day, km: '6436')), 836);
      expect(history.suggestedTrip(draft(day, km: '6436', trip: '1')), isNull);
      expect(history.suggestedTrip(draft(day, km: '5600')), isNull);
      expect(history.suggestedTrip(draft(day, km: '56000')), isNull);
      expect(history.suggestedOdometer(draft(day, trip: '836,4')), 6436);
      expect(
        history.suggestedOdometer(draft(day, km: '1', trip: '836')),
        isNull,
      );
    });

    test('only an older stop can contradict the odometer', () {
      expect(
        history
            .higherEarlierStop(draft(DateTime(2025, 6, 10), km: '5599'))!
            .totalKm,
        5600,
      );
      expect(
        history.higherEarlierStop(draft(DateTime(2025, 5, 20), km: '5599')),
        isNull,
      );
      expect(
        history.higherEarlierStop(draft(DateTime(2025, 3, 1), km: '10')),
        isNull,
      );
    });

    test('an edited row is never compared with itself', () {
      final log = stop('2025-05-20', 5600, id: 4);
      final others = EntryHistory([
        log,
        stop('2025-04-01', 4200, id: 2),
      ], exceptId: 4);
      expect(others.lastStop()!.totalKm, 4200);
      expect(others.higherEarlierStop(FuelEntry(log)), isNull);
    });

    test('outliers follow the own range once five stops are known', () {
      final day = DateTime(2025, 6, 10);
      ConsumptionOutlier? check(EntryHistory history, String liters) =>
          history.outlier(draft(day, trip: '100', liters: liters));
      final few = EntryHistory(const []);
      expect(check(few, '14'), isNull);
      expect(check(few, '31'), ConsumptionOutlier.high);
      expect(check(few, '1'), ConsumptionOutlier.low);
      final own = EntryHistory([
        for (var i = 1; i < 7; i++) stop('2025-0$i-01', i * 800, id: i),
      ]);
      expect(check(own, '7,8'), isNull);
      expect(check(own, '14'), ConsumptionOutlier.high);
      expect(check(own, '4'), ConsumptionOutlier.low);
    });
  });

  test('an amount is doubted only when all three values were entered', () {
    final entry = FuelEntry()
      ..change(EntryField.odometer, '9000')
      ..change(EntryField.trip, '500')
      ..change(EntryField.liters, '40')
      ..change(EntryField.costs, '80');
    expect(entry.contradictingCosts, isNull);
    entry.change(EntryField.price, '1,999');
    expect(entry.contradictingCosts, isNull);
    entry.change(EntryField.price, '1,5');
    expect(entry.contradictingCosts, 60);
    expect(entry.toLog().costs, 80);
  });

  group('verdict', () {
    // 7,0 in every month from January to May, one frugal stop in January.
    final history = EntryHistory([
      stop('2025-01-05', 1000, liters: 48),
      for (var i = 2; i < 6; i++) stop('2025-0$i-05', i * 1000),
    ]);
    String? record(EntryHistory history, String date, double liters) {
      final log = stop(date, 9000, liters: liters);
      return describeRecord(history.verdict(log)!, date: DateTime.parse(date));
    }

    test('names the last stop that was at least as good or as bad', () {
      expect(record(history, '2025-06-05', 50), 'Sparsamste Fahrt seit Januar');
      expect(
        record(history, '2026-06-05', 50),
        'Sparsamste Fahrt seit Januar 2025',
      );
      expect(record(history, '2025-06-05', 40), 'Sparsamste Fahrt bisher');
      expect(record(history, '2025-06-05', 64), 'Durstigste Fahrt bisher');
    });

    test('stays silent without a real record', () {
      expect(record(history, '2025-06-05', 55), isNot(contains('Durstigste')));
      expect(record(history, '2025-06-05', 56), isNull);
      expect(record(history, '2025-02-06', 40), isNull);
    });

    test('compares honestly and knows a first stop', () {
      expect(describeDifference(-0.42), '0,4 unter deinem Schnitt');
      expect(describeDifference(1.13), '1,1 über deinem Schnitt');
      expect(describeDifference(0.04), 'Genau dein Schnitt');
      final first = EntryHistory(const []);
      expect(record(first, '2025-06-05', 50), 'Dein erster Tankstopp');
      expect(first.verdict(stop('2025-06-05', 9000))!.difference, isNull);
    });
  });
}
