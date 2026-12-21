import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dieseldusel/services/remote/remote_backup.dart';

class MemorySecretStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

typedef DavRequest = ({String method, String path, String? authorization});

/// A small but real WebDAV server on the loopback interface.
class FakeWebDav {
  FakeWebDav._(this._server) {
    _server.listen(_handle);
  }

  static const user = 'günter';
  static const password = 'pässwort-geheim';

  static Future<FakeWebDav> start() async =>
      FakeWebDav._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// Paths relative to the server root, without a leading slash.
  final files = <String, Uint8List>{};
  final modified = <String, DateTime>{};
  final collections = <String>{'', 'dav files/'};
  final requests = <DavRequest>[];

  bool supportsMove = true;
  bool readOnly = false;

  /// Answers every request with this status.
  int? outage;
  Uri? redirect;

  /// Cuts uploads short although the server reports success.
  bool truncates = false;

  /// XML namespace prefix of listings, including the colon.
  String prefix = 'd:';

  /// Runs before each request is processed.
  Future<void> Function(DavRequest request)? onRequest;

  String get url => 'http://127.0.0.1:${_server.port}/dav%20files';

  RemoteTarget get target =>
      RemoteTarget(url: url, user: user, password: password);

  Iterable<String> names(String collection) => files.keys
      .where((path) => path.startsWith('dav files/DieselDusel/$collection/'))
      .map((path) => path.split('/').last);

  Iterable<DavRequest> uploads(String collection) => requests.where(
    (request) =>
        request.method == 'PUT' &&
        request.path.contains('DieselDusel/$collection/'),
  );

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.pathSegments.join('/');
    final entry = (
      method: request.method,
      path: path,
      authorization: request.headers.value('authorization'),
    );
    requests.add(entry);
    final body = await request.fold(
      BytesBuilder(),
      (builder, chunk) => builder..add(chunk),
    );
    await onRequest?.call(entry);
    final response = request.response;
    try {
      final answer = <int>[];
      response.statusCode = _process(request, path, body.takeBytes(), answer);
      response.add(answer);
      await response.close();
    } on Exception {
      // The client may have gone away on purpose.
    }
  }

  int _process(
    HttpRequest request,
    String path,
    Uint8List body,
    List<int> answer,
  ) {
    final response = request.response;
    if (outage case final status?) return status;
    if (redirect case final target?) {
      response.headers.set('location', '$target/$path');
      return 302;
    }
    final expected = base64Encode(utf8.encode('$user:$password'));
    if (request.headers.value('authorization') != 'Basic $expected') return 401;

    final createOnly = request.headers.value('if-none-match') == '*';
    switch (request.method) {
      case 'PROPFIND':
        final isCollection = path.isEmpty || path.endsWith('/');
        if (isCollection ? !collections.contains(path) : files[path] == null) {
          return 404;
        }
        final members = [
          path,
          if (isCollection && request.headers.value('depth') == '1')
            for (final other in [...collections, ...files.keys])
              if (other != path &&
                  other.startsWith(path) &&
                  !other.substring(path.length, other.length - 1).contains('/'))
                other,
        ];
        response.headers.contentType = ContentType('application', 'xml');
        answer.addAll(utf8.encode(_listing(members)));
        return 207;
      case 'GET':
        final file = files[path];
        if (file == null) return 404;
        answer.addAll(file);
        return 200;
      case _ when readOnly:
        return 403;
      case 'MKCOL':
        return collections.add(path) ? 201 : 405;
      case 'PUT':
        final parent = path.substring(0, path.lastIndexOf('/') + 1);
        if (!collections.contains(parent)) return 409;
        if (createOnly && files.containsKey(path)) return 412;
        files[path] = truncates ? body.sublist(0, body.length ~/ 2) : body;
        modified[path] = DateTime.now().toUtc();
        return 201;
      case 'DELETE':
        return files.remove(path) == null ? 404 : 204;
      case 'MOVE' when supportsMove:
        final target = Uri.parse(
          request.headers.value('destination')!,
        ).pathSegments.join('/');
        if (!files.containsKey(path)) return 404;
        if (request.headers.value('overwrite') == 'F' &&
            files.containsKey(target)) {
          return 412;
        }
        files[target] = files.remove(path)!;
        modified[target] = modified.remove(path)!;
        return 201;
      default:
        return 405;
    }
  }

  String _listing(List<String> paths) {
    final p = prefix;
    final xml = StringBuffer('<?xml version="1.0"?>\n<${p}multistatus>');
    for (final path in paths) {
      final href = '/${path.split('/').map(Uri.encodeComponent).join('/')}';
      final file = files[path];
      xml.write('<${p}response>\n <${p}href>$href</${p}href><${p}propstat>');
      xml.write(
        file == null
            ? '<${p}prop><${p}resourcetype><${p}collection/>'
                  '</${p}resourcetype></${p}prop>'
            : '<${p}prop><${p}resourcetype/>'
                  '<${p}getcontentlength>${file.length}</${p}getcontentlength>'
                  '<${p}getlastmodified>'
                  '${HttpDate.format(modified[path] ?? DateTime.utc(2026))}'
                  '</${p}getlastmodified></${p}prop>',
      );
      xml.write('</${p}propstat></${p}response>');
    }
    return '$xml</${p}multistatus>';
  }
}
