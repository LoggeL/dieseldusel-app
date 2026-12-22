import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/services/database.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/full_backup.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:dieseldusel/services/remote/google_drive.dart';
import 'package:dieseldusel/services/remote/remote_backup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fakes.dart';

class _File {
  _File(this.id, this.name, this.parent, this.created, {this.type, this.mark});
  final String id;
  final String name;
  final String parent;
  final DateTime created;
  final String? type;
  final String? mark;
  Uint8List bytes = Uint8List(0);
  bool trashed = false;
}

/// The part of the Drive API the app uses, including names that occur twice.
class _Drive {
  final files = <String, _File>{};
  final requests = <String>[];
  final valid = {'token-0'};
  var _count = 0;

  /// Answers given before the request is processed, once each.
  final failures = <(int, String)>[];

  /// Runs right after a file or folder was created.
  void Function(_File file)? onCreate;

  /// Creations the listings do not show yet.
  bool lagging = false;
  final _hidden = <String>{};

  _File add(
    String name,
    String parent, {
    String? type,
    String? mark,
    DateTime? created,
  }) {
    final file = _File(
      'id_${_count++}',
      name,
      parent,
      created ?? DateTime.utc(2026).add(Duration(seconds: _count)),
      type: type,
      mark: mark,
    );
    return files[file.id] = file;
  }

  Iterable<_File> named(String name) =>
      files.values.where((file) => file.name == name && !file.trashed);

  http.Client client() => MockClient((request) async {
    requests.add('${request.method} ${request.url.path}');
    expect(request.url.isScheme('https'), isTrue);
    expect(request.url.host, 'www.googleapis.com');
    if (failures.isNotEmpty) {
      final (status, reason) = failures.removeAt(0);
      return _error(status, reason);
    }
    final token = request.headers['Authorization']!.substring(7);
    if (!valid.contains(token)) return _error(401, 'authError');
    final query = request.url.queryParameters;
    final path = request.url.path;
    if (path == '/drive/v3/about') {
      return _json({
        'user': {'emailAddress': 'anna@example.com'},
      });
    }
    if (path == '/upload/drive/v3/files') {
      if (request.method == 'PUT') {
        final file = files[query['upload_id']]!..bytes = request.bodyBytes;
        return _json(_describe(file));
      }
      if (query['uploadType'] == 'resumable') {
        final file = _create(jsonDecode(request.body) as Map);
        return http.Response(
          '',
          200,
          headers: {
            'location':
                'https://www.googleapis.com/upload/drive/v3/files?upload_id=${file.id}',
          },
        );
      }
      final body = request.bodyBytes;
      final text = latin1.decode(body);
      final boundary =
          '--${request.headers['content-type']!.split('boundary=').last}';
      final parts = text.split(boundary);
      expect(parts, hasLength(4));
      String content(String part) =>
          part.substring(part.indexOf('\r\n\r\n') + 4, part.length - 2);
      final file = _create(
        jsonDecode(utf8.decode(latin1.encode(content(parts[1])))) as Map,
      )..bytes = latin1.encode(content(parts[2]));
      onCreate?.call(file);
      return _json(_describe(file));
    }
    if (path == '/drive/v3/files' && request.method == 'POST') {
      final file = _create(jsonDecode(request.body) as Map);
      onCreate?.call(file);
      return _json(_describe(file));
    }
    if (path == '/drive/v3/files') {
      final found = _search(query['q']!);
      // Small pages, so that following them is always tested.
      final start = int.parse(query['pageToken'] ?? '0');
      return _json({
        if (start + 2 < found.length) 'nextPageToken': '${start + 2}',
        'files': [for (final f in found.skip(start).take(2)) _describe(f)],
      });
    }
    final id = path.split('/').last;
    final file = files[id];
    if (file == null) return _error(404, 'notFound');
    if (request.method == 'DELETE') {
      files.remove(id);
      return http.Response('', 204);
    }
    return http.Response.bytes(file.bytes, 200);
  });

  _File _create(Map data) {
    final file = add(
      data['name'] as String,
      (data['parents'] as List?)?.single as String? ?? 'root',
      type: data['mimeType'] as String?,
      mark: (data['appProperties'] as Map?)?['dieseldusel'] as String?,
    );
    if (lagging) _hidden.add(file.id);
    return file;
  }

