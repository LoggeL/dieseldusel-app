import 'dart:io';
import 'package:path_provider/path_provider.dart';

class ImageStorageService {
  static ImageStorageService? _instance;
  final Future<Directory> Function() _documentsDirectory;

  factory ImageStorageService() =>
      _instance ??= ImageStorageService._(getApplicationDocumentsDirectory);

  ImageStorageService._(this._documentsDirectory);

  /// Creates an isolated service for tests or data migrations.
  ImageStorageService.forDirectory(Directory directory)
    : _documentsDirectory = (() async => directory);

  Future<Directory> _imagesDir({bool create = true}) async {
    final base = await _documentsDirectory();
    final dir = Directory('${base.path}/fuel_images');
    if (create && !await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  String _filename(int entryId) => 'fuel_$entryId.jpg';

  /// Save image file for a given entry ID. Returns saved path.
  Future<String> saveImage(int entryId, String sourcePath) async {
    final dir = await _imagesDir();
    final dest = File('${dir.path}/${_filename(entryId)}');
    await File(sourcePath).copy(dest.path);
    return dest.path;
  }

  /// Delete image for a given entry ID.
  Future<void> deleteImage(int entryId) async {
    final dir = await _imagesDir(create: false);
    final file = File('${dir.path}/${_filename(entryId)}');
    if (await file.exists()) await file.delete();
  }

  /// Removes all images associated with fuel-log entries.
  Future<void> deleteAllImages() async {
    final dir = await _imagesDir(create: false);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Returns the image file if it exists, else null.
  Future<File?> getImage(int entryId) async {
    final dir = await _imagesDir(create: false);
    final file = File('${dir.path}/${_filename(entryId)}');
    return await file.exists() ? file : null;
  }

  /// Synchronous path computation (for widgets that check file existence themselves).
  Future<String> imagePath(int entryId) async {
    final dir = await _imagesDir(create: false);
    return '${dir.path}/${_filename(entryId)}';
  }
}
