import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/fuel_log.dart';
import '../models/import_plan.dart';
import '../models/scan_photo.dart';
import '../platform/platform.dart';
import 'fuel_log_repository.dart';

class BackupSummary {
  const BackupSummary(this.logCount, this.imageCount);

  final int logCount;
  final int imageCount;
}

class FullBackupPlan {
  const FullBackupPlan({
    required this.entries,
    required this.imageCount,
    required this.newImageCount,
    required this.conflictCount,
  });

  final ImportPlan entries;
  final int imageCount;
  final int newImageCount;

  /// Different bytes already occupy the same role at the matched stop.
  final int conflictCount;

  int get existingImageCount => imageCount - newImageCount - conflictCount;
}

/// Backup v1 uses a normal, uncompressed ZIP so photo files can be streamed
/// unchanged. The manifest also works as a standalone v1 JSON logbook.
class FullBackup {
  const FullBackup(this.repository);

  final FuelLogRepository repository;

  Future<BackupSummary> create(File target) async {
    await target.create(exclusive: true);
    try {
      final db = await repository.databaseService.database;
      return await db.transaction((transaction) async {
        final rows = await _logs(transaction);
        final images = await repository.imageStorageService.index();
        return _encode(target.path, rows, images);
      });
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }

  /// Consistent rows and photo files for backups that must not hold the
  /// database during a long upload. Entries are checked like in [create].
  Future<({List<FuelLog> logs, Map<int, List<ScanPhoto>> photos})>
  read() async {
    final db = await repository.databaseService.database;
    return db.transaction((transaction) async {
      final logs = await _logs(transaction);
      logs.forEach(_validateEntry);
      return (logs: logs, photos: await repository.imageStorageService.index());
    });
  }

  /// Writes a v1 ZIP from entries that are not in the local database.
  static Future<BackupSummary> write(
    File target,
    List<FuelLog> logs,
    Map<int, List<ScanPhoto>> photos,
  ) => _encode(target.path, logs, photos);

  Future<FullBackupPlan> preview(File file) => _import(file, restore: false);

  Future<FullBackupPlan> restore(File file) => _import(file, restore: true);

  Future<FullBackupPlan> _import(File file, {required bool restore}) async {
    final scratch = restore
        ? await Directory.systemTemp.createTemp('dieseldusel_restore_')
        : null;
    final saved = <ScanPhoto>[];
    final storage = repository.imageStorageService;
    try {
      // Check the entire archive before taking a write lock. Restore reads
      // the file again, never trusting a previous preview or source ID.
      final backup = await _decode(file.path, scratch?.path);
      final db = await repository.databaseService.database;
      return await db.transaction((transaction) async {
        final plan = ImportPlan.compare(
          stored: await _logs(transaction),
          incoming: backup.logs,
        );
        final existing = await storage.index();
        final ids = <int, int>{};
        for (final (index, match) in plan.matches.indexed) {
          if (match != null) ids[backup.logs[index].id!] = match.id!;
        }
        if (restore) {
          for (final log in plan.additions.reversed) {
            final id = await transaction.insert(
              'fuel_logs',
              log.toInsertMap()..remove('id'),
            );
            _check(
              !existing.containsKey(id),
              'Ein vorhandenes Foto kann keinem Tankstopp zugeordnet werden.',
            );
            ids[log.id!] = id;
          }
        }

        var imageCount = 0;
        var added = 0;
        var conflicts = 0;
        for (final entry in backup.photos.entries) {
          final id = ids[entry.key];
          final current = {
            for (final photo in existing[id] ?? const <ScanPhoto>[])
              photo.kind: photo.path,
          };
          final missing = <ScanPhoto>[];
          for (final photo in entry.value) {
            imageCount++;
            final local = current[photo.kind];
            if (local != null) {
              final hash = await sha256.bind(File(local).openRead()).first;
              if (hash.toString() != photo.hash) conflicts++;
            } else {
              added++;
              if (restore) missing.add(ScanPhoto(photo.kind, photo.path!));
            }
          }
          if (missing.isNotEmpty) {
            saved.addAll(await storage.savePhotos(id!, missing));
            for (final source in missing) {
              await File(source.path).delete();
            }
          }
        }
        return FullBackupPlan(
          entries: plan,
          imageCount: imageCount,
          newImageCount: added,
          conflictCount: conflicts,
        );
      });
    } catch (_) {
      // Also compensate if SQLite fails to commit after the last copy.
      if (saved.isNotEmpty) await storage.rollbackPhotos(saved);
      rethrow;
    } finally {
      try {
        await scratch?.delete(recursive: true);
      } on FileSystemException {
        // Cache cleanup must not change the result of a committed restore.
      }
    }
  }

  static Future<List<FuelLog>> _logs(Transaction transaction) async {
    final rows = await transaction.query(
      'fuel_logs',
      orderBy: 'date DESC, id DESC',
    );
    return rows.map(FuelLog.fromMap).toList(growable: false);
  }
}

const _manifest = 'manifest.json';
const _checksum = 'manifest.sha256';
const _maxManifestBytes = 16 * 1024 * 1024;
const _maxZipBytes = 0xfffffffe;

// Keep isolate closures separate from the SQLite transaction and repository.
Future<BackupSummary> _encode(
  String path,
  List<FuelLog> logs,
  Map<int, List<ScanPhoto>> images,
) => inBackground(() => _writeArchive(path, logs, images));

Future<_Backup> _decode(String path, String? stagingPath) =>
    inBackground(() => _readArchive(path, stagingPath));

String _photoName(int id, PhotoKind kind) => 'photos/$id/${kind.name}.jpg';

void _check(bool ok, [String message = 'Die ZIP-Sicherung ist beschädigt.']) {
  if (!ok) throw FormatException(message);
}

Future<BackupSummary> _writeArchive(
  String path,
  List<FuelLog> logs,
  Map<int, List<ScanPhoto>> images,
) async {
  final output = OutputFileStream(path, bufferSize: fileBuffer);
  final zip = ZipEncoder()..startEncode(output);
  final entries = <Map<String, dynamic>>[];
  var imageCount = 0;
  try {
    for (final log in logs) {
      _validateEntry(log);
      final photos = <Map<String, Object>>[];
      for (final photo in images[log.id] ?? const <ScanPhoto>[]) {
        await withFile(photo.path, () async {
          final name = _photoName(log.id!, photo.kind);
          final source = InputFileStream(photo.path);
          try {
            final size = source.length;
            _check(size > 0, 'Ein Scan-Foto ist leer.');
            // v1 uses a single standard ZIP directory (no ZIP64).
            _check(
              ++imageCount + 2 < 0xffff && output.length + size < _maxZipBytes,
              'Die Sicherung überschreitet die ZIP-Größenbegrenzung.',
            );
            final digest = await _digest(source);
            source.reset();
            zip.addFile(
              ArchiveFile.stream(name, size, source)
                ..compress = false
                ..crc32 = digest.crc,
              autoClose: false,
            );
            photos.add({
              'kind': photo.kind.name,
              'file': name,
              'size': size,
              'sha256': digest.hash,
            });
          } finally {
            source.closeSync();
          }
        });
      }
      entries.add({...log.toBackupMap(), 'photos': photos});
    }
    final manifest = utf8.encode(
      jsonEncode({
        'format': 'dieseldusel',
        'version': 1,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'entries': entries,
      }),
    );
    _check(
      manifest.length <= _maxManifestBytes,
      'Das Fahrtenbuch ist zu groß.',
    );
    final checksum = utf8.encode(sha256.convert(manifest).toString());
    zip.addFile(ArchiveFile.noCompress(_manifest, manifest.length, manifest));
    zip.addFile(ArchiveFile.noCompress(_checksum, checksum.length, checksum));
    zip.endEncode();
    _check(output.length <= _maxZipBytes, 'Die ZIP-Sicherung ist zu groß.');
    return BackupSummary(logs.length, imageCount);
  } finally {
    output.closeSync();
  }
}

typedef _Photo = ({PhotoKind kind, String hash, String? path});
typedef _Backup = ({List<FuelLog> logs, Map<int, List<_Photo>> photos});

Future<_Backup> _readArchive(String path, String? stagingPath) async {
  final input = InputFileStream(path);
  try {
    final files = _readDirectory(input);
    final manifest = _readBytes(files.remove(_manifest), _maxManifestBytes);
    final checksum = _readBytes(files.remove(_checksum), 64);
    _check(
      sha256.convert(manifest).toString() == ascii.decode(checksum),
      'Die Prüfsumme des Fahrtenbuchs stimmt nicht.',
    );
    final data = jsonDecode(utf8.decode(manifest)) as Map<String, dynamic>;
    _check(
      data['format'] == 'dieseldusel' && data['version'] == 1,
      'Dieses Sicherungsformat wird nicht unterstützt.',
    );
    final logs = <FuelLog>[];
    final photos = <int, List<_Photo>>{};
    var counter = 0;
    for (final raw in data['entries'] as List) {
      final log = FuelLog.fromMap(raw as Map<String, dynamic>);
      _validateEntry(log);
      _check(!photos.containsKey(log.id), 'Doppelte Eintrags-ID im Backup.');
      logs.add(log);
      final group = photos[log.id!] = [];
      for (final item in raw['photos'] as List) {
        final kind = PhotoKind.values.byName(item['kind'] as String);
        final name = _photoName(log.id!, kind);
        // Only generated paths may appear in the manifest. No archive name
        // ever becomes a path on the device, even in the staging directory.
        _check(
          item['file'] == name && files.containsKey(name),
          'Ein Fotopfad fehlt, ist doppelt oder ungültig.',
        );
        final header = files.remove(name)!;
        _check(
          item['size'] is int && item['size'] == header.uncompressedSize,
          'Die Größe eines Scan-Fotos stimmt nicht.',
        );
        final temp = stagingPath == null
            ? null
            : p.join(stagingPath, '${counter++}.jpg');
        final digest = await _digest(header.file!.rawContent!, target: temp);
        _check(
          digest.hash == item['sha256'] && digest.crc == header.crc32,
          'Die Prüfsumme eines Scan-Fotos stimmt nicht.',
        );
        group.add((kind: kind, hash: digest.hash, path: temp));
      }
    }
    _check(files.isEmpty, 'Die Sicherung enthält unbekannte Dateien.');
    return (logs: logs, photos: photos);
  } on FileSystemException {
    rethrow;
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException(
      'Die Datei ist keine gültige DieselDusel-Sicherung.',
    );
  } finally {
    input.closeSync();
  }
}

void _validateEntry(FuelLog log) {
  _check(
    log.id != null &&
        log.id! > 0 &&
        log.importIssues.isEmpty &&
        (log.createdAt == null || DateTime.tryParse(log.createdAt!) != null),
    'Ein Fahrtenbuch-Eintrag ist ungültig.',
  );
}

// Validate the standard end record before the archive library allocates
// the central directory. V1 stores regular files only, no links, encryption,
// compression, comments or duplicate names.
Map<String, ZipFileHeader> _readDirectory(InputFileStream input) {
  final length = input.length;
  _check(length >= 22 && length <= _maxZipBytes);
  final end = InputStream(input.subset(length - 22, 22).toUint8List());
  _check(end.readUint32() == ZipDirectory.eocdLocatorSignature);
  _check(end.readUint32() == 0);
  final count = end.readUint16();
  _check(count >= 2 && count < 0xffff && end.readUint16() == count);
  final size = end.readUint32();
  final start = end.readUint32();
  _check(
    end.readUint16() == 0 && size <= count * 128 && start + size == length - 22,
  );
  final directory = ZipDirectory.read(input);
  _check(directory.fileHeaders.length == count);
  final files = <String, ZipFileHeader>{};
  var offset = 0;
  for (final header in directory.fileHeaders) {
    final file = header.file!;
    final name = header.filename;
    final mode = (header.externalFileAttributes! >> 16) & 0xf000;
    _check(
      !files.containsKey(name) &&
          (mode == 0 || mode == 0x8000) &&
          header.compressionMethod == 0 &&
          file.compressionMethod == 0 &&
          header.generalPurposeBitFlag == file.flags &&
          file.flags & ~0x800 == 0 &&
          header.compressedSize == header.uncompressedSize &&
          header.uncompressedSize! > 0 &&
          file.rawContent!.length == header.uncompressedSize &&
          file.crc32 == header.crc32 &&
          header.localHeaderOffset == offset &&
          name.length <= 80 &&
          header.extraField.isEmpty &&
          file.extraField.isEmpty,
    );
    // The ZIP reader trusts the central directory when reading these fields.
    // Check that the local file header agrees before using its payload.
    final local = input.subset(offset + 18, 12 + name.length);
    _check(
      local.readUint32() == header.compressedSize &&
          local.readUint32() == header.uncompressedSize &&
          local.readUint16() == name.length &&
          local.readUint16() == 0 &&
          local.readString(size: name.length) == name,
    );
    offset += 30 + name.length + header.compressedSize!;
    files[name] = header;
  }
  _check(offset == start);
  return files;
}

List<int> _readBytes(ZipFileHeader? header, int limit) {
  _check(header != null && header.uncompressedSize! <= limit);
  final bytes = header!.file!.rawContent!.toUint8List();
  _check(getCrc32(bytes) == header.crc32);
  return bytes;
}

/// Hash and optionally stage one photo at a time with bounded memory.
Future<({String hash, int crc})> _digest(
  InputStreamBase source, {
  String? target,
}) async {
  final output = target == null
      ? null
      : File(target).openSync(mode: FileMode.write);
  var crc = 0;
  Stream<List<int>> chunks() async* {
    while (!source.isEOS) {
      final block = source.readBytes(256 * 1024).toUint8List();
      _check(block.isNotEmpty);
      crc = getCrc32(block, crc);
      output?.writeFromSync(block);
      yield block;
    }
  }

  try {
    final hash = await sha256.bind(chunks()).first;
    return (hash: hash.toString(), crc: crc);
  } finally {
    output?.closeSync();
  }
}
