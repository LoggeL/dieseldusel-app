import 'dart:io';

import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../models/fuel_log.dart';
import '../models/fuel_log_statistics.dart';
import '../models/import_plan.dart';

class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal() : _directory = null;

  /// Isolate compatibility tests from the device's application database.
  DatabaseService.forDirectory(Directory directory) : _directory = directory;

  final Directory? _directory;
  Future<Database>? _databaseFuture;

  /// Caches the in-flight open operation as well as the opened database so
  /// concurrent first callers cannot initialize the same file twice.
  Future<Database> get database => _databaseFuture ??= _openDatabase();

  Future<Database> _openDatabase() async {
    try {
      return await _initDatabase();
    } catch (_) {
      _databaseFuture = null;
      rethrow;
    }
  }

  Future<Database> _initDatabase() async {
    final dbPath = _directory?.path ?? await getDatabasesPath();
    final path = join(dbPath, 'dieseldusel.db');
    return await openDatabase(
      path,
      version: 4,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE fuel_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            date TEXT,
            total_km INTEGER,
            trip_km REAL,
            liters REAL,
            costs REAL,
            euro_per_liter REAL,
            consumption_bordcomputer REAL,
            note TEXT,
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
          )
        ''');
        await db.execute(
          'CREATE INDEX IF NOT EXISTS idx_fuel_logs_date ON fuel_logs(date)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE fuel_logs ADD COLUMN consumption_bordcomputer REAL',
          );
        }
        // Keep the deprecated consumption column on v1/v2 databases.
        if (oldVersion < 4) {
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_fuel_logs_date ON fuel_logs(date)',
          );
        }
      },
    );
  }

  /// Keep an insert pending until any associated photos are in place.
  Future<int> insertLog(
    FuelLog log, {
    Future<void> Function(int id)? beforeCommit,
  }) async {
    log.validateOrThrow();
    final db = await database;
    if (beforeCommit == null) return db.insert('fuel_logs', log.toInsertMap());
    return db.transaction((transaction) async {
      final id = await transaction.insert('fuel_logs', log.toInsertMap());
      await beforeCommit(id);
      return id;
    });
  }

  /// Atomically inserts a set of validated logs.
  ///
  /// If validation or any SQLite write fails, no row from this call remains
  /// in the database.
  Future<List<int>> insertLogs(
    Iterable<FuelLog> logs, {
    ConflictAlgorithm conflictAlgorithm = ConflictAlgorithm.abort,
  }) async {
    final validatedLogs = logs.toList(growable: false);
    for (final log in validatedLogs) {
      log.validateOrThrow();
    }

    final db = await database;
    return db.transaction((transaction) async {
      final ids = <int>[];
      for (final log in validatedLogs) {
        ids.add(
          await transaction.insert(
            'fuel_logs',
            log.toInsertMap(),
            conflictAlgorithm: conflictAlgorithm,
          ),
        );
      }
      return ids;
    });
  }

  /// Recompute the comparison under the write lock. Two imports confirmed
  /// from the same preview must not both append the same missing copies.
  Future<ImportPlan> importLogs(Iterable<FuelLog> logs) async {
    final db = await database;
    return db.transaction((transaction) async {
      final rows = await transaction.query('fuel_logs');
      final plan = ImportPlan.compare(
        stored: rows.map(FuelLog.fromMap),
        incoming: logs,
      );
      // The app reads by date DESC, id DESC. Insert older entries first to
      // retain the file's order even for several stops on the same day.
      final batch = transaction.batch();
      for (final log in plan.additions.reversed) {
        batch.insert('fuel_logs', log.toInsertMap()..remove('id'));
      }
      if (plan.newCount > 0) await batch.commit(noResult: true);
      return plan;
    });
  }

  Future<int> updateLog(
    FuelLog log, {
    Future<void> Function(int id)? beforeCommit,
  }) async {
    if (log.id == null) {
      throw ArgumentError.value(log.id, 'log.id', 'darf nicht null sein');
    }
    final db = await database;
    return db.transaction((transaction) async {
      // Legacy zeroes may survive a note edit, but a known reading cannot
      // silently turn into a zero. Check the actual row, not UI state.
      final rows = await transaction.query(
        'fuel_logs',
        where: 'id = ?',
        whereArgs: [log.id],
      );
      if (rows.isEmpty) return 0;
      log.validateOrThrow(previous: FuelLog.fromMap(rows.single));
      final updated = await transaction.update(
        'fuel_logs',
        log.toMap()..remove('id'),
        where: 'id = ?',
        whereArgs: [log.id],
      );
      if (updated > 0) await beforeCommit?.call(log.id!);
      return updated;
    });
  }

  Future<int> deleteLog(int id) async {
    final db = await database;
    return await db.delete('fuel_logs', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<FuelLog>> getAllLogs() async {
    final db = await database;
    final maps = await db.query('fuel_logs', orderBy: 'date DESC, id DESC');
    return maps.map((map) => FuelLog.fromMap(map)).toList();
  }

  Future<FuelLog?> getLastLog() async {
    final db = await database;
    final maps = await db.query(
      'fuel_logs',
      orderBy: 'date DESC, id DESC',
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return FuelLog.fromMap(maps.first);
  }

  Future<Map<String, double>> getStats() async {
    final logs = await getAllLogs();
    return FuelLogStatistics.fromLogs(logs).toLegacyMap();
  }

  Future<void> clearAll() async {
    final db = await database;
    await db.delete('fuel_logs');
  }

  Future<void> close() async {
    final pendingDatabase = _databaseFuture;
    _databaseFuture = null;
    if (pendingDatabase != null) {
      final db = await pendingDatabase;
      await db.close();
    }
  }
}
