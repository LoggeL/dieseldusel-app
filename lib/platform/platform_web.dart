import 'dart:async';
import 'dart:io' as io;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'package:web/web.dart' as web;

import '../services/photo_optimizer.dart' show fitPhoto;
import '../services/remote/remote_models.dart';

/// Web app and backup service share one container and one address.
Uri? get ownBackupService =>
    Uri.parse(web.window.location.origin).replace(path: '/backup/');

const _documents = '/documents';
const _cache = '/cache';

late _BrowserFiles _files;
Future<void>? _prepared;

/// Must finish before anything touches files or the database.
Future<void> preparePlatform() => _prepared ??= _prepare();

Future<void> _prepare() async {
  await _loadFonts();
  databaseFactory = databaseFactoryFfiWeb;
  PathProviderPlatform.instance = _Paths();
  _files = _BrowserFiles();
  io.IOOverrides.global = _Overrides(_files);
  await _files.open();
  // Otherwise the browser may drop the logbook when the disk gets full.
  web.window.navigator.storage.persist().toDart.ignore();
}

/// Served from our own server, so no request goes to a font service.
Future<void> _loadFonts() async {
  final roboto = FontLoader('Roboto');
  for (final file in [
    'roboto/v32/KFOmCnqEu92Fr1Me4GZLCzYlKw.woff2',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]) {
    roboto.addFont(
      http
          .readBytes(Uri.base.resolve('fonts/$file'))
          .then(ByteData.sublistView),
    );
  }
  try {
    await roboto.load();
  } on Exception {
    // Text then appears in a substitute font.
  }
}

/// Browsers have no isolates. Let the interface draw its busy state first.
Future<T> inBackground<T>(FutureOr<T> Function() work) async {
  await Future<void>.delayed(const Duration(milliseconds: 30));
  return work();
}

Future<void> syncFiles() => _files.sync();

Future<T> withFile<T>(String path, Future<T> Function() action) =>
    _files.hold(path, action);

/// Memory files are copied on every write, so write rarely.
const int fileBuffer = 16 * 1024 * 1024;

ImageProvider photoProvider(String path) => _StoredImage(path);

var _picks = 0;

/// Pickers hand out blob URLs here. The app wants a file it can copy.
Future<String> pickedPath(XFile file) async {
  final path = p.join(_cache, 'pick_${_picks++}.jpg');
  await io.File(path).writeAsBytes(await file.readAsBytes());
  return path;
}

/// The browser decodes and encodes outside of the interface.
Future<Uint8List?> shrinkPhoto(
  Uint8List bytes, {
  required int maxEdge,
  required int quality,
  required int keepBelow,
}) async {
  final url = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS));
  try {
    // An image element applies the orientation tag in every browser.
    final source = web.HTMLImageElement()..src = url;
    try {
      await source.decode().toDart;
    } catch (_) {
      throw const FormatException('Unbekanntes Bildformat.');
    }
    final (width, height) = (source.naturalWidth, source.naturalHeight);
    final size = fitPhoto(width, height, maxEdge);
    if (size.width == width && bytes.length <= keepBelow) return null;
    final canvas = web.HTMLCanvasElement()
      ..width = size.width
      ..height = size.height;
    canvas.getContext('2d')! as web.CanvasRenderingContext2D
      ..fillStyle = '#fff'.toJS
      ..fillRect(0, 0, size.width, size.height)
      ..imageSmoothingEnabled = true
      ..imageSmoothingQuality = 'high'
      ..drawImage(source, 0, 0, size.width, size.height);
    final result = Completer<web.Blob?>();
    canvas.toBlob(
      ((web.Blob? blob) => result.complete(blob)).toJS,
      'image/jpeg',
      (quality / 100).toJS,
    );
    final blob = await result.future;
    if (blob == null) return null;
    return (await blob.arrayBuffer().toDart).toDart.asUint8List();
  } finally {
    web.URL.revokeObjectURL(url);
  }
}

void downloadFile(String name, List<int> bytes) {
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final url = web.URL.createObjectURL(web.Blob([data.toJS].toJS));
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body!.append(anchor);
  anchor.click();
  anchor.remove();
  Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
}

Uint8List gzipEncode(List<int> bytes) =>
    Uint8List.fromList(GZipEncoder().encode(bytes)!);

