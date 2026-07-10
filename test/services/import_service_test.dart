import 'dart:io';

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