  bool _gone(String id) {
    final file = files[id];
    return file != null && (file.trashed || _gone(file.parent));
  }

  List<_File> _search(String q) {
    expect(q, contains('trashed = false'));
    final parent = RegExp(r"'([^']+)' in parents").firstMatch(q)?[1];
    final name = RegExp(r"name = '([^']+)'").firstMatch(q)?[1];
    return [
      for (final file in files.values)
        if (!_gone(file.id) &&
            !_hidden.contains(file.id) &&
            (parent == null || file.parent == parent) &&
            (name == null || file.name == name) &&
            (!q.contains('appProperties') || file.mark == 'backup') &&
            (!q.contains('mimeType =') || file.type!.endsWith('.folder')))
          file,
    ].reversed.toList();
  }

  static Map<String, Object?> _describe(_File file) => {
    'id': file.id,
    'name': file.name,
    if (!file.type!.endsWith('.folder')) 'size': '${file.bytes.length}',
    'createdTime': file.created.toIso8601String(),
    'modifiedTime': file.created.toIso8601String(),
  };

  static http.Response _json(Object data) => http.Response.bytes(
    utf8.encode(jsonEncode(data)),
    200,
    headers: {'content-type': 'application/json'},
  );

  static http.Response _error(int status, String reason) => http.Response(
    jsonEncode({
      'error': {
        'code': status,
        'errors': [
          {'reason': reason},
        ],
      },
    }),
    status,
  );
}

class _Google implements GoogleAccess {
  _Google(this.drive);

  final _Drive drive;
  final calls = <String>[];
  String? current;

  /// The permission has ended; only the user can renew it.
  bool expired = false;

  @override
  bool get isAvailable => true;
  @override
  void prepare() {}

  @override
  Future<String> token({
    String? account,
    bool interactive = false,
    bool choose = false,
  }) async {
    if (interactive || choose) {
      calls.add(choose ? 'choose' : 'sign in $account');
      expired = false;
    }
    if (expired) throw const RemoteSignInRequired();
    return current ??= drive.valid.last;
  }

  @override
  Future<void> forget(String token) async {
    calls.add('forget');
    current = null;
  }
}

FuelLog _log(int km) => FuelLog(
  date: '2026-03-07',
  totalKm: km,
  tripKm: 500,
  liters: 40,
  costs: 70,
  euroPerLiter: 1.75,
  note: 'Geheimnotiz Öl',
);

Matcher _failsContaining(String text) => throwsA(
  isA<RemoteBackupException>().having(
    (e) => e.message,
    'message',
    contains(text),
  ),
);

