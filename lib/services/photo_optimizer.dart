import 'dart:io';

import '../platform/platform.dart';

/// Large enough to read the small print of a receipt.
const int maxPhotoEdge = 2048;
const int photoQuality = 85;

/// Photos below both limits are kept, compressing them again only costs
/// quality.
const int _smallEnough = 700 * 1024;

/// Turns a picked photo into a smaller JPEG and returns its path. Position and
/// camera data are dropped. The picked file stays as it is, and its path is
/// returned if there is nothing to gain or the format is unknown.
///
/// Only for new photos: restored ones must keep their checksum.
Future<String> optimizePhoto(String path) async {
  final source = File(path);
  if (!source.existsSync()) return path;
  try {
    final bytes = await source.readAsBytes();
    final small = await shrinkPhoto(
      bytes,
      maxEdge: maxPhotoEdge,
      quality: photoQuality,
      keepBelow: _smallEnough,
    );
    if (small == null || small.isEmpty || small.length >= bytes.length) {
      return path;
    }
    final target = File('$path.small.jpg');
    await target.writeAsBytes(small, flush: true);
    return target.path;
  } on Exception {
    // A large photo is better than none.
    return path;
  }
}

/// Never enlarges, keeps the proportions.
({int width, int height}) fitPhoto(int width, int height, int maxEdge) {
  final longest = width > height ? width : height;
  if (longest <= maxEdge) return (width: width, height: height);
  int scaled(int edge) => (edge * maxEdge / longest).round().clamp(1, maxEdge);
  return (width: scaled(width), height: scaled(height));
}
