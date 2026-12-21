import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/platform.dart';
import 'full_backup.dart';

/// The picker owns the destination. A cancelled or failed copy is never
/// recorded as a successful backup and leaves no archive in the app cache.
class BackupExport {
  const BackupExport(
    this.backup, {
    this.cacheDirectory = getTemporaryDirectory,
  });

  final Future<Directory> Function() cacheDirectory;

  static const _channel = MethodChannel('dieseldusel/storage');
  static const _dateKey = 'last_full_backup';

  static Future<DateTime?> lastSuccessful() async {
    final prefs = await SharedPreferences.getInstance();
    return DateTime.tryParse(prefs.getString(_dateKey) ?? '');
  }

  final FullBackup backup;

  Future<({String filename, BackupSummary summary, DateTime date})?>
  save() async {
    final cache = await cacheDirectory();
    final working = await cache.createTemp('dieseldusel_export_');
    try {
      final now = DateTime.now();
      final stamp = now.toIso8601String().substring(0, 19).replaceAll(':', '-');
      final file = File(p.join(working.path, 'DieselDusel_$stamp.zip'));
      final summary = await backup.create(file);
      final String? name;
      if (kIsWeb) {
        name = p.basename(file.path);
        downloadFile(name, await file.readAsBytes());
      } else {
        name = await _channel.invokeMethod<String>('saveBackup', {
          'path': file.path,
        });
      }
      if (name == null) return null;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_dateKey, now.toIso8601String());
      } on Exception {
        // The user already owns a complete copy even if the hint cannot persist.
      }
      return (filename: name, summary: summary, date: now);
    } finally {
      try {
        await working.delete(recursive: true);
      } on FileSystemException {
        // A system cache eviction can race cleanup.
      }
    }
  }
}
