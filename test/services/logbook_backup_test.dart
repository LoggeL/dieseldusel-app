import 'dart:convert';
import 'dart:io';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/services/import_service.dart';
import 'package:dieseldusel/services/logbook_backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'CSV and JSON preserve every log, including legacy zeroes and identical copies',
    () async {
      final tmp = await Directory.systemTemp.createTemp('dieseldusel_backup_');
      addTearDown(() => tmp.delete(recursive: true));
      final stop = FuelLog(
        id: 41,
        createdAt: '2025-05-01 09:30:45',
        date: '2025-04-30',
        totalKm: 40000,
        tripKm: 700.15,
        liters: 64.1234,
        costs: 90.75,
        euroPerLiter: 0,
        note: '  Test; "Säule 1"\nNord  ',
      );
      final logs = [
        stop,
        stop.copyWith(id: 39),
        stop.copyWith(id: 35, liters: 0, costs: 0, note: ''),
      ];
      for (final backup in [
        LogbookBackup.csv(logs),
        LogbookBackup.json(logs),
      ]) {
        final file = File('${tmp.path}/${backup.filename}');
        await file.writeAsString(backup.content);
        final parsed = await const ImportService().parseFile(file);
        expect(parsed.rejectedRows, isEmpty);
        expect(parsed.logs.length, logs.length);
        expect(
          parsed.logs.map((log) => log.toCsvRow()),
          logs.map((log) => log.toCsvRow()),
        );
        expect(parsed.logs.every((log) => log.id == null), isTrue);
        if (file.path.endsWith('.json')) {
          final data = jsonDecode(backup.content) as Map<String, dynamic>;
          expect(
            data.keys,
            unorderedEquals(['version', 'exported_at', 'entries']),
          );
          expect(
            data['entries'],
            logs.map((log) => log.toBackupMap()).toList(),
          );
          expect(
            parsed.logs.map((log) => log.createdAt),
            logs.map((log) => log.createdAt),
          );
        }
      }
    },
  );
}
