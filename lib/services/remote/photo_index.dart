import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../platform/platform.dart';
import 'remote_models.dart';
import 'vault_crypto.dart';

/// Larger files cannot be encrypted in the memory of a phone.
const maxPhotoBytes = 64 * 1024 * 1024;

typedef PhotoFingerprint = ({int size, String sha256});

/// A photo disappeared or changed while a backup was running.
class PhotoChanged implements Exception {
  const PhotoChanged();
}

/// Fingerprints all photos. Results are remembered by path, size and
/// modification time in [cache], so a backup after every fuel stop does not
/// read the whole photo collection again. The cache is only a shortcut: each
/// upload hashes the bytes it actually sends.
Future<Map<String, PhotoFingerprint>> fingerprintPhotos(
  List<String> paths,
  File cache,
) {
  final cachePath = cache.path;
  return inBackground(() async {
    final file = File(cachePath);
    var known = const <String, dynamic>{};
    try {
      known = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      // Missing or damaged: everything is read again.
    }
    final result = <String, PhotoFingerprint>{};
    final remembered = <String, Object>{};
    var changed = false;
    for (final path in paths) {
      final stat = await FileStat.stat(path);
      if (stat.type != FileSystemEntityType.file) throw const PhotoChanged();
      if (stat.size == 0) {
        throw const RemoteBackupException('Ein Scan-Foto ist leer.');
      }
      if (stat.size > maxPhotoBytes) {
        throw const RemoteBackupException(
          'Ein Scan-Foto ist zu groß für das Remote-Backup.',
        );
      }
      final modified = stat.modified.millisecondsSinceEpoch;
      final entry = known[path];
      final String hash;
      if (entry case [
        final int size,
        final int time,
        final String digest,
      ] when size == stat.size && time == modified) {
        hash = digest;
      } else {
        try {
          hash = (await sha256.bind(File(path).openRead()).first).toString();
        } on PathNotFoundException {
          throw const PhotoChanged();
        }
        changed = true;
      }
      result[path] = (size: stat.size, sha256: hash);
      remembered[path] = [stat.size, modified, hash];
    }
    if (changed || remembered.length != known.length) {
      try {
        await file.writeAsString(jsonEncode(remembered));
      } on FileSystemException {
        // Only costs time on the next run.
      }
    }
    return result;
  });
}

/// Encrypts exactly the bytes described by [expected].
Future<Uint8List> sealPhoto(
  VaultKey key,
  String path,
  PhotoFingerprint expected,
) => inBackground(() async {
  final Uint8List bytes;
  try {
    bytes = await File(path).readAsBytes();
  } on PathNotFoundException {
    throw const PhotoChanged();
  }
  if (sha256.convert(bytes).toString() != expected.sha256) {
    throw const PhotoChanged();
  }
  return key.seal(VaultPurpose.blob, key.blobName(expected.sha256), bytes);
});

/// Decrypts and verifies a photo before it is written to [target].
Future<void> openPhoto(
  VaultKey key,
  Uint8List sealed,
  PhotoFingerprint expected,
  String target,
) => inBackground(() async {
  final bytes = await key.unseal(
    VaultPurpose.blob,
    key.blobName(expected.sha256),
    sealed,
  );
  if (bytes.length != expected.size ||
      sha256.convert(bytes).toString() != expected.sha256) {
    throw const RemoteBackupException(
      'Ein Foto der Sicherung ist beschädigt oder wurde verändert.',
    );
  }
  await File(target).writeAsBytes(bytes, flush: true);
});