void main() {
  late Directory root;
  late _Drive drive;
  final services = <RemoteBackupService>[];

  Future<({RemoteBackupService remote, FuelLogRepository logs, _Google google})>
  device(String name) async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory('${root.path}/$name').create();
    final logs = FuelLogRepository(
      databaseService: DatabaseService.forDirectory(directory),
      imageStorageService: ImageStorageService.forDirectory(directory),
    );
    final google = _Google(drive);
    final remote = RemoteBackupService(
      repository: logs,
      secrets: MemorySecretStore(),
      google: google,
      driveClient: drive.client,
      cacheDirectory: () async => directory,
      kdf: const KdfParameters(memoryKiB: 8, iterations: 1),
      debounce: const Duration(milliseconds: 1),
      retryDelay: const Duration(milliseconds: 1),
    );
    services.add(remote);
    return (remote: remote, logs: logs, google: google);
  }

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('dieseldusel_drive_test_');
    drive = _Drive();
  });
  tearDown(() async {
    for (final service in services) {
      service.dispose();
    }
    services.clear();
    await root.delete(recursive: true);
  });

  DriveStore store() => DriveStore(
    access: _Google(drive),
    client: drive.client,
    retryDelay: const Duration(milliseconds: 1),
  );

  test('signing in is enough to back up and restore on a new phone', () async {
    final old = await device('old');
    final id = await old.logs.insertLog(_log(1000));
    final photo = File('${root.path}/p.jpg')
      ..writeAsBytesSync(List.generate(5200000, (i) => i % 251));
    await old.logs.imageStorageService.savePhotos(id, [
      ScanPhoto(PhotoKind.receipt, photo.path),
    ]);

    final target = await old.remote.chooseGoogle();
    expect(target.user, 'anna@example.com');
    final probe = await old.remote.probe(target);
    expect(probe.hasVault, isFalse);
    expect(drive.files, isEmpty, reason: 'the check cleans up');
    await old.remote.connect(target, passphrase: null);
    await old.remote.backupNow();
    expect(old.remote.state.phase, RemotePhase.idle);
    expect(old.remote.state.host, 'Google Drive');
    expect(old.remote.state.hasPassphrase, isFalse);
    for (final file in drive.files.values) {
      expect(latin1.decode(file.bytes), isNot(contains('Geheimnotiz')));
    }

    // The user tidies up in Drive. The folder is still recognised.
    final top = drive.files.values.singleWhere((f) => f.mark == 'backup');
    drive.files[top.id] = _File(
      top.id,
      'Auto',
      'anderswo',
      top.created,
      type: top.type,
      mark: top.mark,
    );

    final fresh = await device('new');
    final again = await fresh.remote.probe(await fresh.remote.chooseGoogle());
    expect(again.hasVault, isTrue);
    expect(again.needsPassphrase, isFalse);
    await fresh.remote.connect(target, passphrase: null);
    final snapshot = (await fresh.remote.snapshots()).single;
    await fresh.remote.withSnapshotZip(
      snapshot,
      (zip) => FullBackup(fresh.logs).restore(zip),
    );
    final log = (await fresh.logs.getAllLogs()).single;
    expect(log.note, 'Geheimnotiz Öl');
    final image = (await fresh.logs.imageStorageService.getImages(
      log.id!,
    )).single;
    expect(await File(image.path).readAsBytes(), await photo.readAsBytes());
  });

  test('an own password is never stored in Google Drive', () async {
    final phone = await device('phone');
    await phone.logs.insertLog(_log(1000));
    final target = await phone.remote.chooseGoogle();
    // A first attempt without a password was interrupted.
    final early = store();
    await early.ensureCollection('DieselDusel/');
    await early.create('DieselDusel/unlock.json', const [1]);
    await phone.remote.connect(target, passphrase: 'vier gute alte Wörter');
    await phone.remote.backupNow();
    expect(drive.named('unlock.json'), isEmpty);
    expect(phone.remote.state.hasPassphrase, isTrue);

    final other = await device('other');
    expect((await other.remote.probe(target)).needsPassphrase, isTrue);
    await expectLater(
      other.remote.connect(target, passphrase: null),
      _failsContaining('mit einem Passwort geschützt'),
    );
    await expectLater(
      other.remote.connect(target, passphrase: 'etwas ganz anderes'),
      _failsContaining('passt nicht'),
    );
    await other.remote.connect(target, passphrase: 'vier gute alte Wörter');
    expect(await other.remote.snapshots(), hasLength(1));
  });

  test('a server never gets by without a password', () async {
    final server = await FakeWebDav.start();
    addTearDown(server.close);
    final phone = await device('phone');
    await expectLater(
      phone.remote.connect(server.target, passphrase: null),
      _failsContaining('Passwort'),
    );
    expect(server.names(''), isEmpty);
  });

  test('two phones that start at the same moment share one vault', () async {
    final a = await device('a');
    final b = await device('b');
    const target = RemoteTarget.google('anna@example.com');
    await a.logs.insertLog(_log(1000));
    await b.logs.insertLog(_log(2000));
    await Future.wait([
      a.remote.connect(target, passphrase: null),
      b.remote.connect(target, passphrase: null),
    ]);
    await a.remote.backupNow();
    await b.remote.backupNow();
    expect(drive.named('vault.json'), hasLength(1));
    expect(drive.named('unlock.json'), hasLength(1));
    expect(drive.named('DieselDusel'), hasLength(1));
    expect(drive.named('snapshots'), hasLength(1));
    final c = await device('c');
    await c.remote.connect(target, passphrase: null);
    for (final snapshot in await c.remote.snapshots()) {
      await c.remote.withSnapshotZip(
        snapshot,
        (zip) => FullBackup(c.logs).restore(zip),
      );
    }
    expect(await c.logs.getAllLogs(), hasLength(2));
  });

  test('expired permission waits for the user and then continues', () async {
    final phone = await device('phone');
    await phone.logs.insertLog(_log(1000));
    await phone.remote.connect(
      await phone.remote.chooseGoogle(),
      passphrase: null,
    );
    await phone.remote.backupNow();

    phone.google
      ..expired = true
      ..current = null;
    await phone.logs.insertLog(_log(2000));
    phone.google.calls.clear();
    phone.remote.logbookChanged();
    while (phone.remote.state.phase != RemotePhase.failed) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(phone.remote.state.needsSignIn, isTrue);
    expect(phone.google.calls, isEmpty, reason: 'nothing pops up by itself');
    await expectLater(
      phone.remote.snapshots(),
      throwsA(isA<RemoteSignInRequired>()),
    );
    await phone.remote.signIn();
    expect(phone.google.calls, ['sign in anna@example.com']);
    while (phone.remote.state.phase != RemotePhase.idle) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await phone.remote.snapshots(), hasLength(2));
  });

  test('a folder in the bin is noticed instead of filled', () async {
    final phone = await device('phone');
    await phone.logs.insertLog(_log(1000));
    await phone.remote.connect(
      await phone.remote.chooseGoogle(),
      passphrase: null,
    );
    await phone.remote.backupNow();
    drive.named('DieselDusel').single.trashed = true;
    await phone.logs.insertLog(_log(2000));
    final before = drive.files.length;
    await expectLater(
      phone.remote.backupNow(),
      _failsContaining('nicht mehr gefunden'),
    );
    expect(drive.files, hasLength(before));
  });

  test('a refused token is renewed once', () async {
    final access = _Google(drive);
    final client = DriveStore(access: access, client: drive.client);
    expect(await client.email(), 'anna@example.com');
    drive.valid
      ..clear()
      ..add('token-1');
    expect(await client.email(), 'anna@example.com');
    expect(access.calls, ['forget']);
    drive.valid.clear();
    access.current = 'token-1';
    drive.valid.add('x');
    drive.failures.addAll([(401, 'authError'), (401, 'authError')]);
    await expectLater(client.email(), throwsA(isA<RemoteSignInRequired>()));
  });

  test('busy answers are retried, others explained', () async {
    drive.failures.addAll([(403, 'userRateLimitExceeded'), (503, 'x')]);
    expect(await store().email(), 'anna@example.com');
    for (final (status, reason, text) in [
      (403, 'storageQuotaExceeded', 'Speicher ist voll'),
      (403, 'accessNotConfigured', 'noch nicht freigeschaltet'),
      (403, 'insufficientPermissions', 'Häkchen'),
      (400, 'invalid', '(400)'),
    ]) {
      drive.failures.add((status, reason));
      await expectLater(store().email(), _failsContaining(text));
      expect(drive.failures, isEmpty);
    }
  });

  test('fresh files count although the listing lags behind', () async {
    final client = store();
    drive.lagging = true;
    await client.ensureCollection('DieselDusel/');
    expect(await client.create('DieselDusel/a.bin', const [1, 2]), isTrue);
    expect(await client.read('DieselDusel/a.bin', limit: 9), [1, 2]);
    expect((await client.list('DieselDusel/'))!.single.size, 2);
    await client.delete('DieselDusel/a.bin');
    expect(await client.list('DieselDusel/'), isEmpty);
    expect(drive.named('a.bin'), isEmpty);
  });

  test(
    'the oldest file of a name wins, replacing removes all others',
    () async {
      final client = store();
      await client.ensureCollection('DieselDusel/');
      drive.onCreate = (file) {
        drive.onCreate = null;
        drive
            .add(
              file.name,
              file.parent,
              type: file.type,
              created: DateTime.utc(2025),
            )
            .bytes = Uint8List.fromList([
          9,
        ]);
      };
      expect(await client.create('DieselDusel/a.bin', const [1]), isFalse);
      expect(drive.named('a.bin').single.bytes, [9]);
      await client.upload(
        'DieselDusel/a.bin',
        const [7, 7],
        partId: 'x',
        replace: true,
      );
      expect(drive.named('a.bin').single.bytes, [7, 7]);
      await expectLater(
        client.read('DieselDusel/a.bin', limit: 1),
        _failsContaining('unerwartet groß'),
      );
      client.close();
      await expectLater(client.email(), throwsA(isA<RemoteBackupException>()));
    },
  );
}
