import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/scan_photo.dart';
import '../platform/platform.dart';

/// Owns the private originals, independent of temporary picker files.
class ImageStorageService {
  static ImageStorageService? _instance;
  final Future<Directory> Function() _documentsDirectory;

  factory ImageStorageService() =>
      _instance ??= ImageStorageService._(getApplicationDocumentsDirectory);

  ImageStorageService._(this._documentsDirectory);

  ImageStorageService.forDirectory(Directory directory)
    : _documentsDirectory = (() async => directory);

  Future<Directory> _imagesDir() async {
    final base = await _documentsDirectory();
    return Directory(p.join(base.path, 'fuel_images'));
  }

  static final _filename = RegExp(
    r'^fuel_([0-9]+)(?:_(dashboard|receipt))?\.jpg$',
  );

  String _path(Directory dir, int id, PhotoKind kind) {
    final suffix = kind == PhotoKind.legacy ? '' : '_${kind.name}';
    return p.join(dir.path, 'fuel_$id$suffix.jpg');
  }

  /// A single directory listing supplies every tab, without decoding images
  /// or asking the platform for the documents directory for each row.
  Future<Map<int, List<ScanPhoto>>> index() async {
    final dir = await _imagesDir();
    final index = <int, List<ScanPhoto>>{};
    if (!await dir.exists()) return index;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final match = _filename.firstMatch(p.basename(entity.path));
      if (match == null) continue;
      final id = int.tryParse(match[1]!);
      if (id == null) continue;
      final kind = PhotoKind.values.byName(match[2] ?? 'legacy');
      (index[id] ??= []).add(ScanPhoto(kind, entity.path));
    }
    for (final group in index.values) {
      group.sort((a, b) => a.kind.index.compareTo(b.kind.index));
    }
    return index;
  }

  Future<List<ScanPhoto>> getImages(int entryId) async {
    final dir = await _imagesDir();
    final result = <ScanPhoto>[];
    for (final kind in PhotoKind.values) {
      final path = _path(dir, entryId, kind);
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.file) {
        result.add(ScanPhoto(kind, path));
      }
    }
    return result;
  }

  /// Reserve destinations exclusively. On a failure (including the second
  /// copy) only files reserved by this call are removed, never the originals.
  Future<List<ScanPhoto>> savePhotos(
    int entryId,
    Iterable<ScanPhoto> photos,
  ) async {
    final sources = photos.toList(growable: false);
    if (sources.isEmpty) return const [];
    final dir = await _imagesDir();
    await dir.create(recursive: true);
    final saved = <ScanPhoto>[];
    try {
      for (final source in sources) {
        final file = File(source.path);
        final length = await file.length();
        if (length == 0) throw const FileSystemException('Das Foto ist leer.');
        final target = File(_path(dir, entryId, source.kind));
        await target.create(exclusive: true);
        saved.add(ScanPhoto(source.kind, target.path));
        await file.copy(target.path);
        if (await target.length() != length) {
          throw const FileSystemException('Das Foto ist unvollständig.');
        }
      }
      await syncFiles();
      return saved;
    } catch (_) {
      await rollbackPhotos(saved);
      rethrow;
    }
  }

  Future<void> rollbackPhotos(Iterable<ScanPhoto> saved) async {
    if (saved.isEmpty) return;
    final dir = await _imagesDir();
    for (final photo in saved) {
      if (p.dirname(photo.path) != dir.path ||
          !_filename.hasMatch(p.basename(photo.path))) {
        throw ArgumentError('Unbekannter Fotopfad.');
      }
      try {
        await File(photo.path).delete();
      } on PathNotFoundException {
        // This destination is already gone.
      }
    }
    await syncFiles();
  }

  Future<void> deleteImage(int entryId) async =>
      rollbackPhotos(await getImages(entryId));

  Future<void> deleteAllImages() async {
    final dir = await _imagesDir();
    if (await dir.exists()) await dir.delete(recursive: true);
    await syncFiles();
  }

  Future<String> saveImage(int entryId, String sourcePath) async =>
      (await savePhotos(entryId, [
        ScanPhoto(PhotoKind.legacy, sourcePath),
      ])).single.path;

  Future<File?> getImage(int entryId) async {
    final photos = await getImages(entryId);
    return photos.isEmpty ? null : File(photos.first.path);
  }

  Future<String> imagePath(int entryId) async =>
      _path(await _imagesDir(), entryId, PhotoKind.legacy);
}
