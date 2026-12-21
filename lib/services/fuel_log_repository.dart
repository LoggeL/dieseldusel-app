import '../models/fuel_log.dart';
import '../models/import_plan.dart';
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
    final id = await databaseService.insertLog(log);
    if (sourceImagePath == null) return id;

    try {
      await imageStorageService.saveImage(id, sourceImagePath);
      return id;
    } catch (_) {
      await databaseService.deleteLog(id);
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

  Future<List<FuelLog>> getAllLogs() => databaseService.getAllLogs();

  Future<FuelLog?> getLastLog() => databaseService.getLastLog();

  Future<Map<String, double>> getStats() => databaseService.getStats();
}
