import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/services/database.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/full_backup.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:dieseldusel/services/remote/remote_backup.dart';
import 'package:dieseldusel/services/remote/webdav_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fakes.dart';

const _passphrase = 'Tankdeckel für immer';
const _vaultPath = 'dav files/DieselDusel/vault.json';

FuelLog _log(int km, {String note = 'Geheimnotiz Öl'}) => FuelLog(
  date: '2025-03-07',
  totalKm: km,
  tripKm: 356.5,
  liters: 42.375,
  costs: 68.3,
  euroPerLiter: 1.613,
  consumptionBordcomputer: 7.8,
  note: note,
  createdAt: '2025-03-07 17:00:00',
);

Matcher _failsWith(String text) => throwsA(
  isA<RemoteBackupException>().having((e) => e.message, 'message', text),
);

Matcher _failsContaining(String text) => throwsA(
  isA<RemoteBackupException>().having(
    (e) => e.message,
    'message',
    allOf(
      contains(text),
      // No message may ever reveal credentials or the address.
      isNot(contains(FakeWebDav.password)),
      isNot(contains(_passphrase)),
      isNot(contains('127.0.0.1')),
      isNot(contains('http:')),
    ),
  ),
);

/// Everything that belongs to one phone.
class _Device {
  _Device(this.directory, this.repository);

  final Directory directory;
  final FuelLogRepository repository;
  final secrets = MemorySecretStore();
  final services = <RemoteBackupService>[];

  RemoteBackupService service({
    Duration debounce = const Duration(days: 1),
    DateTime Function() clock = DateTime.now,
  }) {
    final service = RemoteBackupService(
      repository: repository,
      secrets: secrets,
      cacheDirectory: () async => directory,
      kdf: const KdfParameters(memoryKiB: 8, iterations: 1),
      debounce: debounce,
      retryDelay: const Duration(milliseconds: 1),
      clock: clock,
    );
    services.add(service);
    return service;
  }

  Future<void> put(int id, PhotoKind kind, List<int> bytes) async {
    final photo = File('${directory.path}/picked.jpg');
    await photo.writeAsBytes(bytes);
    await repository.imageStorageService.savePhotos(id, [
      ScanPhoto(kind, photo.path),
    ]);
  }

  Future<Map<PhotoKind, List<int>>> photos(int id) async => {
    for (final image in await repository.imageStorageService.getImages(id))
      image.kind: await File(image.path).readAsBytes(),
  };

  /// Leftover clear-text files of a restore.
  Iterable<String> get scratch => directory
      .listSync()
      .map((entity) => entity.path)
      .where((path) => path.contains('dieseldusel_remote_'));
}

