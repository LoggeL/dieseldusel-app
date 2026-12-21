import 'dart:io';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/services/database.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

FuelLog _validLog({int? id, int totalKm = 1000}) {
  return FuelLog(
    id: id,
    date: '2026-03-08',
    totalKm: totalKm,
    tripKm: 100,
    liters: 10,
    costs: 20,
    euroPerLiter: 2,
    consumptionBordcomputer: 7,
  );
}

class _FailingCleanupImageStorageService extends ImageStorageService {
  _FailingCleanupImageStorageService(super.directory) : super.forDirectory();

  @override
  Future<void> deleteImage(int entryId) {
    throw FileSystemException('cleanup failed');
  }

  @override
  Future<void> deleteAllImages() {
    throw FileSystemException('cleanup failed');
  }
}

void main() {
  late Directory directory;
  late DatabaseService databaseService;
  late FuelLogRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('dieseldusel_db_');
    databaseService = DatabaseService.forDirectory(directory);
    repository = FuelLogRepository(
      databaseService: databaseService,
      imageStorageService: ImageStorageService.forDirectory(directory),
    );
  });

  tearDown(() async {
    await databaseService.close();
    await directory.delete(recursive: true);
  });

  for (final version in [1, 2, 3, 4]) {
    test(
      'opens v$version in place without rewriting rows or image IDs',
      () async {
        final old = await databaseFactory.openDatabase(
          path.join(directory.path, 'dieseldusel.db'),
        );
        await old.execute('''
        CREATE TABLE fuel_logs (
          id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT, total_km INTEGER,
          trip_km REAL, liters REAL, costs REAL, euro_per_liter REAL,
          ${version <= 2 ? 'consumption REAL,' : ''}
          ${version >= 2 ? 'consumption_bordcomputer REAL,' : ''}
          note TEXT, created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        )
      ''');
        if (version == 4) {
          await old.execute(
            'CREATE INDEX idx_fuel_logs_date ON fuel_logs(date)',
          );
        }
        await old.setVersion(version);
        final row = {
          'id': 42,
          'date': '2024-01-19',
          'total_km': 12000,
          'trip_km': 678.4,
          'liters': 49.823,
          'costs': 80.07,
          'euro_per_liter': 0.0,
          if (version <= 2) 'consumption': 7.34,
          if (version >= 2) 'consumption_bordcomputer': 7.1,
          'note': ' Älter; vollständig\n',
          'created_at': '2024-01-19 20:05:04',
        };
        await old.insert('fuel_logs', row);
        await old.close();
        final image = File(
          path.join(directory.path, 'fuel_images', 'fuel_42.jpg'),
        );
        await image.create(recursive: true);
        await image.writeAsBytes([1, 2, 3]);

        final db = await databaseService.database;
        expect(await db.getVersion(), 4);
        expect((await db.query('fuel_logs')).single, {
          ...row,
          if (version == 1) 'consumption_bordcomputer': null,
        });
        final indexes = await db.rawQuery('PRAGMA index_list(fuel_logs)');
        expect(indexes.map((r) => r['name']), contains('idx_fuel_logs_date'));
        final original = (await repository.getAllLogs()).single;
        expect(original.isValidForStatistics, isTrue);
        expect(original.euroPerLiter, 0);
        expect(original.consumptionBordcomputer, version == 1 ? null : 7.1);
        await repository.importLogs([_validLog(id: 42)]);
        await databaseService.close();
        final reopened = await repository.getAllLogs();
        expect(reopened, hasLength(2));
        expect(reopened.first.id, greaterThan(42));
        expect(reopened.last.toBackupMap(), original.toBackupMap());
        final originalImage = await repository.imageStorageService.getImage(42);
        expect(await originalImage!.readAsBytes(), [1, 2, 3]);
      },
    );
  }

  test('concurrent first callers share one database open', () async {
    final databases = await Future.wait(
      List.generate(8, (_) => databaseService.database),
    );

    expect(databases.every((db) => identical(db, databases.first)), isTrue);
  });

  test('bulk insert is transactional on a SQLite conflict', () async {
    final first = _validLog(id: 42);
    final duplicate = _validLog(id: 42, totalKm: 2000);

    await expectLater(
      databaseService.insertLogs([first, duplicate]),
      throwsA(anything),
    );
    expect(await databaseService.getAllLogs(), isEmpty);
  });

  test('database writes enforce FuelLog validation', () async {
    final invalid = FuelLog(
      date: '2026-03-08',
      totalKm: 1000,
      tripKm: 0,
      liters: 10,
      costs: 20,
      euroPerLiter: 2,
    );

    await expectLater(
      databaseService.insertLog(invalid),
      throwsA(isA<FuelLogValidationException>()),
    );
  });

  test('database inserts preserve restored backup timestamps', () async {
    const createdAt = '2026-03-08T12:34:56.000';
    await databaseService.insertLog(_validLog().copyWith(createdAt: createdAt));

    expect((await databaseService.getAllLogs()).single.createdAt, createdAt);
  });

  test(
    'matches the right JSON copy in a partial restore without changing CSV identity',
    () async {
      final old = _validLog().copyWith(createdAt: '2024-01-19 08:15:00');
      final other = old.copyWith(createdAt: '2024-01-19 16:00:00');
      await repository.insertLog(old);
      final result = await repository.importLogs([other, old]);
      expect(result.newCount, 1);
      expect(result.existingCount, 1);
      final records = await repository.getAllLogs();
      expect(records.map((row) => row.createdAt), [
        other.createdAt,
        old.createdAt,
      ]);
      expect(
        (await repository.importLogs([_validLog(), _validLog()])).newCount,
        0,
      );
      expect(
        (await repository.importLogs([
          old.copyWith(createdAt: '2026-03-08'),
        ])).newCount,
        0,
      );
    },
  );

  test(
    'backup restores every copy in file order, even after reopening',
    () async {
      final first = _validLog(
        id: 81,
      ).copyWith(note: 'First', createdAt: '2024-01-02T03:04:05.000Z');
      final missingPrice = _validLog(
        id: 81,
        totalKm: 2000,
      ).copyWith(liters: 42.375, euroPerLiter: 0, note: '  Zweite Zeile  ');
      final partial = _validLog(totalKm: 3000).copyWith(
        liters: 0,
        costs: 0,
        euroPerLiter: 0,
        consumptionBordcomputer: 0,
      );
      final incoming = [first, missingPrice, first, partial];
      final preview = await repository.previewImport(incoming);
      expect(preview.newCount, 4);
      expect(preview.incompleteCount, 1);
      expect(preview.duplicateCount, 1);
      expect(preview.conflictCount, 0);
      expect(await repository.getAllLogs(), isEmpty);

      final result = await repository.importLogs(incoming);
      expect(result.newCount, 4);
      await databaseService.close();
      final restored = await repository.getAllLogs();
      expect(
        restored.map((log) => log.toCsvRow()),
        incoming.map((log) => log.toCsvRow()),
      );
      expect(restored.map((log) => log.id).toSet(), {1, 2, 3, 4});
      expect(restored.first.createdAt, first.createdAt);
      expect(restored[1].isValid, isFalse);
      expect(restored[1].isValidForStatistics, isTrue);
      expect(restored.last.isValidForStatistics, isFalse);

      final repeated = await repository.importLogs(incoming);
      expect(repeated.newCount, 0);
      expect(repeated.existingCount, 4);
      expect(repeated.incompleteCount, 0);
      expect((await repository.getAllLogs()).length, 4);
    },
  );

  test(
    'matches each stored copy once and rechecks under the write lock',
    () async {
      final original = _validLog();
      final otherNote = original.copyWith(note: 'Zweite Notiz');
      final copies = [original, original, otherNote];
      final preview = await repository.previewImport(copies);
      expect(preview.newCount, 3);
      expect(preview.duplicateCount, 1);
      expect(preview.conflictCount, 1);
      final id = await repository.insertLog(original);

      final results = await Future.wait([
        repository.importLogs(copies),
        repository.importLogs(copies),
      ]);
      expect(results.map((plan) => plan.newCount), unorderedEquals([2, 0]));
      expect(
        results.map((plan) => plan.existingCount),
        unorderedEquals([1, 3]),
      );
      final after = await repository.getAllLogs();
      expect(after, hasLength(3));
      expect(after.last.id, id);
      expect(after.where((log) => log.note == original.note), hasLength(2));
      expect(after.where((log) => log.note == otherNote.note), hasLength(1));
      expect((await repository.importLogs([original])).newCount, 0);
      expect(await repository.getAllLogs(), hasLength(3));
    },
  );

  test(
    'a failed import rolls back preceding writes and leaves existing rows alone',
    () async {
      await repository.insertLog(_validLog());
      final before = (await repository.getAllLogs()).single.toBackupMap();
      final db = await databaseService.database;
      await db.execute('''
      CREATE TRIGGER test_import_failure BEFORE INSERT ON fuel_logs
      WHEN NEW.total_km = 3000 BEGIN SELECT RAISE(ABORT, 'test'); END
    ''');
      await expectLater(
        repository.importLogs([
          _validLog(totalKm: 3000),
          _validLog(totalKm: 2000),
        ]),
        throwsA(isA<DatabaseException>()),
      );
      expect((await repository.getAllLogs()).single.toBackupMap(), before);
    },
  );

  test(
    'legacy zeroes survive edits but cannot overwrite usable readings',
    () async {
      final legacy = _validLog().copyWith(euroPerLiter: 0);
      await expectLater(
        repository.insertLog(legacy),
        throwsA(isA<FuelLogValidationException>()),
      );
      await repository.importLogs([legacy]);
      final stored = (await repository.getAllLogs()).single;
      await repository.updateLog(stored.copyWith(note: 'Nur Notiz'));
      final edited = (await repository.getAllLogs()).single;
      expect(edited.toBackupMap(), {
        ...stored.toBackupMap(),
        'note': 'Nur Notiz',
      });
      await expectLater(
        repository.updateLog(edited.copyWith(liters: 0)),
        throwsA(isA<FuelLogValidationException>()),
      );
      await repository.updateLog(edited.copyWith(euroPerLiter: 1.98));
      await expectLater(
        repository.updateLog(stored),
        throwsA(isA<FuelLogValidationException>()),
      );
      expect((await repository.getAllLogs()).single.euroPerLiter, 1.98);
    },
  );

  test(
    'database statistics are weighted and ignore legacy partial rows',
    () async {
      await databaseService.insertLogs([
        FuelLog(
          date: '2026-03-08',
          totalKm: 1000,
          tripKm: 100,
          liters: 10,
          costs: 20,
          euroPerLiter: 2,
          consumptionBordcomputer: 8,
        ),
        FuelLog(
          date: '2026-03-09',
          totalKm: 1300,
          tripKm: 300,
          liters: 30,
          costs: 45,
          euroPerLiter: 1.5,
          consumptionBordcomputer: 6,
        ),
      ]);
      final rawDatabase = await databaseService.database;
      await rawDatabase.insert('fuel_logs', {
        'date': '2026-03-10',
        'total_km': 1300,
        'trip_km': 0,
        'liters': 50,
        'costs': 100,
        'euro_per_liter': 2,
        'note': 'legacy partial row',
      });

      final stats = await databaseService.getStats();
      expect(stats['total_liters'], 40);
      expect(stats['total_km'], 400);
      expect(stats['avg_consumption'], 10);
      expect(stats['avg_consumption_bc'], 6.5);
      expect(stats['avg_price'], 1.625);
    },
  );

  test('repository delete and clear remove associated images', () async {
    final source = File('${directory.path}/source.jpg');
    await source.writeAsBytes([1, 2, 3, 4]);
    final images = repository.imageStorageService;

    final firstId = await repository.insertLog(
      _validLog(),
      sourceImagePath: source.path,
    );
    expect(await images.getImage(firstId), isNotNull);
    await repository.deleteLog(firstId);
    expect(await images.getImage(firstId), isNull);

    final secondId = await repository.insertLog(
      _validLog(totalKm: 2000),
      sourceImagePath: source.path,
    );
    expect(await images.getImage(secondId), isNotNull);
    await repository.clearAll();
    expect(await images.getImage(secondId), isNull);
    expect(await repository.getAllLogs(), isEmpty);
  });

  test('cleanup errors never resurrect database rows for callers', () async {
    final directory = await Directory.systemTemp.createTemp(
      'dieseldusel_fail_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final repository = FuelLogRepository(
      databaseService: databaseService,
      imageStorageService: _FailingCleanupImageStorageService(directory),
    );

    final firstId = await databaseService.insertLog(_validLog());
    await expectLater(repository.deleteLog(firstId), completion(1));
    expect(await repository.getAllLogs(), isEmpty);

    await databaseService.insertLog(_validLog(totalKm: 2000));
    await expectLater(repository.clearAll(), completes);
    expect(await repository.getAllLogs(), isEmpty);
  });
}
