import 'dart:io';
import 'dart:typed_data';

import 'package:dieseldusel/services/photo_optimizer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

/// Dark left half, bright right half, plus noise like a real photo.
image.Image _photo(int width, int height) {
  final photo = image.Image(width: width, height: height);
  var noise = 7;
  for (final pixel in photo) {
    noise = (noise * 1103515245 + 12345) & 0x7fffffff;
    final value = (pixel.x < width / 2 ? 30 : 190) + (noise >> 16) % 30;
    pixel.setRgb(value, value, value);
  }
  return photo;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('dieseldusel_optimizer_');
  });
  tearDown(() => root.delete(recursive: true));

  Future<File> write(String name, Uint8List bytes) =>
      File('${root.path}/$name').writeAsBytes(bytes);

  test('a camera photo gets smaller, upright and loses its position', () async {
    final photo = _photo(2600, 1300);
    photo.exif.imageIfd.orientation = 6;
    photo.exif.gpsIfd['GPSLatitudeRef'] = image.IfdValueAscii('N');
    final source = await write('a.jpg', image.encodeJpg(photo, quality: 97));
    final before = await source.readAsBytes();
    expect(image.decodeJpg(before)!.exif.gpsIfd.isEmpty, isFalse);

    final path = await optimizePhoto(source.path);
    expect(path, isNot(source.path));
    final small = await File(path).readAsBytes();
    expect(small.length, lessThan(before.length ~/ 2));
    expect(await source.readAsBytes(), before);

    final result = image.decodeJpg(small)!;
    expect((result.width, result.height), (1024, 2048));
    expect(result.exif.imageIfd.orientation ?? 1, 1);
    expect(result.exif.gpsIfd.isEmpty, isTrue);
    // Rotated clockwise: what was left is now at the top.
    expect(result.getPixel(512, 300).r, lessThan(80));
    expect(result.getPixel(512, 1750).r, greaterThan(170));
  });

  test('a photo that is small already stays byte for byte', () async {
    final source = await write('b.jpg', image.encodeJpg(_photo(400, 300)));
    expect(await optimizePhoto(source.path), source.path);
  });

  test('transparent screenshots get a white background', () async {
    final shot = image.Image(width: 2400, height: 1200, numChannels: 4);
    for (final pixel in shot) {
      if (pixel.x < 1200) {
        pixel.setRgba(pixel.y * 7 % 256, pixel.x % 256, 0, 255);
      }
    }
    final source = await write('c.png', image.encodePng(shot, level: 0));
    final result = image.decodeJpg(
      await File(await optimizePhoto(source.path)).readAsBytes(),
    )!;
    expect((result.width, result.height), (2048, 1024));
    expect(result.getPixel(1800, 500).r, greaterThan(250));
  });

  test('unreadable or missing files are passed on unchanged', () async {
    final source = await write('d.jpg', Uint8List(900 * 1024));
    expect(await optimizePhoto(source.path), source.path);
    expect(await optimizePhoto('${root.path}/none'), '${root.path}/none');
  });

  test('proportions are kept and nothing is enlarged', () {
    expect(fitPhoto(4000, 3000, 2048), (width: 2048, height: 1536));
    expect(fitPhoto(3000, 4000, 2048), (width: 1536, height: 2048));
    expect(fitPhoto(800, 600, 2048), (width: 800, height: 600));
    expect(fitPhoto(9000, 2, 2048), (width: 2048, height: 1));
  });
}
