import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'google_access.dart';
import 'remote_models.dart';
import 'remote_store.dart';
import 'vault_crypto.dart' show randomHex;

typedef _DriveFile = ({String id, String name, int? size, DateTime? modified});
typedef _Answer = ({int status, Uint8List body, Map<String, String> headers});

/// Backups in a folder of the user's own Google Drive. With the scope
/// "drive.file" the app only ever sees files it has created itself.
///
/// Drive knows files by id and allows several with the same name. The oldest
/// one counts on every device, so two phones that start at the same moment
/// still agree. Uploads only appear once they are complete.
class DriveStore implements RemoteStore {
  DriveStore({
    required this.access,
    this.account,
    http.Client Function() client = http.Client.new,
    this.retryDelay = const Duration(milliseconds: 600),
    this.timeout = const Duration(seconds: 30),
  }) : _client = client();

  final GoogleAccess access;
  final String? account;
  final Duration retryDelay;
  final Duration timeout;
  final http.Client _client;
  final _closing = Completer<void>();

  /// Folder ids and listings seen since the last [refresh], by path.
  final _folders = <String, String>{};
  final _listings = <String, List<_DriveFile>>{};

  /// Files this store has just written. A listing can lag behind.
  final _written = <String, List<_DriveFile>>{};

  static const _folderType = 'application/vnd.google-apps.folder';
  static const _attempts = 3;
  static const _maxListingBytes = 32 * 1024 * 1024;

  /// Google's limit for uploads in a single request.
  static const _maxSimpleUpload = 5 * 1000 * 1000;

  @override
  String get label => 'Google Drive';
  @override
  bool get insecureLocal => false;

  @override
  void refresh() {
    _folders.clear();
    _listings.clear();
    _written.clear();
  }

  @override
  void close() {
    if (_closing.isCompleted) return;
    _closing.complete();
    _client.close();
  }

  /// Address of the signed-in account.
  Future<String> email() async {
    final answer = await _api('GET', 'about', {'fields': 'user(emailAddress)'});
    final user = _json(answer)['user'];
    final email = user is Map ? user['emailAddress'] : null;
    if (email is! String || email.isEmpty) throw _unexpected;
    return email;
  }

  @override
  Future<bool> exists(String path) async {
    if (path.isEmpty) {
      await email();
      return true;
    }
    if (path.endsWith('/')) return await _folder(path) != null;
    return (await _find(path)).isNotEmpty;
  }

  @override
  Future<List<RemoteFile>?> list(String collection) async {
    final files = await _load(collection);
    if (files == null) return null;
    final names = <String>{};
    return [
      for (final file in files)
        if (names.add(file.name))
          (name: file.name, size: file.size, modified: file.modified),
    ];
  }

  @override
  Future<void> ensureCollection(String collection) =>
      _folder(collection, create: true);

  @override
  Future<Uint8List?> read(String path, {required int limit}) async {
    final file = (await _find(path)).firstOrNull;
    if (file == null) return null;
    final answer = await _api(
      'GET',
      'files/${file.id}',
      {'alt': 'media'},
      limit: limit,
      allowed: const {404},
    );
    return answer.status == 404 ? null : answer.body;
  }

  @override
  Future<void> delete(String path) async {
    for (final file in await _find(path)) {
      await _delete(file.id);
    }
    final (parent, name) = _split(path);
    _listings[parent]?.removeWhere((file) => file.name == name);
    _written[parent]?.removeWhere((file) => file.name == name);
  }

  Future<void> _delete(String id) =>
      _api('DELETE', 'files/$id', const {}, allowed: const {404});

  @override
  Future<bool> create(String path, List<int> bytes) async {
    final (parent, name) = _split(path);
    await _load(parent);
    if ((await _find(path)).isNotEmpty) return false;
    final file = await _store(path, bytes);
    await _load(parent);
    if ((await _find(path)).first.id == file.id) return true;
    // Another device was faster. Its file counts.
    await _delete(file.id);
    _listings[parent]?.removeWhere((other) => other.id == file.id);
    _written[parent]?.removeWhere((other) => other.id == file.id);
    assert(name.isNotEmpty);
    return false;
  }

