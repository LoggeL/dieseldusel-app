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
  final databaseService = DatabaseService();
  late String databasePath;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    databasePath = path.join(await getDatabasesPath(), 'dieseldusel.db');
  });

  setUp(() async {
    await databaseService.close();
    await databaseFactory.deleteDatabase(databasePath);
  });

  tearDown(() async {
    await databaseService.close();
    await databaseFactory.deleteDatabase(databasePath);
  });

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
    final directory = await Directory.systemTemp.createTemp('dieseldusel_img_');
    addTearDown(() => directory.delete(recursive: true));
    final source = File('${directory.path}/source.jpg');
    await source.writeAsBytes([1, 2, 3, 4]);
    final images = ImageStorageService.forDirectory(directory);
    final repository = FuelLogRepository(
      databaseService: databaseService,
      imageStorageService: images,
    );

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
