import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartArgon2id;

import '../../platform/platform.dart';
import 'remote_models.dart';

/// Purpose of an encrypted file. Bound into the authentication tag so the
/// server cannot present one kind of file as another.
enum VaultPurpose { check, blob, snapshot }

/// Argon2id cost. Stored in clear text because it is needed to unlock the
/// vault with nothing but the passphrase.
class KdfParameters {
  const KdfParameters({
    this.memoryKiB = 19456,
    this.iterations = 2,
    this.parallelism = 1,
  });

  final int memoryKiB;
  final int iterations;
  final int parallelism;

  /// The file comes from a server we do not trust: refuse values that would
  /// exhaust the memory of a phone or keep it busy for minutes.
  bool get isAcceptable =>
      parallelism >= 1 &&
      parallelism <= 4 &&
      iterations >= 1 &&
      iterations <= 10 &&
      memoryKiB >= 8 * parallelism &&
      memoryKiB <= 128 * 1024;
}

/// Clear-text metadata of one vault (vault.json). It holds no secret, but a
/// vault can never be opened again without it.
class VaultHeader {
  const VaultHeader._({
    required this.vaultId,
    required this.kdf,
    required this.salt,
    required this.check,
  });

  static const maxBytes = 16 * 1024;
  static const _format = 'dieseldusel-vault';
  static final _vaultIdPattern = RegExp(r'^[0-9a-f]{32}$');
  static const _damaged = RemoteBackupException(
    'Die Tresor-Datei auf dem Server ist beschädigt. '
    'Sie wurde nicht verändert.',
  );

  final String vaultId;
  final KdfParameters kdf;
  final Uint8List salt;
  final Uint8List check;

  factory VaultHeader.parse(List<int> bytes) {
    final Object? data;
    try {
      data = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw _damaged;
    }
    if (data is! Map || data['format'] != _format) throw _damaged;
    if (data['version'] != 1) {
      throw const RemoteBackupException(
        'Dieser Tresor stammt von einer neueren App-Version. '
        'Bitte aktualisiere DieselDusel.',
      );
    }
    final kdf = data['kdf'];
    if (kdf is! Map || kdf['name'] != 'argon2id') throw _damaged;
    try {
      final parameters = KdfParameters(
        memoryKiB: kdf['memoryKiB'] as int,
        iterations: kdf['iterations'] as int,
        parallelism: kdf['parallelism'] as int,
      );
      final header = VaultHeader._(
        vaultId: data['vaultId'] as String,
        kdf: parameters,
        salt: base64Decode(kdf['salt'] as String),
        check: base64Decode(data['check'] as String),
      );
      if (!parameters.isAcceptable ||
          !_vaultIdPattern.hasMatch(header.vaultId) ||
          header.salt.length < 16 ||
          header.salt.length > 64) {
        throw _damaged;
      }
      return header;
    } on FormatException {
      throw _damaged;
    } on TypeError {
      throw _damaged;
    }
  }

  Uint8List encode() => utf8.encode(
    jsonEncode({
      'format': _format,
      'version': 1,
      'vaultId': vaultId,
      'kdf': {
        'name': 'argon2id',
        'memoryKiB': kdf.memoryKiB,
        'iterations': kdf.iterations,
        'parallelism': kdf.parallelism,
        'salt': base64Encode(salt),
      },
      'check': base64Encode(check),
    }),
  );
}

/// The unlocked vault. Subkeys are separated by purpose with HKDF-SHA256, so
/// file names never reveal anything about the encryption key.
class VaultKey {
  VaultKey(this.vaultId, this.masterKey)
    : _encryptionKey = _hkdf(masterKey, vaultId, 'dieseldusel/v1/encryption'),
      _nameKey = _hkdf(masterKey, vaultId, 'dieseldusel/v1/names');

  final String vaultId;
  final Uint8List masterKey;
  final Uint8List _encryptionKey;
  final Uint8List _nameKey;

  static const _checkText = 'dieseldusel-vault-check';

  /// Header: magic "DDV", format version, 96 bit random nonce. The 128 bit
  /// authentication tag follows the cipher text.
  static const _magic = [0x44, 0x44, 0x56, 1];
  static const overhead = 4 + 12 + 16;

