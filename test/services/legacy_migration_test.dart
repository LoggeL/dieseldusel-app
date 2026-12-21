import 'dart:io';

import 'package:dieseldusel/services/database.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:dieseldusel/services/legacy_migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late FuelLogRepository repository;
  late LegacyMigration migration;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'user_name': 'Test'});
    directory = await Directory.systemTemp.createTemp('dieseldusel_migrate_');
    repository = FuelLogRepository(
      databaseService: DatabaseService.forDirectory(directory),
      imageStorageService: ImageStorageService.forDirectory(directory),
    );
    migration = LegacyMigration(
      repository,
      directory: () async => directory.path,
    );
  });

  tearDown(() async {
    await repository.databaseService.close();
    await directory.delete(recursive: true);
  });

  File copy() => File(p.join(directory.path, LegacyMigration.copyName));

  Future<void> old(int version, {int rows = 3}) async {
    final db = await databaseFactory.openDatabase(
      p.join(directory.path, 'dieseldusel.db'),
    );
    await db.execute('PRAGMA journal_mode=WAL');
    await db.execute('''
      CREATE TABLE fuel_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT, date TEXT, total_km INTEGER,
        trip_km REAL, liters REAL, costs REAL, euro_per_liter REAL,
        ${version <= 2 ? 'consumption REAL,' : ''}
        ${version >= 2 ? 'consumption_bordcomputer REAL,' : ''}
        note TEXT, created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    ''');
    for (var i = 0; i < rows; i++) {
      await db.insert('fuel_logs', {
        // Gaps in the IDs are normal after deletions and tie photos to rows.
        'id': 7 + i * 5,
        'date': '2021-12-${(9 + i).toString().padLeft(2, '0')}',
        'total_km': 50000 + i * 800,
        'trip_km': 801.3,
        'liters': i == 1 ? 0 : 55.123,
        'costs': i == 1 ? 0 : 99.99,
        'euro_per_liter': 0,
        if (version <= 2) 'consumption': 6.9,
        if (version >= 2) 'consumption_bordcomputer': i == 2 ? null : 7.1,
        'note': i == 0 ? 'Ölwechsel; "Köln"\nZeile 2' : '',
      });
    }
    await db.setVersion(version);
    await db.close();
  }

  for (final version in [1, 2, 3, 4]) {
    test(
      'v$version keeps every row, ID and photo and a readable copy',
      () async {
        await old(version);
        final images = Directory(p.join(directory.path, 'fuel_images'));
        await images.create();
        await File(p.join(images.path, 'fuel_12.jpg')).writeAsBytes([1, 2, 3]);

        final report = await migration.run();
        expect(report.outcome, MigrationOutcome.migrated);
        expect(report.entries, 3);
        expect(report.photos, 1);
        expect(report.firstDate, '2021-12-09');
        expect(report.lastDate, '2021-12-11');

        final book = await repository.readLogbook();
        expect(book.logs.map((log) => log.id), [17, 12, 7]);
        expect(book.logs.last.note, 'Ölwechsel; "Köln"\nZeile 2');
        expect(book.logs.last.liters, 55.123);
        expect(book.logs[1].liters, 0);
        expect(book.photosFor(12), hasLength(1));

        final saved = await databaseFactory.openDatabase(copy().path);
        expect(await saved.query('fuel_logs'), hasLength(3));
        expect(await saved.getVersion(), version);
        await saved.close();
        expect(
          (await SharedPreferences.getInstance()).getString('user_name'),
          'Test',
        );

        expect((await migration.run()).outcome, MigrationOutcome.alreadyDone);
      },
    );
  }

  test('a new or empty install needs no migration', () async {
    expect((await migration.run()).outcome, MigrationOutcome.fresh);
    expect(copy().existsSync(), isFalse);
    SharedPreferences.setMockInitialValues({});
    await old(4, rows: 0);
    expect((await migration.run()).outcome, MigrationOutcome.fresh);
  });

  test('a failed copy still opens the logbook and is retried', () async {
    await old(4);
    // A directory in place of the copy makes the final rename fail.
    final obstacle = Directory(copy().path);
    await Directory(p.join(obstacle.path, 'x')).create(recursive: true);
    final first = await migration.run();
    expect(first.outcome, MigrationOutcome.unverified);
    expect(first.entries, 3);

    await repository.databaseService.close();
    await obstacle.delete(recursive: true);
    expect((await migration.run()).outcome, MigrationOutcome.migrated);
    expect(copy().existsSync(), isTrue);
    await migration.discardCopy();
    expect(copy().existsSync(), isFalse);
  });
}
