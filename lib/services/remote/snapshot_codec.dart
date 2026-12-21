import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../models/fuel_log.dart';
import '../../models/scan_photo.dart';
import '../../platform/platform.dart';
import 'remote_models.dart';
import 'vault_crypto.dart';

/// Content description of one photo. The bytes live in a separate blob.
typedef SnapshotPhoto = ({PhotoKind kind, int size, String sha256});

/// The complete logbook at one point in time, without photo bytes.
class SnapshotContent {
  const SnapshotContent(this.logs, this.photos);

  final List<FuelLog> logs;
  final Map<int, List<SnapshotPhoto>> photos;

  static const _maxClearBytes = 16 * 1024 * 1024;
  static const _damaged = RemoteBackupException(
    'Der Sicherungsstand ist beschädigt und kann nicht gelesen werden.',
  );
  static final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  List<Map<String, Object?>> _entries() => [
    for (final log in logs)
      {
        ...log.toBackupMap(),
        'photos': [
          for (final photo in photos[log.id] ?? const <SnapshotPhoto>[])
            {
              'kind': photo.kind.name,
              'size': photo.size,
              'sha256': photo.sha256,
            },
        ],
      },
  ];

  /// Identifies the content independent of the time of the backup.
  String digest() =>
      sha256.convert(utf8.encode(jsonEncode(_entries()))).toString();

  Uint8List encode(DateTime createdAt) {
    final clear = utf8.encode(
      jsonEncode({
        'format': 'dieseldusel-snapshot',
        'version': 1,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'logCount': logs.length,
        'photoCount': photos.values.fold(0, (n, group) => n + group.length),
        'entries': _entries(),
      }),
    );
    if (clear.length > _maxClearBytes) {
      throw const RemoteBackupException(
        'Das Fahrtenbuch ist zu groß für ein Backup.',
      );
    }
    return gzipEncode(clear);
  }

  static Future<SnapshotContent> decode(List<int> bytes) async {
    try {
      final clear = await gzipDecode(bytes, limit: _maxClearBytes);
      if (clear == null) throw _damaged;
      final data = jsonDecode(utf8.decode(clear)) as Map;
      if (data['format'] != 'dieseldusel-snapshot') throw _damaged;
      if (data['version'] != 1) {
        throw const RemoteBackupException(
          'Diese Sicherung stammt von einer neueren App-Version. '
          'Bitte aktualisiere DieselDusel.',
        );
      }
      final logs = <FuelLog>[];
      final photos = <int, List<SnapshotPhoto>>{};
      var photoCount = 0;
      for (final raw in data['entries'] as List) {
        final log = FuelLog.fromMap(raw as Map<String, dynamic>);
        if (photos.containsKey(log.id)) throw _damaged;
        final group = photos[log.id!] = [];
        for (final item in raw['photos'] as List) {
          final photo = (
            kind: PhotoKind.values.byName(item['kind'] as String),
            size: item['size'] as int,
            sha256: item['sha256'] as String,
          );
          if (photo.size <= 0 ||
              !_sha256Pattern.hasMatch(photo.sha256) ||
              group.any((other) => other.kind == photo.kind)) {
            throw _damaged;
          }
          group.add(photo);
          photoCount++;
        }
        logs.add(log);
      }
      if (data['logCount'] != logs.length || data['photoCount'] != photoCount) {
        throw _damaged;
      }
      return SnapshotContent(logs, photos);
    } on RemoteBackupException {
      rethrow;
    } catch (_) {
      throw _damaged;
    }
  }
}

final _snapshotPattern = RegExp(
  r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(\d{3})Z-[0-9a-f]{8}\.bin$',
);

String snapshotName(DateTime time) =>
    '${_stamp(time.toUtc())}-${randomHex(4)}.bin';

String _stamp(DateTime utc) {
  String pad(int value, [int width = 2]) => '$value'.padLeft(width, '0');
  return '${pad(utc.year, 4)}${pad(utc.month)}${pad(utc.day)}T'
      '${pad(utc.hour)}${pad(utc.minute)}${pad(utc.second)}'
      '${pad(utc.millisecond, 3)}Z';
}

/// The UTC time in a file name, or null for anything this app did not name.
DateTime? snapshotTime(String name) {
  final match = _snapshotPattern.firstMatch(name);
  if (match == null) return null;
  final [year, month, day, hour, minute, second, ms] = [
    for (var i = 1; i <= 7; i++) int.parse(match[i]!),
  ];
  final time = DateTime.utc(year, month, day, hour, minute, second, ms);
  // DateTime normalises 31 February; such a name is not ours.
  return name.startsWith(_stamp(time)) ? time : null;
}

/// Names to remove so that the [recent] newest snapshots and the last one of
/// every month remain. Unknown names are never returned. [current] always
/// stays, even if a wrong device clock makes it look old.
///
/// Blobs are deliberately not part of retention: another snapshot, or a
/// device that is uploading right now and has not written its snapshot yet,
/// may refer to them. Deleting one could silently damage a foreign backup,
/// while keeping it only costs storage.
List<String> expiredSnapshots(
  Iterable<String> names, {
  String? current,
  int recent = 20,
}) {
  final own = [
    for (final name in names.toSet())
      if (snapshotTime(name) case final time?) (name: name, time: time),
  ]..sort((a, b) => compareSnapshots(b.name, a.name));
  final months = <(int, int)>{};
  return [
    for (final (index, item) in own.indexed)
      // Newest first, so the first of each month is its last snapshot.
      if (!months.add((item.time.year, item.time.month)) &&
          index >= recent &&
          item.name != current)
        item.name,
  ];
}

/// The fixed-width UTC prefix makes names sort by time.
int compareSnapshots(String a, String b) => a.compareTo(b);