/// Only called with authenticated data, so the check may come last.
Future<Uint8List?> gzipDecode(List<int> bytes, {required int limit}) async {
  final clear = GZipDecoder().decodeBytes(bytes);
  return clear.length > limit ? null : Uint8List.fromList(clear);
}

typedef FetchResponse = ({int status, Uint8List body});

/// Redirects are an error: the login must not travel to another address.
Future<FetchResponse> fetchBytes(
  String method,
  Uri uri,
  Map<String, String> headers,
  List<int>? body, {
  required Future<void> abort,
}) async {
  final request = http.AbortableRequest(method, uri, abortTrigger: abort)
    ..followRedirects = false
    ..headers.addAll(headers);
  if (body != null) request.bodyBytes = body;
  final client = http.Client();
  try {
    final response = await client.send(request);
    return (status: response.statusCode, body: await response.stream.toBytes());
  } finally {
    client.close();
  }
}

class _Paths extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => _documents;
  @override
  Future<String?> getTemporaryPath() async => _cache;
}

/// Backs dart:io. Temporary files live in memory. Documents move to IndexedDB
/// with [sync]; memory then only keeps an empty placeholder for each, because
/// years of photos do not fit into the memory of a browser tab.
class _BrowserFiles {
  _BrowserFiles() {
    memory.directory(_documents).createSync();
    memory.directory(_cache).createSync();
  }

  static const _content = 'content';
  static const _info = 'info';

  final memory = MemoryFileSystem();
  final stored = <String, ({int size, DateTime modified})>{};
  final _held = <String>{};
  late final web.IDBDatabase _database;
  Future<void> _queue = Future.value();

  Future<void> open() async {
    final request = web.window.indexedDB.open('dieseldusel_files', 1);
    request.onupgradeneeded = ((web.Event _) {
      (request.result as web.IDBDatabase)
        ..createObjectStore(_content)
        ..createObjectStore(_info);
    }).toJS;
    _database = await _result(request) as web.IDBDatabase;
    await sync();
  }

  /// One after the other, and a failure only concerns its caller.
  Future<void> sync() {
    final result = _queue.then((_) => _sync());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _sync() async {
    final present = {
      for (final entity
          in memory.directory(_documents).listSync(recursive: true))
        if (entity is File) entity.path: entity,
    };
    for (final path in [...stored.keys]) {
      if (present.containsKey(path)) continue;
      await _write((content, info) {
        content.delete(path.toJS);
        info.delete(path.toJS);
      });
      stored.remove(path);
    }
    for (final MapEntry(key: path, value: file) in present.entries) {
      if (stored.containsKey(path)) continue;
      final bytes = file.readAsBytesSync();
      // Reserved for a photo that is still being copied.
      if (bytes.isEmpty) continue;
      final modified = file.lastModifiedSync();
      await _write((content, info) {
        content.put(bytes.toJS, path.toJS);
        info.put(
          [bytes.length.toJS, modified.millisecondsSinceEpoch.toJS].toJS,
          path.toJS,
        );
      });
      stored[path] = (size: bytes.length, modified: modified);
      file.writeAsBytesSync(const []);
    }
    await _readIndex();
  }

  /// Another tab may have added or removed documents.
  Future<void> _readIndex() async {
    final store = _database
        .transaction(_info.toJS, 'readonly')
        .objectStore(_info);
    final requests = (store.getAllKeys(), store.getAll());
    final keys = (await _result(requests.$1) as JSArray<JSString>).toDart;
    final infos =
        (await _result(requests.$2) as JSArray<JSArray<JSNumber>>).toDart;
    final known = {for (final key in keys) key.toDart};
    for (final path in [...stored.keys]) {
      if (known.contains(path)) continue;
      stored.remove(path);
      final file = memory.file(path);
      if (file.existsSync()) file.deleteSync();
    }
    for (final (index, key) in keys.indexed) {
      final path = key.toDart;
      if (stored.containsKey(path)) continue;
      final [size, modified] = infos[index].toDart;
      stored[path] = (
        size: size.toDartInt,
        modified: DateTime.fromMillisecondsSinceEpoch(modified.toDartInt),
      );
      memory.file(path)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(const []);
    }
  }

  Future<Uint8List> read(String path) async {
    final bytes = await _result(
      _database
          .transaction(_content.toJS, 'readonly')
          .objectStore(_content)
          .get(path.toJS),
    );
    if (bytes == null) {
      throw io.PathNotFoundException(path, const io.OSError());
    }
    return (bytes as JSUint8Array).toDart;
  }

  Future<T> hold<T>(String path, Future<T> Function() action) async {
    if (!stored.containsKey(path)) return action();
    final file = memory.file(path)..writeAsBytesSync(await read(path));
    _held.add(path);
    try {
      return await action();
    } finally {
      _held.remove(path);
      file.writeAsBytesSync(const []);
    }
  }

  bool isPlaceholder(String path) =>
      stored.containsKey(path) && !_held.contains(path);

  /// Both stores change together or not at all.
  Future<void> _write(
    void Function(web.IDBObjectStore content, web.IDBObjectStore info) action,
  ) {
    final transaction = _database.transaction(
      [_content.toJS, _info.toJS].toJS,
      'readwrite',
    );
    final completer = Completer<void>();
    transaction.oncomplete = ((web.Event _) => completer.complete()).toJS;
    transaction.onabort = ((web.Event _) {
      completer.completeError(
        const io.FileSystemException(
          'Der Browser konnte das Foto nicht speichern. '
          'Prüfe den freien Speicherplatz.',
        ),
      );
    }).toJS;
    action(transaction.objectStore(_content), transaction.objectStore(_info));
    return completer.future;
  }

  static Future<JSAny?> _result(web.IDBRequest request) {
    final completer = Completer<JSAny?>();
    request.onsuccess = ((web.Event _) {
      completer.complete(request.result);
    }).toJS;
    request.onerror = ((web.Event _) {
      completer.completeError(
        const io.FileSystemException(
          'Der Speicher des Browsers ist nicht lesbar.',
        ),
      );
    }).toJS;
    return completer.future;
  }
}

class _Document extends ForwardingFileSystemEntity<File, io.File>
    with ForwardingFile {
  _Document(this._files, this.delegate);

  final _BrowserFiles _files;
  @override
  final File delegate;

  @override
  FileSystem get fileSystem => delegate.fileSystem;
  @override
  String get basename => delegate.basename;
  @override
  String get dirname => delegate.dirname;
  @override
  File wrapFile(io.File delegate) => _Document(_files, delegate as File);
  @override
  Directory wrapDirectory(io.Directory delegate) => delegate as Directory;
  @override
  Link wrapLink(io.Link delegate) => delegate as Link;

  bool get _placeholder => _files.isPlaceholder(path);

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) async {
    if (exclusive && delegate.existsSync()) {
      throw io.PathExistsException(path, const io.OSError());
    }
    return super.create(recursive: recursive);
  }

