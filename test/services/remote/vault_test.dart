import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/services/remote/remote_backup.dart';
import 'package:dieseldusel/services/remote/snapshot_codec.dart';
import 'package:dieseldusel/services/remote/vault_crypto.dart';
import 'package:dieseldusel/services/remote/webdav_client.dart';
import 'package:flutter_test/flutter_test.dart';

final _failsForUser = throwsA(isA<RemoteBackupException>());

Uint8List _header({
  Object? version = 1,
  int memory = 64,
  int iterations = 2,
  int parallelism = 1,
}) => utf8.encode(
  jsonEncode({
    'format': 'dieseldusel-vault',
    'version': version,
    'vaultId': '00112233445566778899aabbccddeeff',
    'kdf': {
      'name': 'argon2id',
      'memoryKiB': memory,
      'iterations': iterations,
      'parallelism': parallelism,
      'salt': 'AAECAwQFBgcICQoLDA0ODw==',
    },
    'check':
        'RERWAQAAAAAAAAAAAAAAAIVyuSwGv4oWAZfrWI0aqzjdcDYApY4tbQ/47ivXQ9zHbl+q'
        'ZfS9Xg==',
  }),
);

void main() {
  group('vault', () {
    // Values computed with argon2-cffi, hmac and pyca/cryptography. They pin
    // the format: a vault must stay readable by every later version.
    test('matches an independent implementation', () async {
      final key = await VaultKey.open(
        VaultHeader.parse(_header()),
        'Prüfung: Öl 42!',
      );
      expect(
        [
          for (final b in key.masterKey) b.toRadixString(16).padLeft(2, '0'),
        ].join(),
        '2cdac53d7c9777309fed7886739df96f5d147b63dda41a5cb530390b3af9a0c9',
      );
      final name = key.blobName(
        '6187eb884a2243dbed3a648d69e5a1a538be022abc7d72d596fc0b1024fa3dab',
      );
      expect(
        name,
        'ccfe01c67411287312a5c19b04d1c1bc08a1d533e13eb6b3bf25c6d7fc54949f.bin',
      );
      expect(
        await key.unseal(
          VaultPurpose.blob,
          name,
          base64Decode('RERWAQABAgMEBQYHCAkKC+wLWvuoRW3lgmWNEWtGgzY6tYvU'),
        ),
        utf8.encode('foto'),
      );
    });

    test('binds purpose, name and vault and never reuses a nonce', () async {
      const kdf = KdfParameters(memoryKiB: 8, iterations: 1);
      final (:header, :key) = await VaultKey.create('passwort', kdf);
      final sealed = await key.seal(VaultPurpose.blob, 'a.bin', [1, 2, 3]);
      expect(
        sealed,
        isNot(await key.seal(VaultPurpose.blob, 'a.bin', [1, 2, 3])),
      );
      expect(sealed, hasLength(3 + VaultKey.overhead));
      expect(await key.unseal(VaultPurpose.blob, 'a.bin', sealed), [1, 2, 3]);
      final wrong = [
        () => key.unseal(VaultPurpose.blob, 'b.bin', sealed),
        () => key.unseal(VaultPurpose.snapshot, 'a.bin', sealed),
        () => VaultKey(
          'f' * 32,
          key.masterKey,
        ).unseal(VaultPurpose.blob, 'a.bin', sealed),
        () => key.unseal(VaultPurpose.blob, 'a.bin', Uint8List(10)),
        for (final index in [0, 3, 5, 17, sealed.length - 1])
          () => key.unseal(
            VaultPurpose.blob,
            'a.bin',
            Uint8List.fromList(sealed)..[index] ^= 1,
          ),
      ];
      for (final attempt in wrong) {
        await expectLater(attempt, _failsForUser);
      }
      await expectLater(VaultKey.open(header, 'Passwort'), _failsForUser);
    });

    test('refuses excessive or unknown parameters before deriving a key', () {
      for (final bytes in [
        _header(memory: 4 * 1024 * 1024),
        _header(memory: 4),
        _header(iterations: 1000),
        _header(iterations: 0),
        _header(parallelism: 64),
        _header(version: 2),
        _header(version: null),
        utf8.encode('<html>'),
        utf8.encode('[]'),
        Uint8List.fromList([0xff, 0xfe]),
      ]) {
        expect(() => VaultHeader.parse(bytes), _failsForUser);
      }
    });
  });

  group('snapshot', () {
    test('round trip keeps every field, damaged data is refused', () async {
      final log = FuelLog(
        id: 7,
        date: '2025-03-07',
        totalKm: 15000,
        tripKm: 356.5,
        liters: 0,
        costs: 68.3,
        euroPerLiter: 1.613,
        note: ' Öl;\n"',
        createdAt: '2025-03-07 17:00:00',
      );
      final content = SnapshotContent(
        [log],
        {
          7: [(kind: PhotoKind.receipt, size: 3, sha256: 'a' * 64)],
        },
      );
      final decoded = await SnapshotContent.decode(
        content.encode(DateTime.utc(2026)),
      );
      expect(decoded.logs.single.toBackupMap(), log.toBackupMap());
      expect(decoded.photos, content.photos);
      expect(decoded.digest(), content.digest());
      expect(
        SnapshotContent([log.copyWith(note: 'neu')], content.photos).digest(),
        isNot(content.digest()),
      );
      await expectLater(SnapshotContent.decode([1, 2]), _failsForUser);
      await expectLater(
        SnapshotContent.decode(gzip.encode(utf8.encode('{}'))),
        _failsForUser,
      );
    });

    test('names carry a UTC time and reject everything else', () {
      final local = DateTime(2026, 7, 4, 23, 59, 58, 7);
      final name = snapshotName(local);
      expect(name, matches(r'^\d{8}T\d{9}Z-[0-9a-f]{8}\.bin$'));
      expect(snapshotTime(name), local.toUtc());
      expect(snapshotTime(name)!.isUtc, isTrue);
      for (final foreign in [
        '20260231T000000000Z-00000000.bin',
        '20260101T000000000Z-0000000G.bin',
        '../20260101T000000000Z-00000000.bin',
        '20260101T000000000Z-00000000.bin.part',
        'urlaub.jpg',
        '',
      ]) {
        expect(snapshotTime(foreign), isNull);
      }
    });

    test('retention keeps the newest and the last one of each month', () {
      String at(int month, int day) =>
          snapshotName(DateTime.utc(2026, month, day));
      final january = [at(1, 3), at(1, 20), at(1, 31)];
      final february = [at(2, 1), at(2, 28)];
      final march = [for (var day = 1; day <= 25; day++) at(3, day)];
      final all = [...march, ...january, 'notizen.txt', ...february];
      expect(
        expiredSnapshots(all),
        unorderedEquals([
          january[0],
          january[1],
          february[0],
          ...march.take(5),
        ]),
      );
      expect(
        expiredSnapshots(all, current: january[0]),
        isNot(contains(january[0])),
      );
      expect(expiredSnapshots(march.take(20)), isEmpty);
      expect(expiredSnapshots(const []), isEmpty);
    });
  });

  group('address', () {
    test('allows http only inside private networks', () {
      for (final host in [
        'localhost',
        '127.0.0.1',
        '[::1]',
        '10.1.2.3',
        '172.16.0.1',
        '172.31.255.1',
        '192.168.178.20:5005',
        'nas.local',
      ]) {
        final address = WebDavAddress.parse('http://$host/dav');
        expect(address.insecureLocal, isTrue, reason: host);
        expect(address.uri.path, '/dav/');
        expect(WebDavAddress.parse('https://$host/dav').insecureLocal, isFalse);
      }
      for (final host in [
        'example.com',
        '172.15.0.1',
        '172.32.0.1',
        '192.169.0.1',
        '11.0.0.1',
        '8.8.8.8',
        '192.168.1.2.example.com',
        '10.example.com',
        'nas.local.example.com',
        'localhost.example.com',
      ]) {
        expect(
          () => WebDavAddress.parse('http://$host/'),
          _failsForUser,
          reason: host,
        );
      }
    });

    test('rejects embedded credentials, queries and other schemes', () {
      for (final url in [
        '',
        'https://',
        'https://user:geheim@example.com/',
        'https://user@example.com/',
        'https://example.com/?token=1',
        'https://example.com/#x',
        'ftp://example.com/',
        'file:///etc',
      ]) {
        expect(
          () => WebDavAddress.parse(url),
          throwsA(
            isA<RemoteBackupException>().having(
              (e) => e.message,
              'message',
              isNot(contains('geheim')),
            ),
          ),
          reason: url,
        );
      }
      expect(
        WebDavAddress.parse(' cloud.example.com/a%20b ').uri.toString(),
        'https://cloud.example.com/a%20b/',
      );
    });
  });

  test('listings are read regardless of prefix and formatting', () {
    String entry(String p, String href, String props) =>
        '<${p}response xmlns:x="y">\n<${p}href>$href</${p}href>'
        '<${p}propstat><${p}prop>$props</${p}prop></${p}propstat>'
        '</${p}response>';
    for (final p in ['', 'D:', 'd:', 'lp1:']) {
      final files = WebDavClient.parseListing(
        '<${p}multistatus xmlns="DAV:">'
        '${entry(p, '/dav/', '<${p}resourcetype><${p}collection/></${p}resourcetype>')}'
        '${entry(p, 'https://x/dav/a%20b&amp;c.bin', '<${p}getcontentlength>12</${p}getcontentlength>')}'
        '${entry(p, '<![CDATA[/dav/d.bin]]>', '<${p}getcontentlength/>')}'
        '${entry(p, '/dav/%zz', '')}'
        '</${p}multistatus>',
      );
      expect(files.map((file) => file.name), ['a b&c.bin', 'd.bin']);
      expect(files.map((file) => file.size), [12, null]);
    }
    expect(WebDavClient.parseListing('<html>'), isEmpty);
  });
}