  @override
  Future<void> upload(
    String path,
    List<int> bytes, {
    required String partId,
    bool replace = false,
  }) async {
    final old = replace ? [...await _find(path)] : const <_DriveFile>[];
    await _store(path, bytes);
    final (parent, _) = _split(path);
    for (final file in old) {
      await _delete(file.id);
      _listings[parent]?.removeWhere((other) => other.id == file.id);
      _written[parent]?.removeWhere((other) => other.id == file.id);
    }
  }

  Future<_DriveFile> _store(String path, List<int> bytes) async {
    final (parent, name) = _split(path);
    final folder = await _folder(parent, create: true);
    final description = utf8.encode(
      jsonEncode({
        'name': name,
        'mimeType': 'application/octet-stream',
        if (parent.isNotEmpty) 'parents': [folder],
      }),
    );
    const fields = 'id,name,size,modifiedTime,createdTime';
    final _Answer answer;
    if (bytes.length <= _maxSimpleUpload) {
      final boundary = 'dieseldusel${randomHex(16)}';
      final body = BytesBuilder(copy: false)
        ..add(
          utf8.encode(
            '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n',
          ),
        )
        ..add(description)
        ..add(
          utf8.encode(
            '\r\n--$boundary\r\nContent-Type: application/octet-stream\r\n\r\n',
          ),
        )
        ..add(bytes)
        ..add(utf8.encode('\r\n--$boundary--'));
      answer = await _send(
        'POST',
        _uri('/upload/drive/v3/files', {
          'uploadType': 'multipart',
          'fields': fields,
        }),
        headers: {'Content-Type': 'multipart/related; boundary=$boundary'},
        body: body.takeBytes(),
      );
    } else {
      final session = await _send(
        'POST',
        _uri('/upload/drive/v3/files', {
          'uploadType': 'resumable',
          'fields': fields,
        }),
        headers: {
          'Content-Type': 'application/json; charset=UTF-8',
          'X-Upload-Content-Type': 'application/octet-stream',
          'X-Upload-Content-Length': '${bytes.length}',
        },
        body: description,
      );
      final target = Uri.tryParse(session.headers['location'] ?? '');
      // The token goes along, so the address must be Google's.
      if (target == null ||
          !target.isScheme('https') ||
          target.host != 'www.googleapis.com') {
        throw _unexpected;
      }
      answer = await _send(
        'PUT',
        target,
        headers: {'Content-Type': 'application/octet-stream'},
        body: bytes,
      );
    }
    final file = _parse(_json(answer));
    if (file == null || file.size != bytes.length) {
      throw const RemoteBackupException(
        'Eine Datei ist in Google Drive nicht vollständig angekommen.',
      );
    }
    (_written[parent] ??= []).add(file);
    _listings[parent]?.add(file);
    return file;
  }

  Future<List<_DriveFile>> _find(String path) async {
    final (parent, name) = _split(path);
    final files = _listings[parent] ?? await _load(parent) ?? const [];
    return [
      for (final file in files)
        if (file.name == name) file,
    ];
  }

  Future<List<_DriveFile>?> _load(String collection) async {
    final folder = await _folder(collection);
    if (folder == null) return null;
    final files = await _query("'$folder' in parents and trashed = false");
    for (final file in _written[collection] ?? const <_DriveFile>[]) {
      if (!files.any((other) => other.id == file.id)) files.add(file);
    }
    return _listings[collection] = files;
  }