  @override
  Future<int> length() async => lengthSync();
  @override
  int lengthSync() =>
      _placeholder ? _files.stored[path]!.size : delegate.lengthSync();
  @override
  Future<Uint8List> readAsBytes() async =>
      _placeholder ? await _files.read(path) : await delegate.readAsBytes();
  @override
  Stream<Uint8List> openRead([int? start, int? end]) =>
      Stream.fromFuture(readAsBytes()).map(
        (bytes) => start == null && end == null
            ? bytes
            : Uint8List.sublistView(bytes, start ?? 0, end),
      );
}

class _Stat implements io.FileStat {
  _Stat(this.size, this.modified);

  @override
  final int size;
  @override
  final DateTime modified;
  @override
  DateTime get accessed => modified;
  @override
  DateTime get changed => modified;
  @override
  int get mode => 0x1a4;
  @override
  io.FileSystemEntityType get type => io.FileSystemEntityType.file;
  @override
  String modeString() => 'rw-r--r--';
}

final class _Overrides extends io.IOOverrides {
  _Overrides(this._files);

  final _BrowserFiles _files;
  MemoryFileSystem get _memory => _files.memory;

  @override
  io.File createFile(String path) {
    final file = _memory.file(path);
    return p.isWithin(_documents, path) ? _Document(_files, file) : file;
  }

  @override
  io.Directory createDirectory(String path) => _memory.directory(path);
  @override
  io.Link createLink(String path) => _memory.link(path);
  @override
  io.Directory getCurrentDirectory() => _memory.currentDirectory;
  @override
  io.Directory getSystemTempDirectory() => _memory.directory(_cache);
  @override
  Future<io.FileStat> stat(String path) async => statSync(path);
  @override
  io.FileStat statSync(String path) {
    if (!_files.isPlaceholder(path)) return _memory.statSync(path);
    final info = _files.stored[path]!;
    return _Stat(info.size, info.modified);
  }

