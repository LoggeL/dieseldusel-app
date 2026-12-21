import '../models/fuel_log.dart';
import '../models/import_plan.dart';
import '../models/logbook.dart';
import '../models/scan_photo.dart';
import 'database.dart';
import 'image_storage_service.dart';

/// Coordinates database rows and their filesystem-owned scan images.
class FuelLogRepository {
  final DatabaseService databaseService;
  final ImageStorageService imageStorageService;

  FuelLogRepository({
    DatabaseService? databaseService,
    ImageStorageService? imageStorageService,
  }) : databaseService = databaseService ?? DatabaseService(),
       imageStorageService = imageStorageService ?? ImageStorageService();

  Future<int> insertLog(FuelLog log, {String? sourceImagePath}) async {
    if (sourceImagePath == null) return databaseService.insertLog(log);
    return insertWithPhotos(log, [
      ScanPhoto(PhotoKind.legacy, sourceImagePath),
    ]);
  }

  Future<int> insertWithPhotos(FuelLog log, List<ScanPhoto> photos) {
    if (photos.isEmpty) return insertLog(log);
    return _withPhotos(
      photos,
      (save) => databaseService.insertLog(log, beforeCommit: save),
    );
  }

  Future<int> updateWithPhotos(FuelLog log, List<ScanPhoto> photos) {
    if (photos.isEmpty) return updateLog(log);
    return _withPhotos(
      photos,
      (save) => databaseService.updateLog(log, beforeCommit: save),
    );
  }

  Future<int> _withPhotos(
    List<ScanPhoto> photos,
    Future<int> Function(Future<void> Function(int) save) write,
  ) async {
    List<ScanPhoto> saved = const [];
    try {
      return await write((id) async {
        saved = await imageStorageService.savePhotos(id, photos);
      });
    } catch (_) {
      // The filesystem operation may have succeeded before SQLite failed
      // to commit (e.g. disk full).
      await imageStorageService.rollbackPhotos(saved);
      rethrow;
    }
  }

  Future<List<int>> insertLogs(Iterable<FuelLog> logs) {
    return databaseService.insertLogs(logs);
  }

  Future<ImportPlan> previewImport(Iterable<FuelLog> logs) async {
    return ImportPlan.compare(stored: await getAllLogs(), incoming: logs);
  }

  Future<ImportPlan> importLogs(Iterable<FuelLog> logs) {
    return databaseService.importLogs(logs);
  }

  Future<int> updateLog(FuelLog log) => databaseService.updateLog(log);

  Future<int> deleteLog(int id) async {
    final deleted = await databaseService.deleteLog(id);
    if (deleted > 0) {
      try {
        await imageStorageService.deleteImage(id);
      } on Exception {
        // The database is authoritative. A failed best-effort image cleanup
        // must not make callers restore a row that has already been deleted.
      }
    }
    return deleted;
  }

  Future<void> clearAll() async {
    await databaseService.clearAll();
    try {
      await imageStorageService.deleteAllImages();
    } on Exception {
      // Keep clear-all semantics deterministic even if optional images cannot
      // be removed because external storage is temporarily unavailable.
    }
  }

  /// Keep an inaccessible photo directory from hiding the entire logbook.
  Future<Logbook> readLogbook() async {
    final logs = await getAllLogs();
    if (!logs.any((log) => log.id != null)) return Logbook(logs);
    try {
      return Logbook(logs, photos: await imageStorageService.index());
    } on Exception {
      return Logbook(logs, photoError: true);
    }
  }

  Future<List<FuelLog>> getAllLogs() => databaseService.getAllLogs();

  Future<FuelLog?> getLastLog() => databaseService.getLastLog();

  Future<Map<String, double>> getStats() => databaseService.getStats();
}