  /// The backup folder is recognised by a hidden mark, so the user may rename
  /// or move it. A folder in the bin does not count.
  Future<String?> _folder(String path, {bool create = false}) async {
    if (path.isEmpty) return 'root';
    if (_folders[path] case final id?) return id;
    final (parentPath, name) = _split(path.substring(0, path.length - 1));
    final parent = await _folder(parentPath, create: create);
    if (parent == null) return null;
    final isTop = parentPath.isEmpty;
    final query =
        '${isTop ? "appProperties has { key='dieseldusel' and value='backup' }" : "name = '$name' and '$parent' in parents"}'
        " and mimeType = '$_folderType' and trashed = false";
    var id = (await _query(query)).firstOrNull?.id;
    if (id == null && create) {
      final answer = await _api(
        'POST',
        'files',
        {'fields': 'id,name'},
        body: utf8.encode(
          jsonEncode({
            'name': name,
            'mimeType': _folderType,
            if (isTop)
              'appProperties': {'dieseldusel': 'backup'}
            else
              'parents': [parent],
          }),
        ),
      );
      final own = _parse(_json(answer));
      if (own == null) throw _unexpected;
      id = (await _query(query)).firstOrNull?.id ?? own.id;
      if (id != own.id) await _delete(own.id);
    }
    if (id != null) _folders[path] = id;
    return id;
  }

  /// Oldest first; the id decides between files of the same moment.
  Future<List<_DriveFile>> _query(String query) async {
    final found = <({DateTime created, _DriveFile file})>[];
    String? page;
    do {
      final data = _json(
        await _api('GET', 'files', {
          'q': query,
          'spaces': 'drive',
          'pageSize': '1000',
          'fields':
              'nextPageToken,files(id,name,size,modifiedTime,createdTime)',
          'pageToken': ?page,
        }, limit: _maxListingBytes),
      );
      final files = data['files'];
      if (files is! List) throw _unexpected;
      for (final entry in files) {
        final file = _parse(entry);
        if (file == null) throw _unexpected;
        found.add((
          created:
              DateTime.tryParse('${(entry as Map)['createdTime']}') ??
              DateTime(9999),
          file: file,
        ));
      }
      page = data['nextPageToken'] as String?;
    } while (page != null);
    found.sort((a, b) {
      final order = a.created.compareTo(b.created);
      return order != 0 ? order : a.file.id.compareTo(b.file.id);
    });
    return [for (final entry in found) entry.file];
  }

  static final _idPattern = RegExp(r'^[A-Za-z0-9_-]+$');

  static _DriveFile? _parse(Object? data) {
    if (data is! Map) return null;
    final id = data['id'];
    final name = data['name'];
    if (id is! String || !_idPattern.hasMatch(id) || name is! String) {
      return null;
    }
    return (
      id: id,
      name: name,
      size: int.tryParse('${data['size']}'),
      modified: DateTime.tryParse('${data['modifiedTime']}'),
    );
  }

  static (String parent, String name) _split(String path) {
    final slash = path.lastIndexOf('/') + 1;
    return (path.substring(0, slash), path.substring(slash));
  }

  static const _unexpected = RemoteBackupException(
    'Google Drive antwortet unerwartet. Bitte versuche es später noch einmal.',
  );

  static Map<String, dynamic> _json(_Answer answer) {
    try {
      final data = jsonDecode(utf8.decode(answer.body));
      if (data is Map<String, dynamic>) return data;
    } on FormatException {
      // Reported below.
    }
    throw _unexpected;
  }

  static Uri _uri(String path, Map<String, String> query) =>
      Uri.https('www.googleapis.com', path, query.isEmpty ? null : query);

  Future<_Answer> _api(
    String method,
    String path,
    Map<String, String> query, {
    List<int>? body,
    int limit = 256 * 1024,
    Set<int> allowed = const {},
  }) => _send(
    method,
    _uri('/drive/v3/$path', query),
    headers: {
      if (body != null) 'Content-Type': 'application/json; charset=UTF-8',
    },
    body: body,
    limit: limit,
    allowed: allowed,
  );