  @override
  Future<io.FileSystemEntityType> fseGetType(String path, bool followLinks) =>
      _memory.type(path, followLinks: followLinks);
  @override
  io.FileSystemEntityType fseGetTypeSync(String path, bool followLinks) =>
      _memory.typeSync(path, followLinks: followLinks);
}

@immutable
class _StoredImage extends ImageProvider<_StoredImage> {
  const _StoredImage(this.path);

  final String path;

  @override
  Future<_StoredImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _StoredImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final bytes = await io.File(path).readAsBytes();
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // Do not remember a failure.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is _StoredImage && other.path == path;
  @override
  int get hashCode => path.hashCode;
}

typedef GoogleToken = ({String token, Duration lifetime});

/// Public identifier of this web app at Google, set when building:
/// `--dart-define=GOOGLE_WEB_CLIENT_ID=…`. Without it Google is not offered.
const _googleClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
const _googleScope = 'https://www.googleapis.com/auth/drive.file';

bool get googleAvailable => _googleClientId.isNotEmpty;

Future<void>? _googleScript;

/// Only loaded once somebody uses it, so nobody else contacts Google.
Future<void> prepareGoogle() {
  if (!googleAvailable) return Future.value();
  return _googleScript ??= _loadGoogle();
}

Future<void> _loadGoogle() async {
  final script = web.HTMLScriptElement()
    ..src = 'https://accounts.google.com/gsi/client'
    ..async = true;
  final loaded = Completer<void>();
  script.onload = ((web.Event _) => loaded.complete()).toJS;
  script.onerror = ((JSAny? _) {
    _googleScript = null;
    script.remove();
    loaded.completeError(
      const RemoteBackupException(
        'Google ist nicht erreichbar. Prüfe deine Internetverbindung und ob ein Werbeblocker die Anmeldung verhindert.',
      ),
    );
  }).toJS;
  web.document.head!.append(script);
  await loaded.future;
}

@JS('google.accounts.oauth2.initTokenClient')
external _TokenClient _initTokenClient(JSObject config);

extension type _TokenClient(JSObject _) implements JSObject {
  external void requestAccessToken();
}

/// Browsers get no permanent permission. The token lasts about an hour, and
/// only a tap may open Google's window for the next one.
Future<GoogleToken> requestGoogleToken({
  required String? account,
  required bool interactive,
  required bool choose,
}) async {
  if (!interactive) throw const RemoteSignInRequired();
  await prepareGoogle();
  final result = Completer<GoogleToken>();
  void fail(RemoteBackupException error) {
    if (!result.isCompleted) result.completeError(error);
  }

  String? text(JSObject object, String key) =>
      object.getProperty<JSAny?>(key.toJS)?.dartify()?.toString();

  final config = JSObject()
    ..setProperty('client_id'.toJS, _googleClientId.toJS)
    ..setProperty('scope'.toJS, _googleScope.toJS)
    ..setProperty('prompt'.toJS, (choose ? 'select_account' : '').toJS)
    ..setProperty(
      'callback'.toJS,
      ((JSObject answer) {
        final token = text(answer, 'access_token');
        final scopes = text(answer, 'scope')?.split(' ') ?? const [];
        if (token == null || !scopes.contains(_googleScope)) {
          return fail(
            const RemoteSignInRequired(
              'Der Zugriff auf Google Drive wurde nicht erlaubt. Melde dich noch einmal an und setze das Häkchen für Google Drive.',
            ),
          );
        }
        final seconds = double.tryParse(text(answer, 'expires_in') ?? '');
        if (result.isCompleted) return;
        result.complete((
          token: token,
          // A little early, so that none expires on its way.
          lifetime: Duration(seconds: (seconds ?? 3600).toInt() - 60),
        ));
      }).toJS,
    )
    ..setProperty(
      'error_callback'.toJS,
      ((JSObject error) => fail(
        text(error, 'type') == 'popup_failed_to_open'
            ? const RemoteSignInRequired(
                'Der Browser hat das Google-Fenster blockiert. Erlaube Pop-ups für diese Seite und versuche es noch einmal.',
              )
            : const RemoteSignInRequired(
                'Die Anmeldung bei Google wurde abgebrochen.',
              ),
      )).toJS,
    );
  if (account != null && !choose) {
    config.setProperty('login_hint'.toJS, account.toJS);
  }
  _initTokenClient(config).requestAccessToken();
  return result.future;
}

Future<void> discardGoogleToken(String token) async {}
