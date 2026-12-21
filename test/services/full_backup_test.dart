import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/services/database.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/full_backup.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

FuelLog _log(int km) => FuelLog(
  date: '2025-03-07',
  totalKm: km,
  tripKm: 356.5,
  liters: 42.375,
  costs: 68.3,
  euroPerLiter: 1.613,
  consumptionBordcomputer: 7.8,
  note: ' Original; Öl\n',
  createdAt: '2025-03-07 17:00:00',
);

class _FailOnSecondPhoto extends ImageStorageService {
  _FailOnSecondPhoto(super.directory) : super.forDirectory();
  int calls = 0;

  @override
  Future<List<ScanPhoto>> savePhotos(int entryId, Iterable<ScanPhoto> photos) {
    if (++calls == 2) throw const FileSystemException('No space');
    return super.savePhotos(entryId, photos);
  }
}

void main() {
  late Directory root;
  late FuelLogRepository source;
  late FuelLogRepository target;
  late File backup;

  Future<FuelLogRepository> repository(String name) async {
    final directory = await Directory('${root.path}/$name').create();
    return FuelLogRepository(
      databaseService: DatabaseService.forDirectory(directory),
      imageStorageService: ImageStorageService.forDirectory(directory),
    );
  }

  Future<void> put(
    FuelLogRepository repo,
    int id,
    PhotoKind kind,
    List<int> bytes,
  ) async {
    final photo = File('${root.path}/source.jpg');
    await photo.writeAsBytes(bytes);
    await repo.imageStorageService.savePhotos(id, [
      ScanPhoto(kind, photo.path),
    ]);
  }

  Future<Map<PhotoKind, List<int>>> images(
    FuelLogRepository repo,
    int id,
  ) async => {
    for (final image in await repo.imageStorageService.getImages(id))
      image.kind: await File(image.path).readAsBytes(),
  };

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('dieseldusel_full_test_');
    source = await repository('source');
    target = await repository('target');
    backup = File('${root.path}/backup.zip');
  });

  tearDown(() async {
    await source.databaseService.close();
    await target.databaseService.close();
    await root.delete(recursive: true);
  });

  test(
    'round trip preserves original bytes and legacy zeroes, no local paths or unrelated files',
    () async {
      final log = _log(15000).copyWith(liters: 0, costs: 0, euroPerLiter: 0);
      await source.importLogs([log]);
      final row = (await source.getAllLogs()).single;
      final large = Uint8List(1024 * 1024 + 17)..last = 123;
      await put(source, row.id!, PhotoKind.legacy, [10, 11]);
      await put(source, row.id!, PhotoKind.receipt, [12, 13]);
      await put(source, row.id!, PhotoKind.dashboard, large);
      await put(source, 999, PhotoKind.dashboard, [99]);
      final summary = await FullBackup(source).create(backup);
      expect(summary.logCount, 1);
      expect(summary.imageCount, 3);

      final archive = ZipDecoder().decodeBytes(
        await backup.readAsBytes(),
        verify: true,
      );
      expect(
        archive.files.map((file) => file.name),
        unorderedEquals([
          'manifest.json',
          'manifest.sha256',
          'photos/1/legacy.jpg',
          'photos/1/receipt.jpg',
          'photos/1/dashboard.jpg',
        ]),
      );
      final manifest = utf8.decode(
        archive.findFile('manifest.json')!.content as List<int>,
      );
      expect(manifest, isNot(contains(root.path)));
      expect(manifest, isNot(contains('openrouter')));

      final importer = FullBackup(target);
      final plan = await importer.preview(backup);
      expect(plan.entries.newCount, 1);
      expect(plan.entries.incompleteCount, 1);
      expect(plan.newImageCount, 3);
      expect(await target.getAllLogs(), isEmpty);
      expect(await target.imageStorageService.index(), isEmpty);
      final first = await importer.restore(backup);
      expect(first.newImageCount, 3);
      await target.databaseService.close();
      final restored = (await target.getAllLogs()).single;
      expect(restored.toBackupMap(), row.toBackupMap());
      final restoredImages = await images(target, restored.id!);
      expect(restoredImages[PhotoKind.legacy], [10, 11]);
      expect(restoredImages[PhotoKind.receipt], [12, 13]);
      expect(
        sha256.convert(restoredImages[PhotoKind.dashboard]!),
        sha256.convert(large),
      );

      final repeated = await importer.restore(backup);
      expect(repeated.entries.newCount, 0);
      expect(repeated.newImageCount, 0);
      expect(repeated.existingImageCount, 3);
      expect(repeated.conflictCount, 0);
      expect(await target.getAllLogs(), hasLength(1));
    },
  );

  test(
    'restores onto rows already imported from CSV with different IDs and never overwrites',
    () async {
      final log = _log(12300);
      final id = await source.insertLog(log);
      await put(source, id, PhotoKind.receipt, [3, 4]);
      await put(source, id, PhotoKind.dashboard, [5, 6]);
      await FullBackup(source).create(backup);
      final unrelated = await target.insertLog(_log(12900));
      await put(target, unrelated, PhotoKind.receipt, [9]);
      final local = await target.insertLog(
        log.copyWith(createdAt: '2025-05-01'),
      );
      await put(target, local, PhotoKind.receipt, [7, 8]);
      final plan = await FullBackup(target).preview(backup);
      expect(plan.entries.newCount, 0);
      expect(plan.newImageCount, 1);
      expect(plan.conflictCount, 1);
      final result = await FullBackup(target).restore(backup);
      expect(result.entries.existingCount, 1);
      expect(result.newImageCount, 1);
      expect(result.conflictCount, 1);
      expect(await images(target, local), {
        PhotoKind.dashboard: [5, 6],
        PhotoKind.receipt: [7, 8],
      });
      expect(await images(target, unrelated), {
        PhotoKind.receipt: [9],
      });
      expect(await target.getAllLogs(), hasLength(2));
    },
  );

  test(
    'matches duplicate copies and their different photos after a partial CSV restore',
    () async {
      final log = _log(11000);
      final ids = await source.insertLogs([log, log]);
      for (final id in ids) {
        await put(source, id, PhotoKind.legacy, [id]);
      }
      await FullBackup(source).create(backup);
      await target.insertLog(log.copyWith(createdAt: '2025-05-01'));
      final importer = FullBackup(target);
      final first = await importer.restore(backup);
      expect(first.entries.newCount, 1);
      expect(first.entries.duplicateCount, 1);
      expect(first.newImageCount, 2);
      expect(await images(target, 1), {
        PhotoKind.legacy: [1],
      });
      expect(await images(target, 2), {
        PhotoKind.legacy: [2],
      });
      final repeated = await importer.restore(backup);
      expect(repeated.entries.newCount, 0);
      expect(repeated.existingImageCount, 2);
      expect(repeated.conflictCount, 0);
    },
  );

  test(
    'failure after the first image rolls back rows and only newly written photos',
    () async {
      final ids = await source.insertLogs([_log(5000), _log(6000)]);
      for (final id in ids) {
        await put(source, id, PhotoKind.receipt, [id]);
      }
      await FullBackup(source).create(backup);
      final original = await target.insertLog(_log(6000));
      await put(target, original, PhotoKind.dashboard, [42]);
      final faulty = _FailOnSecondPhoto(Directory('${root.path}/target'));
      final importer = FullBackup(
        FuelLogRepository(
          databaseService: target.databaseService,
          imageStorageService: faulty,
        ),
      );
      await expectLater(
        importer.restore(backup),
        throwsA(isA<FileSystemException>()),
      );
      expect(faulty.calls, 2);
      expect((await target.getAllLogs()).single.id, original);
      expect(await images(target, original), {
        PhotoKind.dashboard: [42],
      });
      expect((await target.imageStorageService.index()).keys, [original]);
    },
  );

  test(
    'never overwrites an existing backup and cleans a failed export',
    () async {
      await backup.writeAsBytes([1, 2, 3]);
      await expectLater(
        FullBackup(source).create(backup),
        throwsA(isA<FileSystemException>()),
      );
      expect(await backup.readAsBytes(), [1, 2, 3]);
      final id = await source.insertLog(_log(100));
      await put(source, id, PhotoKind.legacy, [7]);
      final photo = (await source.imageStorageService.getImages(id)).single;
      await File(photo.path).writeAsBytes([]);
      final failed = File('${root.path}/failed.zip');
      await expectLater(
        FullBackup(source).create(failed),
        throwsFormatException,
      );
      expect(await failed.exists(), isFalse);
    },
  );

  test(
    'refuses truncated archives and rechecks file integrity after preview',
    () async {
      final id = await source.insertLog(_log(10000));
      await put(source, id, PhotoKind.receipt, [1, 2, 3]);
      await FullBackup(source).create(backup);
      final importer = FullBackup(target);
      expect((await importer.preview(backup)).newImageCount, 1);
      final bytes = await backup.readAsBytes();
      await backup.writeAsBytes(bytes.sublist(0, bytes.length - 2));
      await expectLater(importer.restore(backup), throwsFormatException);
      bytes[30 + 'photos/1/receipt.jpg'.length] ^= 0x7f;
      await backup.writeAsBytes(bytes);
      await expectLater(importer.restore(backup), throwsFormatException);
      expect(await target.getAllLogs(), isEmpty);
      expect(await target.imageStorageService.index(), isEmpty);
    },
  );

  test(
    'rejects invalid photo metadata, unsafe filenames and unsupported backups before writing',
    () async {
      final existing = await target.insertLog(_log(23400));
      await put(target, existing, PhotoKind.dashboard, [31]);
      final bytes = Uint8List.fromList([1, 2, 3]);
      const name = 'photos/1/dashboard.jpg';
      final photo = {
        'kind': 'dashboard',
        'file': name,
        'size': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
      };
      Future<void> invalid({
        Map<String, Object>? change,
        String path = name,
        bool omit = false,
        bool extra = false,
        bool duplicate = false,
        int version = 1,
      }) async {
        final row = {
          ..._log(5000).copyWith(id: 1).toBackupMap(),
          'photos': [
            {...photo, ...?change},
          ],
        };
        final manifest = utf8.encode(
          jsonEncode({
            'format': 'dieseldusel',
            'version': version,
            'entries': [row, if (duplicate) row],
          }),
        );
        final checksum = utf8.encode(sha256.convert(manifest).toString());
        final zip = Archive()
          ..addFile(
            ArchiveFile.noCompress('manifest.json', manifest.length, manifest),
          )
          ..addFile(
            ArchiveFile.noCompress(
              'manifest.sha256',
              checksum.length,
              checksum,
            ),
          );
        if (!omit) {
          zip.addFile(ArchiveFile.noCompress(path, bytes.length, bytes));
        }
        if (extra) {
          zip.addFile(ArchiveFile.noCompress('extra', bytes.length, bytes));
        }
        await backup.writeAsBytes(ZipEncoder().encode(zip)!);
        await expectLater(
          FullBackup(target).restore(backup),
          throwsFormatException,
        );
        expect((await target.getAllLogs()).single.id, existing);
        expect(await images(target, existing), {
          PhotoKind.dashboard: [31],
        });
        expect((await target.imageStorageService.index()).keys, [existing]);
      }

      await invalid(change: {'size': 4});
      await invalid(
        change: {
          'sha256': sha256.convert([7, 8, 9]).toString(),
        },
      );
      await invalid(change: {'file': '../escape.jpg'}, path: '../escape.jpg');
      await invalid(omit: true);
      await invalid(extra: true);
      await invalid(duplicate: true);
      await invalid(version: 2);
    },
  );
}