  /// Returns successful answers and those in [allowed]. Everything else ends
  /// as a message for the user.
  Future<_Answer> _send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    List<int>? body,
    int limit = 256 * 1024,
    Set<int> allowed = const {},
  }) async {
    var renewed = false;
    for (var attempt = 1; ; attempt++) {
      if (_closing.isCompleted) throw const RemoteBackupCancelled();
      final token = await access.token(account: account);
      try {
        final answer = await _sendOnce(
          method,
          uri,
          {...headers, 'Authorization': 'Bearer $token'},
          body,
          limit,
        );
        final status = answer.status;
        if (status >= 200 && status < 300 || allowed.contains(status)) {
          return answer;
        }
        if (status == 401) {
          await access.forget(token);
          if (renewed) throw const RemoteSignInRequired();
          renewed = true;
          continue;
        }
        final reason = _reason(answer);
        final busy =
            status >= 500 ||
            status == 429 ||
            reason == 'rateLimitExceeded' ||
            reason == 'userRateLimitExceeded';
        if (!busy || attempt >= _attempts) throw _failure(status, reason);
      } on _NoConnection {
        if (attempt >= _attempts) rethrow;
      }
      await Future<void>.delayed(retryDelay * (1 << (attempt - 1)));
    }
  }

  Future<_Answer> _sendOnce(
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int>? body,
    int limit,
  ) async {
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(
            method,
            uri,
            abortTrigger: Future.any([_closing.future, abort.future]),
          )
          ..followRedirects = false
          ..headers.addAll(headers);
    if (body != null) request.bodyBytes = body;
    try {
      // Allow slow mobile connections of at least 16 KiB/s.
      final response = await _client
          .send(request)
          .timeout(timeout + Duration(seconds: (body?.length ?? 0) ~/ 16384));
      final data = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(timeout)) {
        if (data.length + chunk.length > limit) {
          if (response.statusCode >= 400) break;
          throw const RemoteBackupException(
            'Eine Datei in Google Drive ist unerwartet groß.',
          );
        }
        data.add(chunk);
      }
      return (
        status: response.statusCode,
        body: data.takeBytes(),
        headers: response.headers,
      );
    } on RemoteBackupException {
      if (!abort.isCompleted) abort.complete();
      rethrow;
    } on TimeoutException {
      if (!abort.isCompleted) abort.complete();
      throw const _NoConnection();
    } on Exception {
      // Never pass on the original text: it can contain the address.
      if (_closing.isCompleted) throw const RemoteBackupCancelled();
      throw const _NoConnection();
    }
  }

  static String? _reason(_Answer answer) {
    try {
      final data = jsonDecode(utf8.decode(answer.body));
      if (data case {
        'error': {'errors': [{'reason': final String reason}, ...]},
      }) {
        return reason;
      }
    } on FormatException {
      // Not from Drive itself, the status has to do.
    }
    return null;
  }

  static RemoteBackupException _failure(int status, String? reason) => switch ((
    status,
    reason,
  )) {
    (403, 'storageQuotaExceeded') => const RemoteBackupException(
      'Dein Google-Speicher ist voll. Schaffe Platz und versuche es noch einmal.',
    ),
    (403, 'accessNotConfigured') => const RemoteBackupException(
      'Google Drive ist für DieselDusel noch nicht freigeschaltet.',
    ),
    (403, 'insufficientPermissions') => const RemoteSignInRequired(
      'Der Zugriff auf Google Drive wurde nicht erlaubt. Melde dich noch einmal an und setze das Häkchen für Google Drive.',
    ),
    (403, 'rateLimitExceeded' || 'userRateLimitExceeded') ||
    (429, _) => const RemoteBackupException(
      'Google Drive nimmt gerade keine weiteren Anfragen an. Bitte versuche es später.',
    ),
    _ => RemoteBackupException('Google Drive meldet einen Fehler ($status).'),
  };
}

class _NoConnection extends RemoteBackupException {
  const _NoConnection()
    : super(
        'Google Drive ist nicht erreichbar. Bitte prüfe deine Internetverbindung.',
      );
}
