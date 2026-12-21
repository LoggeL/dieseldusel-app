import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'fuel_log_repository.dart';

enum MigrationOutcome { fresh, alreadyDone, migrated, unverified }

class MigrationReport {
  const MigrationReport(
    this.outcome, {
    this.entries = 0,
    this.photos = 0,
    this.firstDate,
    this.lastDate,
  });

  final MigrationOutcome outcome;
  final int entries;
  final int photos;
  final String? firstDate;
  final String? lastDate;
}

/// Carries a logbook from any released version into version 3.
///
/// The app ID, database file, row IDs and photo names stay the same, so the
/// rows never leave their file. What this class adds is proof and a way back:
/// it reads every row before the current code touches the database, keeps a
/// verified copy next to it, opens the logbook and compares row by row.
class LegacyMigration {
  LegacyMigration(this.repository, {Future<String> Function()? directory})
    : _directory = directory ?? getDatabasesPath;

  static const _key = 'app_generation';
  static const _generation = 3;
  static const copyName = 'dieseldusel_vor_v3.db';

  final FuelLogRepository repository;
  final Future<String> Function() _directory;

  /// Must run before the repository opens the database.
  Future<MigrationReport> run() async {
    final prefs = await SharedPreferences.getInstance();
    if ((prefs.getInt(_key) ?? 0) >= _generation) {
      return const MigrationReport(MigrationOutcome.alreadyDone);
    }
    final directory = await _directory();
    final file = File(p.join(directory, 'dieseldusel.db'));
    if (!await file.exists()) {
      await prefs.setInt(_key, _generation);
      return const MigrationReport(MigrationOutcome.fresh);
    }

    final before = await _read(file.path, checkpoint: true);
    if (before.isEmpty) {
      await prefs.setInt(_key, _generation);
      return const MigrationReport(MigrationOutcome.fresh);
    }

    var verified = true;
    try {
      await _keepCopy(file, before);
    } on Exception {
      // A full disk must not lock anyone out of their logbook. The marker
      // stays unset, so the next start tries the copy again.
      verified = false;
    }

    final db = await repository.databaseService.database;
    final after = await db.query('fuel_logs', orderBy: 'id');
    verified = verified && _same(before, after);
    if (verified) await prefs.setInt(_key, _generation);

    final book = await repository.readLogbook();
    return MigrationReport(
      verified ? MigrationOutcome.migrated : MigrationOutcome.unverified,
      entries: book.logs.length,
      photos: book.photoCount,
      firstDate: book.logs.lastOrNull?.date,
      lastDate: book.logs.firstOrNull?.date,
    );
  }

  /// Deleting the whole logbook also removes the copy made here.
  Future<void> discardCopy() async {
    final copy = File(p.join(await _directory(), copyName));
    if (await copy.exists()) await copy.delete();
  }

  Future<void> _keepCopy(File source, List<Map<String, Object?>> rows) async {
    final target = File(p.join(source.parent.path, copyName));
    // A copy from an interrupted first start is only replaced once the new
    // one is complete.
    final partial = File('${target.path}.part');
    if (await partial.exists()) await partial.delete();
    await source.copy(partial.path);
    if (!_same(rows, await _read(partial.path))) {
      await partial.delete();
      throw const FileSystemException('Sicherheitskopie unvollständig.');
    }
    await partial.rename(target.path);
  }

  /// Reads without declaring a version, so no upgrade runs here.
  static Future<List<Map<String, Object?>>> _read(
    String path, {
    bool checkpoint = false,
  }) async {
    final db = await openDatabase(path, singleInstance: false);
    try {
      if (checkpoint) await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      final table = await db.query(
        'sqlite_master',
        where: "type = 'table' AND name = 'fuel_logs'",
      );
      return table.isEmpty
          ? const []
          : await db.query('fuel_logs', orderBy: 'id');
    } finally {
      await db.close();
    }
  }

  /// Every column that existed before must hold the identical value. Columns
  /// added by an upgrade are allowed to appear, but only empty.
  static bool _same(
    List<Map<String, Object?>> before,
    List<Map<String, Object?>> after,
  ) {
    if (before.length != after.length) return false;
    for (var i = 0; i < before.length; i++) {
      final old = before[i];
      for (final MapEntry(:key, :value) in after[i].entries) {
        if (old.containsKey(key) ? old[key] != value : value != null) {
          return false;
        }
      }
      if (old.keys.any((key) => !after[i].containsKey(key))) return false;
    }
    return true;
  }
}
