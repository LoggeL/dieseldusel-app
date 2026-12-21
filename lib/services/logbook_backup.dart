import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/fuel_log.dart';
import '../platform/platform.dart';

/// Both formats include the entire logbook, including incomplete old entries.
/// CSV and JSON exclude scan files. Use FullBackup for entries with photos.
class LogbookBackup {
  const LogbookBackup._(this.filename, this.content);

  final String filename;
  final String content;

  static const _storage = MethodChannel('dieseldusel/storage');

  factory LogbookBackup.csv(Iterable<FuelLog> logs) {
    final buffer = StringBuffer()..writeln(FuelLog.csvHeader());
    for (final log in logs) {
      buffer.writeln(log.toCsvRow());
    }
    return LogbookBackup._(
      'dieseldusel_${_stamp(DateTime.now())}.csv',
      buffer.toString(),
    );
  }

  factory LogbookBackup.json(Iterable<FuelLog> logs) {
    final now = DateTime.now();
    return LogbookBackup._(
      'dieseldusel_backup_${_stamp(now)}.json',
      jsonEncode({
        'version': 1,
        'exported_at': now.toIso8601String(),
        'entries': logs.map((log) => log.toBackupMap()).toList(),
      }),
    );
  }

  static String _stamp(DateTime date) =>
      date.toIso8601String().substring(0, 19).replaceAll(':', '-');

  Future<String> saveToDownloads() async {
    if (kIsWeb) {
      downloadFile(filename, utf8.encode(content));
      return filename;
    }
    final path = await _storage.invokeMethod<String>('saveToDownloads', {
      'filename': filename,
      'content': content,
    });
    if (path == null || path.trim().isEmpty) {
      throw const FileSystemException('Speicherort nicht bestätigt.');
    }
    return path;
  }

  Future<void> share(String? userName) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/$filename');
    await file.writeAsString(content);
    final name = userName?.trim() ?? '';
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        subject: name.isEmpty
            ? 'DieselDusel Backup'
            : 'DieselDusel Backup - $name',
      ),
    );
  }
}