  /// Creates a new vault protected by [passphrase].
  static Future<({VaultHeader header, VaultKey key})> create(
    String passphrase,
    KdfParameters kdf,
  ) {
    assert(kdf.isAcceptable);
    return inBackground(() async {
      final vaultId = randomHex(16);
      final salt = randomBytes(16);
      final key = VaultKey(vaultId, await _derive(passphrase, salt, kdf));
      final header = VaultHeader._(
        vaultId: vaultId,
        kdf: kdf,
        salt: salt,
        check: await key.seal(VaultPurpose.check, 'vault.json', _check),
      );
      return (header: header, key: key);
    });
  }

  /// Opens an existing vault or reports a wrong passphrase.
  static Future<VaultKey> open(VaultHeader header, String passphrase) =>
      inBackground(() async {
        final key = VaultKey(
          header.vaultId,
          await _derive(passphrase, header.salt, header.kdf),
        );
        try {
          await key.unseal(VaultPurpose.check, 'vault.json', header.check);
        } on RemoteBackupException {
          throw const RemoteBackupException(
            'Das Backup-Passwort passt nicht zu dem vorhandenen Tresor.',
          );
        }
        return key;
      });

  static List<int> get _check => utf8.encode(_checkText);

  /// Deterministic name: the same photo is recognised without telling the
  /// server the hash of its content.
  String blobName(String sha256Hex) {
    final digest = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      digest[i] = int.parse(sha256Hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return '${hash.Hmac(hash.sha256, _nameKey).convert(digest)}.bin';
  }

  /// The browser's own implementation on the web, otherwise pure Dart.
  static final _cipher = AesGcm.with256bits();

  Future<Uint8List> seal(
    VaultPurpose purpose,
    String name,
    List<int> clearText,
  ) async {
    final nonce = randomBytes(12);
    final box = await _cipher.encrypt(
      clearText,
      secretKey: SecretKeyData(_encryptionKey),
      nonce: nonce,
      aad: _aad(purpose, name),
    );
    return Uint8List(clearText.length + overhead)
      ..setAll(0, _magic)
      ..setAll(4, nonce)
      ..setAll(16, box.cipherText)
      ..setAll(16 + clearText.length, box.mac.bytes);
  }

  Future<Uint8List> unseal(
    VaultPurpose purpose,
    String name,
    Uint8List sealed,
  ) async {
    const damaged = RemoteBackupException(
      'Eine Datei der Sicherung ist beschädigt oder wurde verändert.',
    );
    if (sealed.length < overhead) throw damaged;
    for (var i = 0; i < 3; i++) {
      if (sealed[i] != _magic[i]) throw damaged;
    }
    if (sealed[3] != _magic[3]) {
      throw const RemoteBackupException(
        'Diese Sicherung stammt von einer neueren App-Version. '
        'Bitte aktualisiere DieselDusel.',
      );
    }
    final end = sealed.length - 16;
    try {
      final clear = await _cipher.decrypt(
        SecretBox(
          Uint8List.sublistView(sealed, 16, end),
          nonce: Uint8List.sublistView(sealed, 4, 16),
          mac: Mac(Uint8List.sublistView(sealed, end)),
        ),
        secretKey: SecretKeyData(_encryptionKey),
        aad: _aad(purpose, name),
      );
      return clear is Uint8List ? clear : Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw damaged;
    }
  }

  List<int> _aad(VaultPurpose purpose, String name) =>
      utf8.encode('dieseldusel-vault/v1/${purpose.name}/$name/$vaultId');

  static Future<Uint8List> _derive(
    String passphrase,
    List<int> salt,
    KdfParameters kdf,
  ) async {
    final key = await DartArgon2id(
      memory: kdf.memoryKiB,
      iterations: kdf.iterations,
      parallelism: kdf.parallelism,
      hashLength: 32,
      // Already running outside the interface isolate.
      maxIsolates: 0,
    ).deriveKey(secretKey: SecretKey(utf8.encode(passphrase)), nonce: salt);
    return Uint8List.fromList(await key.extractBytes());
  }

  /// RFC 5869 for a single 32 byte block, salted with the vault ID.
  static Uint8List _hkdf(List<int> master, String vaultId, String info) {
    final prk = hash.Hmac(
      hash.sha256,
      utf8.encode(vaultId),
    ).convert(master).bytes;
    return Uint8List.fromList(
      hash.Hmac(hash.sha256, prk).convert([...utf8.encode(info), 1]).bytes,
    );
  }
}

final _random = Random.secure();

Uint8List randomBytes(int length) => Uint8List.fromList(
  List.generate(length, (_) => _random.nextInt(256), growable: false),
);

String randomHex(int bytes) => [
  for (final byte in randomBytes(bytes)) byte.toRadixString(16).padLeft(2, '0'),
].join();