Future<void> _until(bool Function() condition) async {
  final limit = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(limit)) fail('Zustand nicht erreicht');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory root;
  late FakeWebDav server;
  late _Device phone;
  final devices = <_Device>[];

  /// Preferences are global to the process, so a new device starts with
  /// empty ones. Services keep the instance they were loaded with.
  Future<_Device> device(String name) async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory('${root.path}/$name').create();
    final device = _Device(
      directory,
      FuelLogRepository(
        databaseService: DatabaseService.forDirectory(directory),
        imageStorageService: ImageStorageService.forDirectory(directory),
      ),
    );
    devices.add(device);
    return device;
  }

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('dieseldusel_vault_test_');
    server = await FakeWebDav.start();
    phone = await device('phone');
  });

  tearDown(() async {
    for (final device in devices) {
      for (final service in device.services) {
        service.dispose();
      }
      await device.repository.databaseService.close();
    }
    devices.clear();
    await server.close();
    await root.delete(recursive: true);
  });

  Future<RemoteBackupService> connected(
    _Device device, {
    Duration debounce = const Duration(days: 1),
    DateTime Function() clock = DateTime.now,
  }) async {
    final service = device.service(debounce: debounce, clock: clock);
    await service.load();
    await service.connect(server.target, passphrase: _passphrase);
    return service;
  }

  test('restores everything on a new device from address, login and '
      'passphrase alone', () async {
    final first = await phone.repository.insertLog(_log(15000));
    final second = await phone.repository.insertLog(
      _log(15600, note: ' "Zeile"\n;ß€'),
    );
    await phone.repository.importLogs([
      _log(100).copyWith(liters: 0, costs: 0, euroPerLiter: 0),
    ]);
    final large = Uint8List.fromList(
      List.generate(300 * 1024 + 7, (i) => i * 31 % 251),
    );
    await phone.put(first, PhotoKind.dashboard, large);
    await phone.put(first, PhotoKind.receipt, [1, 2, 3]);
    await phone.put(second, PhotoKind.legacy, [4, 5]);
    await phone.put(999, PhotoKind.legacy, [9, 9]);

    final service = await connected(phone);
    final progress = <double>[];
    service.addListener(() {
      if (service.state.progress case final value?) progress.add(value);
    });
    await service.backupNow();
    expect(service.state.phase, RemotePhase.idle);
    expect(service.state.host, '127.0.0.1');
    expect(service.state.user, FakeWebDav.user);
    expect(service.state.insecureLocal, isTrue);
    expect(service.state.lastSuccess, isNotNull);
    expect(progress, orderedEquals([...progress]..sort()));
    expect(progress.last, inInclusiveRange(0.9, 1));
    expect(server.names('blobs'), hasLength(3));
    expect(server.names('snapshots'), hasLength(1));

    final tablet = await device('tablet');
    final other = await connected(tablet);
    expect(other.state.phase, RemotePhase.idle);
    final snapshot = (await other.snapshots()).single;
    expect(snapshot.createdAt.isUtc, isTrue);
    expect(
      DateTime.now().difference(snapshot.createdAt).inMinutes.abs(),
      lessThan(2),
    );
    final restore = FullBackup(tablet.repository);
    late File used;
    final steps = <double>[];
    final plan = await other.withSnapshotZip(snapshot, (zip) async {
      used = zip;
      expect((await restore.preview(zip)).newImageCount, 3);
      return restore.restore(zip);
    }, onProgress: steps.add);
    expect(plan.entries.newCount, 3);
    expect(plan.newImageCount, 3);
    expect(steps.last, 1);
    expect(await used.exists(), isFalse);
    expect(tablet.scratch, isEmpty);

    final before = await phone.repository.getAllLogs();
    final after = await tablet.repository.getAllLogs();
    Map<String, dynamic> fields(FuelLog log) => log.toBackupMap()..remove('id');
    expect(after.map(fields), before.map(fields));
    for (final (index, log) in before.indexed) {
      expect(
        await tablet.photos(after[index].id!),
        await phone.photos(log.id!),
      );
    }

    // The same photos are recognised and never uploaded a second time.
    final uploads = server.uploads('blobs').length;
    other.logbookChanged();
    await other.backupNow();
    expect(server.uploads('blobs'), hasLength(uploads));
  });

  test('uploads each photo once and unchanged content not at all', () async {
    final id = await phone.repository.insertLog(_log(1000));
    final twin = await phone.repository.insertLog(_log(2000));
    await phone.put(id, PhotoKind.receipt, [1, 2, 3]);
    await phone.put(twin, PhotoKind.receipt, [1, 2, 3]);
    final service = await connected(phone);
    await service.backupNow();
    expect(server.uploads('blobs'), hasLength(1));
    expect(server.uploads('snapshots'), hasLength(1));

    final success = service.state.lastSuccess!;
    await service.backupNow();
    expect(server.uploads('snapshots'), hasLength(1));
    expect(service.state.lastSuccess!.isBefore(success), isFalse);

    await phone.put(id, PhotoKind.dashboard, [7]);
    service.logbookChanged();
    expect(service.state.phase, RemotePhase.pending);
    await service.backupNow();
    expect(server.uploads('blobs'), hasLength(2));
    expect(server.uploads('snapshots'), hasLength(2));
    expect(server.names('blobs').where((n) => n.contains('part')), isEmpty);

    // Damage on the server is repaired instead of trusted.
    final blob = server.files.keys.firstWhere((p) => p.contains('/blobs/'));
    server.files[blob] = server.files[blob]!.sublist(0, 5);
    server.files.removeWhere((path, _) => path.contains('/snapshots/'));
    await service.backupNow();
    expect(server.files[blob]!.length, greaterThan(5));
    expect(server.names('snapshots'), hasLength(1));
  });

  test('the server never sees clear text or secrets', () async {
    final id = await phone.repository.insertLog(_log(123456));
    await phone.put(id, PhotoKind.legacy, utf8.encode('FOTO-INHALT-FOTO'));
    final service = await connected(phone);
    await service.backupNow();
    expect(server.files, hasLength(3));
    final forbidden = [
      'Geheimnotiz',
      '2025-03-07',
      '123456',
      'FOTO-INHALT',
      'legacy',
      _passphrase,
      FakeWebDav.password,
      base64Encode(utf8.encode(_passphrase)),
    ];
    for (final MapEntry(key: path, value: bytes) in server.files.entries) {
      final text = latin1.decode(bytes);
      for (final word in forbidden) {
        expect(text, isNot(contains(word)), reason: path);
        expect(path, isNot(contains(word)));
      }
    }
    // The passphrase is not kept on the device; preferences hold no secret.
    expect(phone.secrets.values.values.join(), isNot(contains(_passphrase)));
    final prefs = await SharedPreferences.getInstance();
    final stored = [for (final key in prefs.getKeys()) '${prefs.get(key)}'];
    expect(stored.join('\n'), isNot(contains(FakeWebDav.password)));
    expect(stored.join('\n'), isNot(contains(_passphrase)));
  });

  test(
    'a wrong passphrase changes nothing and never replaces the vault',
    () async {
      await phone.repository.insertLog(_log(1000));
      final service = await connected(phone);
      await service.backupNow();
      final vault = server.files[_vaultPath]!;
      final tablet = (await device('tablet')).service();
      await expectLater(
        tablet.connect(server.target, passphrase: 'falsches Passwort'),
        _failsContaining('Backup-Passwort passt nicht'),
      );
      expect(tablet.state.phase, RemotePhase.off);
      expect(tablet.state.isConfigured, isFalse);
      expect(server.files[_vaultPath], same(vault));

      // The working connection of the first phone survives a failed attempt.
      await expectLater(
        service.connect(server.target, passphrase: 'falsches Passwort'),
        throwsA(isA<RemoteBackupException>()),
      );
      expect(service.state.isConfigured, isTrue);
      await service.backupNow();
    },
  );

  test('opens the vault of a device that was faster', () async {
    final tablet = await device('tablet');
    late Uint8List winner;
    var raced = false;
    server.onRequest = (request) async {
      if (raced || request.method != 'PUT') return;
      raced = true;
      final other = await connected(tablet);
      expect(other.state.isConfigured, isTrue);
      winner = server.files[_vaultPath]!;
    };
    final service = phone.service();
    await service.connect(server.target, passphrase: _passphrase);
    expect(raced, isTrue);
    expect(server.files[_vaultPath], same(winner));
    await phone.repository.insertLog(_log(1));
    await service.backupNow();
    // Both devices share one key.
    final snapshot = (await tablet.services.single.snapshots()).single;
    await tablet.services.single.withSnapshotZip(snapshot, (_) async {});
  });

  test('rejects manipulated and swapped files', () async {
    final id = await phone.repository.insertLog(_log(1000));
    await phone.put(id, PhotoKind.receipt, [1, 2, 3]);
    await phone.put(id, PhotoKind.dashboard, [4, 5, 6]);
    final service = await connected(phone);
    await service.backupNow();
    final snapshot = (await service.snapshots()).single;
    final original = Map.of(server.files);
    final [a, b] = server.files.keys
        .where((path) => path.contains('/blobs/'))
        .toList();
    final manifest = server.files.keys.firstWhere(
      (path) => path.contains('/snapshots/'),
    );

    Future<void> rejected(String text, void Function() damage) async {
      server.files
        ..clear()
        ..addAll(original);
      damage();
      await expectLater(
        service.withSnapshotZip(snapshot, (_) async => fail('nicht prüfbar')),
        _failsContaining(text),
      );
      expect(phone.scratch, isEmpty);
    }

    Uint8List flipped(String path) =>
        Uint8List.fromList(original[path]!)..[20] ^= 1;
    await rejected('beschädigt', () => server.files[a] = flipped(a));
    await rejected('beschädigt', () {
      server.files[a] = original[b]!;
      server.files[b] = original[a]!;
    });
    await rejected('beschädigt', () {
      server.files[manifest] = flipped(manifest);
    });
    await rejected('unerwartet groß', () => server.files[a] = Uint8List(1000));
    await rejected('fehlt', () => server.files.remove(a));
    await rejected('nicht mehr vorhanden', () => server.files.remove(manifest));

    // Presenting an old snapshot under a new name is noticed as well.
    server.files.addAll(original);
    final renamed = manifest.replaceFirst(RegExp(r'\d{8}T'), '20990101T');
    server.files[renamed] = original[manifest]!;
    final newest = (await service.snapshots()).first;
    expect(newest.createdAt.year, 2099);
    await expectLater(
      service.withSnapshotZip(newest, (_) async {}),
      _failsContaining('beschädigt'),
    );
  });

  test('passes on errors of the caller and still cleans up', () async {
    await phone.repository.insertLog(_log(1000));
    final service = await connected(phone);
    await service.backupNow();
    final snapshot = (await service.snapshots()).single;
    await expectLater(
      service.withSnapshotZip(snapshot, (_) => throw StateError('eigener')),
      throwsStateError,
    );
    expect(phone.scratch, isEmpty);
  });

  test('never follows a redirect with credentials', () async {
    final trap = await FakeWebDav.start();
    addTearDown(trap.close);
    server.redirect = Uri.parse(trap.url);
    final service = phone.service();
    await expectLater(
      service.probe(server.target),
      _failsContaining('leitet auf eine andere Adresse um'),
    );
    await expectLater(
      service.connect(server.target, passphrase: _passphrase),
      _failsContaining('leitet auf eine andere Adresse um'),
    );
    expect(trap.requests, isEmpty);

    server.redirect = null;
    await phone.repository.insertLog(_log(1000));
    await service.connect(server.target, passphrase: _passphrase);
    server.redirect = Uri.parse(trap.url);
    await expectLater(service.backupNow(), _failsContaining('leitet'));
    expect(trap.requests, isEmpty);
  });

  test('checks a connection without leaving anything behind', () async {
    final service = phone.service();
    var probe = await service.probe(server.target);
    expect(probe.hasVault, isFalse);
    expect(probe.snapshotCount, 0);
    expect(probe.insecureLocal, isTrue);
    expect(server.files, isEmpty);
    expect(server.collections, hasLength(2));
    expect(phone.secrets.values, isEmpty);

    await phone.repository.insertLog(_log(1000));
    await service.connect(server.target, passphrase: _passphrase);
    await service.backupNow();
    server.prefix = 'lp1:';
    server.files['dav files/DieselDusel/snapshots/urlaub.jpg'] = Uint8List(1);
    probe = await service.probe(server.target);
    expect(probe.hasVault, isTrue);
    expect(probe.snapshotCount, 1);

    await expectLater(
      service.probe(
        RemoteTarget(url: server.url, user: 'x', password: 'falsch'),
      ),
      _failsContaining('Anmeldung ist fehlgeschlagen'),
    );
    await expectLater(
      service.probe(
        RemoteTarget(
          url: '${server.url}/fehlt',
          user: FakeWebDav.user,
          password: FakeWebDav.password,
        ),
      ),
      _failsContaining('nicht gefunden'),
    );
    server.readOnly = true;
    await expectLater(
      service.probe(server.target),
      _failsContaining('verweigert'),
    );
    final count = server.requests.length;
    await expectLater(
      service.probe(
        const RemoteTarget(url: 'http://example.com', user: 'a', password: 'b'),
      ),
      _failsContaining('nur im eigenen Netzwerk'),
    );
    expect(server.requests, hasLength(count));
  });

  test('an outage keeps changes marked until a later start', () async {
    await phone.repository.insertLog(_log(1000));
    final service = await connected(phone);
    await service.backupNow();
    await phone.repository.insertLog(_log(2000));
    service.logbookChanged();
    server.outage = 503;
    final before = server.requests.length;
    await expectLater(service.backupNow(), _failsContaining('503'));
    expect(server.requests, hasLength(before + 3), reason: 'limited retries');
    expect(service.state.phase, RemotePhase.failed);
    expect(service.state.error, contains('503'));
    expect(service.state.lastSuccess, isNotNull);
    service.dispose();
    phone.services.clear();

    server.outage = null;
    final restarted = phone.service(debounce: Duration.zero);
    await restarted.load();
    expect(restarted.state.phase, RemotePhase.pending);
    await _until(() => restarted.state.phase == RemotePhase.idle);
    expect(server.names('snapshots'), hasLength(2));
    restarted.dispose();
    phone.services.clear();

    // Everything is stored: the next start has nothing to do.
    final requests = server.requests.length;
    final again = phone.service(debounce: Duration.zero);
    await again.load();
    expect(again.state.phase, RemotePhase.idle);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.requests, hasLength(requests));
  });

  test('an unreachable server is reported in plain words', () async {
    await phone.repository.insertLog(_log(1000));
    final service = await connected(phone);
    final target = server.target;
    await server.close();
    await expectLater(
      service.backupNow(),
      _failsContaining('nicht erreichbar'),
    );
    await expectLater(service.probe(target), _failsContaining('nicht erreich'));
    expect(service.state.phase, RemotePhase.failed);
  });

  test('gives up on a silent server', () async {
    final silence = Completer<void>();
    server.onRequest = (_) => silence.future;
    final client = WebDavClient(
      address: WebDavAddress.parse(server.url),
      user: FakeWebDav.user,
      password: FakeWebDav.password,
      timeout: const Duration(milliseconds: 40),
      retryDelay: Duration.zero,
    );
    addTearDown(client.close);
    await expectLater(client.exists(''), _failsContaining('nicht rechtzeitig'));
    expect(server.requests, hasLength(3));
    silence.complete();
  });

  test('backs up changes automatically and combines quick ones', () async {
    await phone.repository.insertLog(_log(1000));
    final service = await connected(
      phone,
      debounce: const Duration(milliseconds: 60),
    );
    // The first backup of a new vault starts on its own.
    await _until(() => service.state.phase == RemotePhase.idle);
    expect(server.names('snapshots'), hasLength(1));
    for (var km = 2000; km < 2005; km++) {
      await phone.repository.insertLog(_log(km));
      service.logbookChanged();
    }
    await _until(() => service.state.phase == RemotePhase.idle);
    expect(server.names('snapshots'), hasLength(2));

    await service.setAuto(false);
    expect(service.state.auto, isFalse);
    await phone.repository.insertLog(_log(3000));
    service.logbookChanged();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(service.state.phase, RemotePhase.pending);
    expect(server.names('snapshots'), hasLength(2));
    await service.setAuto(true);
    await _until(() => service.state.phase == RemotePhase.idle);
    expect(server.names('snapshots'), hasLength(3));
  });

  test('changes during a backup follow directly, never in parallel', () async {
    final id = await phone.repository.insertLog(_log(1000));
    await phone.put(id, PhotoKind.receipt, [1]);
    final service = await connected(phone);
    var active = 0;
    var changed = false;
    server.onRequest = (request) async {
      expect(++active, 1);
      if (!changed && request.path.contains('/snapshots/')) {
        changed = true;
        await phone.repository.insertLog(_log(2000));
        service.logbookChanged();
        service.backupNow().ignore();
      }
      await Future<void>.delayed(const Duration(milliseconds: 2));
      active--;
    };
    await Future.wait([service.backupNow(), service.backupNow()]);
    expect(changed, isTrue);
    expect(service.state.phase, RemotePhase.idle);
    expect(server.names('snapshots'), hasLength(2));
    final newest = (await service.snapshots()).first;
    final tablet = await device('tablet');
    final plan = await service.withSnapshotZip(
      newest,
      FullBackup(tablet.repository).preview,
    );
    expect(plan.entries.newCount, 2);
  });

  test('a photo deleted during a backup does not break it', () async {
    final id = await phone.repository.insertLog(_log(1000));
    await phone.repository.insertLog(_log(2000));
    await phone.put(id, PhotoKind.receipt, [1]);
    final service = await connected(phone);
    var deleted = false;
    server.onRequest = (request) async {
      if (deleted || request.path != 'dav files/DieselDusel/blobs/') return;
      deleted = true;
      await phone.repository.deleteLog(id);
      service.logbookChanged();
    };
    await service.backupNow();
    expect(service.state.phase, RemotePhase.idle);
    expect(server.names('blobs'), isEmpty);
    expect(server.names('snapshots'), hasLength(1));
  });

  test('an empty logbook never replaces good backups', () async {
    await phone.repository.insertLog(_log(1000));
    final service = await connected(
      phone,
      debounce: const Duration(milliseconds: 5),
    );
    await _until(() => service.state.phase == RemotePhase.idle);
    await phone.repository.clearAll();
    service.logbookChanged();
    await _until(() => service.state.phase == RemotePhase.idle);
    await expectLater(
      service.backupNow(),
      _failsContaining('Dein Fahrtenbuch ist leer'),
    );
    expect(service.state.phase, RemotePhase.idle);
    expect(server.names('snapshots'), hasLength(1));
  });

  test('prunes own old snapshots only, keeps blobs', () async {
    var now = DateTime.utc(2026, 1, 1);
    final id = await phone.repository.insertLog(_log(1));
    await phone.put(id, PhotoKind.receipt, [1]);
    final service = await connected(phone, clock: () => now);
    const foreign = 'dav files/DieselDusel/snapshots/notizen.txt';
    server.files[foreign] = Uint8List(1);
    final abandoned =
        'dav files/DieselDusel/snapshots/20250101T000000000Z-00000000'
        '.bin.00000000.part';
    server.files[abandoned] = Uint8List(1);
    server.modified[abandoned] = DateTime.utc(2025);
    for (var day = 0; day < 25; day++) {
      now = DateTime.utc(2026, 1, 20 + day);
      await phone.repository.insertLog(_log(100 + day));
      if (day == 3) await phone.repository.deleteLog(id);
      service.logbookChanged();
      await service.backupNow();
    }
    final kept = await service.snapshots();
    // 13 in February, then 7 in January, which include its last day.
    expect(kept, hasLength(20));
    expect(kept.first.createdAt, now);
    expect(server.files, contains(foreign));
    expect(server.files, isNot(contains(abandoned)));
    expect(server.names('blobs'), hasLength(1));

    // A device clock that is far behind must not discard its own backup.
    now = DateTime.utc(2026, 1, 2);
    await phone.repository.insertLog(_log(5000));
    service.logbookChanged();
    await service.backupNow();
    expect((await service.snapshots()).last.createdAt, now);
  });

  test('works without MOVE and detects incomplete uploads', () async {
    server.supportsMove = false;
    final id = await phone.repository.insertLog(_log(1000));
    await phone.put(id, PhotoKind.receipt, [1, 2, 3]);
    await phone.put(id, PhotoKind.dashboard, [4, 5, 6]);
    final service = await connected(phone);
    await service.backupNow();
    expect(server.names('blobs'), hasLength(2));
    expect(server.files.keys.where((path) => path.contains('.part')), isEmpty);
    // The missing feature is remembered: only the first upload used a part.
    expect(server.uploads('blobs'), hasLength(3));
    await service.withSnapshotZip(
      (await service.snapshots()).single,
      (_) async {},
    );

    for (final supportsMove in [true, false]) {
      server
        ..supportsMove = supportsMove
        ..truncates = true;
      await phone.repository.insertLog(_log(supportsMove ? 2000 : 3000));
      service.logbookChanged();
      await expectLater(
        service.backupNow(),
        _failsContaining('nicht vollständig'),
      );
      expect(server.names('snapshots'), hasLength(1));
    }
  });

  test('stops when the vault on the server is missing or replaced', () async {
    await phone.repository.insertLog(_log(1000));
    final service = await connected(phone);
    await service.backupNow();
    final vault = server.files.remove(_vaultPath)!;
    await expectLater(service.backupNow(), _failsContaining('nicht mehr'));
    // Without its vault file, old snapshots would become unreadable litter.
    await expectLater(
      service.connect(server.target, passphrase: _passphrase),
      _failsContaining('vault.json fehlt'),
    );
    server.files[_vaultPath] = Uint8List.fromList([...vault, 10]);
    await expectLater(service.backupNow(), _failsContaining('ersetzt'));
    server.files[_vaultPath] = vault;
    await service.backupNow();
  });

  test('requires a passphrase of reasonable length for a new vault', () async {
    final service = phone.service();
    await expectLater(
      service.connect(server.target, passphrase: 'kurz'),
      _failsContaining('mindestens 8 Zeichen'),
    );
    expect(server.files, isEmpty);
  });

  test('disconnecting stops a backup and removes only local data', () async {
    final id = await phone.repository.insertLog(_log(1000));
    await phone.put(id, PhotoKind.receipt, [1, 2, 3]);
    final service = await connected(phone);
    await service.backupNow();
    final remote = Map.of(server.files);
    final entered = Completer<void>();
    final release = Completer<void>();
    server.onRequest = (_) async {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    };
    final backup = expectLater(
      service.backupNow(),
      _failsWith('Der Vorgang wurde abgebrochen.'),
    );
    await entered.future;
    await service.disconnect();
    await backup;
    release.complete();
    expect(service.state.phase, RemotePhase.off);
    expect(service.state.host, isNull);
    expect(phone.secrets.values, isEmpty);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    expect(server.files, remote);
    service.logbookChanged();
    await expectLater(
      service.backupNow(),
      _failsContaining('kein Backup-Ziel'),
    );

    server.onRequest = null;
    await service.connect(server.target, passphrase: _passphrase);
    expect(await service.snapshots(), hasLength(1));
  });

  test('reports lost credentials and keeps the known account', () async {
    await phone.repository.insertLog(_log(1000));
    await connected(phone);
    phone.secrets.values.clear();
    final service = phone.service();
    await service.load();
    expect(service.state.phase, RemotePhase.off);
    expect(service.state.error, contains('neu'));
    expect(service.state.user, FakeWebDav.user);
  });
}
