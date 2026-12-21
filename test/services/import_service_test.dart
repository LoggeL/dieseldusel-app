import 'dart:convert';
import 'dart:io';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/services/import_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const service = ImportService();

  Future<ImportParseResult> parseCsv(String content) async {
    final directory = await Directory.systemTemp.createTemp('dieseldusel_csv_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/import.csv');
    await file.writeAsString(content);
    return service.parseFile(file);
  }

  Future<ImportParseResult> parseJson(String content) async {
    final directory = await Directory.systemTemp.createTemp(
      'dieseldusel_json_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/backup.json');
    await file.writeAsString(content);
    return service.parseFile(file);
  }

  test(
    'parses quoted separators, escaped quotes, and multiline notes',
    () async {
      final result = await parseCsv(
        'Datum;Gesamt-km;Trip-km;Liter;Kosten;EUR/Liter;'
        'Verbrauch Bordcomputer;Notiz\r\n'
        '2026-03-08;155923;768.6;59.31;119.75;2.019;7.3;'
        '"Shell; ""Nord""\r\nZapfsäule 3"\r\n',
      );

      expect(result.rejectedRows, isEmpty);
      expect(result.logs, hasLength(1));
      expect(result.logs.single.note, 'Shell; "Nord"\nZapfsäule 3');
    },
  );

  test('parses German grouped and decimal values', () async {
    final result = await parseCsv(
      'Datum;Gesamt-km;Trip-km;Liter;Kosten;EUR/Liter;'
      'Verbrauch Bordcomputer;Notiz\n'
      '08.03.2026;155.923;768,6;59,31;119,75;2,019;7,3;Test\n',
    );

    final log = result.logs.single;
    expect(log.date, '2026-03-08');
    expect(log.totalKm, 155923);
    expect(log.tripKm, 768.6);
    expect(log.liters, 59.31);
    expect(log.costs, 119.75);
    expect(log.euroPerLiter, 2.019);
  });

  test(
    'CSV and v1 JSON round trips keep zeroes, repeated rows and note spacing',
    () async {
      final old = FuelLog(
        id: 82,
        date: '2024-01-19',
        totalKm: 99999,
        tripKm: 653.21,
        liters: 42.375,
        costs: 86.31,
        euroPerLiter: 0,
        consumptionBordcomputer: 7.15,
        note: '  Datum und km prüfen; "alt"\r\n  ',
        createdAt: '2024-01-19 20:05:04',
      );
      final logs = [
        old,
        old,
        old.copyWith(liters: 0, costs: 0, consumptionBordcomputer: 0),
        old.copyWith(tripKm: 0, clearConsumptionBordcomputer: true),
      ];
      final csv = await parseCsv(
        [FuelLog.csvHeader(), ...logs.map((log) => log.toCsvRow())].join('\n'),
      );
      final json = await parseJson(
        jsonEncode({
          'version': 1,
          'entries': logs.map((log) => log.toBackupMap()).toList(),
        }),
      );

      for (final result in [csv, json]) {
        expect(result.rejectedRows, isEmpty);
        expect(
          result.logs.map((log) => log.toCsvRow()),
          logs.map((log) => log.toCsvRow()),
        );
        expect(result.logs.every((log) => log.id == null), isTrue);
        expect(result.logs.map((log) => log.isValidForStatistics), [
          true,
          true,
          false,
          false,
        ]);
      }
      expect(json.logs.every((log) => log.createdAt == old.createdAt), isTrue);
    },
  );

  test('keeps content following unescaped separators in old notes', () async {
    final result = await parseCsv(
      '\ufeff${FuelLog.csvHeader()}\n'
      '2024-01-19;12000;610.9;44.333;85.56;0;7.1;Notiz;hier;weiter,,,,,,,,,,,,,,,,,\n',
    );
    expect(result.logs.single.note, 'Notiz;hier;weiter,,,,,,,,,,,,,,,,,');
  });

  test(
    'negative, empty and non-finite readings are never restored as zero',
    () async {
      final result = await parseCsv(
        '${FuelLog.csvHeader()}\n'
        '2024-01-19;12000;610.9;-1;0;0;7.1;Negativ\n'
        '2024-01-19;12000;610.9;;0;0;7.1;Leer\n'
        '2024-01-19;12000;610.9;NaN;0;0;7.1;Keine Zahl\n'
        '2024-01-19;12000;610.9;0;0;0;7.1;Null\n',
      );
      expect(result.rejectedRows.map((row) => row.rowNumber), [2, 3, 4]);
      expect(result.logs.single.note, 'Null');
    },
  );

  test('does not multiply an integral decimal odometer value', () async {
    final result = await parseCsv(
      '2026-03-08;155923.0;768.6;59.31;119.75;2.019;7.3;Test',
    );

    expect(result.logs.single.totalKm, 155923);
  });

  test('rejects malformed required values with row-level reasons', () async {
    final result = await parseCsv(
      'Datum;Gesamt-km;Trip-km;Liter;Kosten;EUR/Liter;'
      'Verbrauch Bordcomputer;Notiz\n'
      '2026-03-08;not-a-number;768.6;;119.75;2.019;7.3;Broken',
    );

    expect(result.logs, isEmpty);
    expect(result.skippedRows, 1);
    expect(result.rejectedRows.single.rowNumber, 2);
    expect(
      result.rejectedRows.single.reasons.join(' '),
      allOf(contains('Gesamt-km'), contains('Liter')),
    );
  });

  test(
    'uses legacy headers instead of treating calculated consumption as BC',
    () async {
      final result = await parseCsv(
        'Datum;Gesamt-km;Trip-km;Liter;Kosten;EUR/Liter;Verbrauch;Notiz\n'
        '2026-03-08;155923;768.6;59.31;119.75;2.019;7.72;Legacy',
      );

      expect(result.logs.single.consumptionBordcomputer, isNull);
      expect(result.logs.single.note, 'Legacy');
    },
  );

  test('detects comma delimiters after a single-cell title row', () async {
    final result = await parseCsv(
      'Fahrtenbuch\n'
      'Datum,Gesamt-km,Trip-km,Liter,Kosten,EUR/Liter,Notiz\n'
      '2026-03-08,155923,768.6,59.31,119.75,2.019,Test\n',
    );

    expect(result.rejectedRows, isEmpty);
    expect(result.logs.single.totalKm, 155923);
  });

  test('restores JSON backups including creation timestamps', () async {
    final result = await parseJson(
      '{"version":1,"entries":[{'
      '"date":"2026-03-08",'
      '"total_km":155923,'
      '"trip_km":768.6,'
      '"liters":59.31,'
      '"costs":119.75,'
      '"euro_per_liter":2.019,'
      '"consumption_bordcomputer":7.3,'
      '"note":"Backup",'
      '"created_at":"2026-03-08T12:34:56.000"'
      '}]}',
    );

    expect(result.rejectedRows, isEmpty);
    expect(result.logs.single.note, 'Backup');
    expect(result.logs.single.createdAt, '2026-03-08T12:34:56.000');
  });
}
