import 'dart:io';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/services/database.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory root;
  late FuelLogRepository repo;
  late ImageStorageService images;
  late File first;
  late File second;
  late List<ScanPhoto> scans;
  final log = FuelLog(
    date: '2026-04-04',
    totalKm: 1200,
    tripKm: 120,
    liters: 8,
    costs: 12,
    euroPerLiter: 1.5,
  );

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('dieseldusel_photo_');
    images = ImageStorageService.forDirectory(root);
    repo = FuelLogRepository(
      databaseService: DatabaseService.forDirectory(root),
      imageStorageService: images,
    );
    first = await File('${root.path}/first').writeAsBytes([1, 2, 3]);
    second = await File('${root.path}/second').writeAsBytes([4, 5, 6]);
    scans = [
      ScanPhoto(PhotoKind.receipt, first.path),
      ScanPhoto(PhotoKind.dashboard, second.path),
    ];
  });

  tearDown(() async {
    await repo.databaseService.close();
    await root.delete(recursive: true);
  });

  test(
    'both originals survive deletion of picker files and a restart',
    () async {
      final id = await repo.insertWithPhotos(log, scans);
      await repo.databaseService.close();
      await first.delete();
      await second.delete();
      final index = await images.index();
      final book = Logbook(await repo.getAllLogs(), photos: index);
      index[id]!.clear();
      expect(book.photoCount, 2);
      final photos = book.photosFor(id);
      expect(photos.map((p) => p.kind), [
        PhotoKind.dashboard,
        PhotoKind.receipt,
      ]);
      expect(await File(photos.first.path).readAsBytes(), [4, 5, 6]);
      expect(await File(photos.last.path).readAsBytes(), [1, 2, 3]);
      await repo.deleteLog(id);
      expect(await images.getImages(id), isEmpty);
    },
  );

  test(
    'missing second source rolls back the insert and the first copy',
    () async {
      await second.delete();
      await expectLater(
        repo.insertWithPhotos(log, scans),
        throwsA(isA<FileSystemException>()),
      );
      expect(await repo.getAllLogs(), isEmpty);
      expect(await images.index(), isEmpty);
      expect(await first.readAsBytes(), [1, 2, 3]);
    },
  );

  test(
    'failed edit keeps existing photo, original data and source files',
    () async {
      final id = await repo.insertWithPhotos(log, [scans.last]);
      final saved = (await repo.getAllLogs()).single;
      await expectLater(
        repo.updateWithPhotos(saved.copyWith(note: 'changed'), [
          scans.first,
          ScanPhoto(PhotoKind.dashboard, first.path),
        ]),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        (await repo.getAllLogs()).single.toBackupMap(),
        saved.toBackupMap(),
      );
      final photo = (await images.getImages(id)).single;
      expect(await File(photo.path).readAsBytes(), [4, 5, 6]);
      expect(await first.readAsBytes(), [1, 2, 3]);
      expect(await repo.updateWithPhotos(saved, [scans.first]), 1);
      expect(await images.getImages(id), hasLength(2));
    },
  );

  test(
    'legacy photo still opens, even after attaching both new photos',
    () async {
      final id = await repo.insertLog(log, sourceImagePath: first.path);
      final saved = (await repo.getAllLogs()).single;
      final path = await images.imagePath(id);
      expect(await repo.updateWithPhotos(saved, scans), 1);
      expect((await images.getImage(id))!.path, path);
      expect(await File(path).readAsBytes(), [1, 2, 3]);
      expect((await images.getImages(id)).map((p) => p.kind), PhotoKind.values);
      await repo.deleteLog(id);
      expect(await repo.updateWithPhotos(saved, scans), 0);
      expect(await images.index(), isEmpty);
    },
  );
}
