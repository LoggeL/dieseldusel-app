import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';

import '../services/photo_optimizer.dart' show fitPhoto;
import '../services/remote/remote_models.dart';

/// The backup service next to this app. Only the web version has one.
Uri? get ownBackupService => null;

Future<void> preparePlatform() async {}

/// Heavy work away from the interface.
Future<T> inBackground<T>(FutureOr<T> Function() work) => Isolate.run(work);

/// Completes once saved and deleted documents are permanent.
Future<void> syncFiles() async {}

/// Guarantees synchronous access to a document while [action] runs.
Future<T> withFile<T>(String path, Future<T> Function() action) => action();

/// Buffer for writing large files, null for the default.
const int? fileBuffer = null;

ImageProvider photoProvider(String path) => FileImage(File(path));

Future<String> pickedPath(XFile file) async => file.path;

/// An upright JPEG with at most [maxEdge] pixels per side, null if the photo
/// already fits and has no more than [keepBelow] bytes.
///
/// The system decoder reads large photos at reduced size right away and knows
/// more formats than Dart code. Only the encoder needs an isolate.
Future<Uint8List?> shrinkPhoto(
  Uint8List bytes, {
  required int maxEdge,
  required int quality,
  required int keepBelow,
}) async {
  var fits = false;
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) {
      final size = fitPhoto(width, height, maxEdge);
      fits = size.width == width && size.height == height;
      return ui.TargetImageSize(width: size.width, height: size.height);
    },
  );
  try {
    if (fits && bytes.length <= keepBelow) return null;
    final frame = (await codec.getNextFrame()).image;
    try {
      final width = frame.width, height = frame.height;
      final data = await frame.toByteData();
      if (data == null) return null;
      final pixels = data.buffer.asUint8List();
      return await Isolate.run(() => _encode(pixels, width, height, quality));
    } finally {
      frame.dispose();
    }
  } finally {
    codec.dispose();
  }
}

Uint8List _encode(Uint8List pixels, int width, int height, int quality) {
  // JPEG has no transparency. Colors are premultiplied, so this is white paper.
  for (var i = 0; i < pixels.length; i += 4) {
    final missing = 255 - pixels[i + 3];
    if (missing == 0) continue;
    pixels[i] += missing;
    pixels[i + 1] += missing;
    pixels[i + 2] += missing;
  }
  return image.encodeJpg(
    image.Image.fromBytes(
      width: width,
      height: height,
      bytes: pixels.buffer,
      numChannels: 4,
    ),
    quality: quality,
  );
}

/// Hands a file to the browser's download list.
void downloadFile(String name, List<int> bytes) =>
    throw UnsupportedError('Nur im Browser verfügbar.');

Uint8List gzipEncode(List<int> bytes) => Uint8List.fromList(gzip.encode(bytes));

/// Null if the result would exceed [limit].
Future<Uint8List?> gzipDecode(List<int> bytes, {required int limit}) async {
  final clear = BytesBuilder(copy: false);
  await for (final chunk in gzip.decoder.bind(Stream.value(bytes))) {
    clear.add(chunk);
    if (clear.length > limit) return null;
  }
  return clear.takeBytes();
}

typedef FetchResponse = ({int status, Uint8List body});

/// One request with the browser's own network stack.
Future<FetchResponse> fetchBytes(
  String method,
  Uri uri,
  Map<String, String> headers,
  List<int>? body, {
  required Future<void> abort,
}) => throw UnsupportedError('Nur im Browser verfügbar.');

typedef GoogleToken = ({String token, Duration lifetime});

const _google = MethodChannel('dieseldusel/google');

/// Google recognises the app by its name and signature. Nothing has to be
/// configured here.
bool get googleAvailable => Platform.isAndroid;

Future<void> prepareGoogle() async {}

Future<GoogleToken> requestGoogleToken({
  required String? account,
  required bool interactive,
  required bool choose,
}) async {
  try {
    final token = await _google.invokeMethod<String>('token', {
      'account': account,
      'interactive': interactive,
      'choose': choose,
    });
    // Play services renew their own copy in time and drop refused ones.
    return (token: token!, lifetime: const Duration(minutes: 5));
  } on PlatformException catch (error) {
    throw switch (error.code) {
      'SIGN_IN_REQUIRED' => const RemoteSignInRequired(),
      'DENIED' => const RemoteSignInRequired(
        'Der Zugriff auf Google Drive wurde nicht erlaubt. Melde dich noch einmal an und setze das Häkchen für Google Drive.',
      ),
      'CANCELLED' => const RemoteSignInRequired(
        'Die Anmeldung bei Google wurde abgebrochen.',
      ),
      'NETWORK' => const RemoteBackupException(
        'Google ist nicht erreichbar. Bitte prüfe deine Internetverbindung.',
      ),
      'NOT_REGISTERED' => const RemoteBackupException(
        'Diese App-Version ist bei Google nicht für die Anmeldung eingetragen.',
      ),
      'UNAVAILABLE' => const RemoteBackupException(
        'Auf diesem Gerät fehlen die Google-Dienste oder sie sind veraltet.',
      ),
      _ => const RemoteBackupException(
        'Die Anmeldung bei Google hat nicht geklappt. Bitte versuche es noch einmal.',
      ),
    };
  }
}

Future<void> discardGoogleToken(String token) async {
  try {
    await _google.invokeMethod<void>('forget', {'token': token});
  } on PlatformException {
    // The next request shows whether a new one is available.
  }
}
