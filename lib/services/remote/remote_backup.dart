import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/scan_photo.dart';
import '../../platform/platform.dart';
import '../fuel_log_repository.dart';
import '../full_backup.dart';
import 'photo_index.dart';
import 'remote_models.dart';
import 'secret_store.dart';
import 'snapshot_codec.dart';
import 'vault_crypto.dart';
import 'webdav_client.dart';

export 'remote_models.dart';
export 'secret_store.dart';
export 'vault_crypto.dart' show KdfParameters;

/// Automatic, incremental and end-to-end encrypted backups on a WebDAV
/// server chosen by the user.
///
/// Layout below `<address>/DieselDusel/`:
///  * `vault.json`   clear-text KDF parameters, written exactly once
///  * `blobs/`       one encrypted file per distinct photo
///  * `snapshots/`   one encrypted manifest per changed logbook
///
/// A snapshot is written only after all of its blobs are in place. Snapshots
/// are pruned (see [expiredSnapshots]); blobs never are, because a different
/// snapshot or another device may still refer to them.
class RemoteBackupService extends ChangeNotifier {
  RemoteBackupService({
    required this.repository,
    SecretStore secrets = const DeviceSecretStore(),
    HttpClient Function() httpClient = HttpClient.new,
    Future<Directory> Function() cacheDirectory = getTemporaryDirectory,
    KdfParameters kdf = const KdfParameters(),
    Duration debounce = const Duration(seconds: 4),
    Duration retryDelay = const Duration(milliseconds: 600),
    DateTime Function() clock = DateTime.now,
  }) : _secrets = secrets,
       _httpClient = httpClient,
       _cacheDirectory = cacheDirectory,
       _kdf = kdf,
       _debounce = debounce,
       _retryDelay = retryDelay,
       _clock = clock;

  /// Required for new vaults. The passphrase is the only protection of the
  /// data on a foreign server.
  static const minPassphraseLength = 8;

  final FuelLogRepository repository;
  final SecretStore _secrets;
  final HttpClient Function() _httpClient;
  final Future<Directory> Function() _cacheDirectory;
  final KdfParameters _kdf;
  final Duration _debounce;
  final Duration _retryDelay;
  final DateTime Function() _clock;

  static const _root = 'DieselDusel/';
  static const _vault = '${_root}vault.json';
  static const _blobs = '${_root}blobs/';
  static const _snapshots = '${_root}snapshots/';
  static const _maxSnapshotBytes = 32 * 1024 * 1024;

  static const _secretKey = 'remote_backup_secret';
  static const _urlKey = 'remote_backup_url';
  static const _userKey = 'remote_backup_user';
  static const _autoKey = 'remote_backup_auto';
  static const _successKey = 'remote_backup_last_success';
  static const _digestKey = 'remote_backup_digest';
  static const _snapshotKey = 'remote_backup_snapshot';
  static const _dirtyKey = 'remote_backup_dirty';

  RemoteBackupState _state = const RemoteBackupState(
    phase: RemotePhase.loading,
  );
  RemoteBackupState get state => _state;

  late SharedPreferences _prefs;
  Future<void>? _loading;
  Future<void> _setup = Future.value();
  _Session? _session;
  bool _disposed = false;

  bool _auto = true;
  bool _dirty = false;

  /// Counts local changes, to notice those made during a running backup.
  int _revision = 0;
  Timer? _timer;
  Future<void>? _running;
  bool _again = false;
  bool _manual = false;

  /// Reads the stored connection and catches up on missed changes. Never
  /// throws; problems are part of [state]. Repeated calls are harmless.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _auto = _prefs.getBool(_autoKey) ?? true;
      final url = _prefs.getString(_urlKey);
      final user = _prefs.getString(_userKey);
      if (url == null || user == null) return _show(RemotePhase.off);
      final address = WebDavAddress.parse(url);
      final session = await _restoreSession(address, user);
      if (_disposed) return session?.client.close();
      if (session == null) {
        return _emit(
          RemoteBackupState(
            phase: RemotePhase.off,
            host: address.uri.host,
            user: user,
            auto: _auto,
            error:
                'Die gespeicherten Zugangsdaten sind auf diesem Gerät nicht '
                'mehr lesbar. Bitte verbinde das Backup neu.',
          ),
        );
      }
      _session = session;
      // A change can already have been reported while loading.
      _setDirty(_dirty || (_prefs.getBool(_dirtyKey) ?? false));
      _show(_restingPhase);
      if (_dirty) _schedule();
    } catch (_) {
      _emit(
        const RemoteBackupState(
          phase: RemotePhase.off,
          error:
              'Die Einstellungen für das Remote-Backup konnten nicht '
              'geladen werden.',
        ),
      );
    }
  }

  Future<_Session?> _restoreSession(WebDavAddress address, String user) async {
    try {
      final secret = await _secrets.read(_secretKey);
      if (secret == null) return null;
      final data = jsonDecode(secret) as Map<String, dynamic>;
      return _Session(
        client: _client(address, user, data['password'] as String),
        key: VaultKey(
          data['vaultId'] as String,
          base64Decode(data['masterKey'] as String),
        ),
        vaultDigest: data['vaultDigest'] as String,
        user: user,
      );
    } catch (_) {
      // For example a key store that was reset by the system.
      return null;
    }
  }

  WebDavClient _client(WebDavAddress address, String user, String password) =>
      WebDavClient(
        address: address,
        user: user,
        password: password,
        httpClient: _httpClient,
        retryDelay: _retryDelay,
      );

  WebDavClient _clientFor(RemoteTarget target) {
    final address = WebDavAddress.parse(target.url);
    final user = target.user.trim();
    if (user.isEmpty || target.password.isEmpty) {
      throw const RemoteBackupException(
        'Bitte gib Benutzername und Passwort ein.',
      );
    }
    if (user.contains(':')) {
      throw const RemoteBackupException(
        'Der Benutzername darf keinen Doppelpunkt enthalten.',
      );
    }
    return _client(address, user, target.password);
  }

  /// Checks address, login and write access. Stores nothing on the device;
  /// the test file on the server is removed again.
  Future<RemoteProbe> probe(RemoteTarget target) => _translate(() async {
    final client = _clientFor(target);
    try {
      await _requireBase(client);
      final hasRoot = await client.exists(_root);
      final hasVault =
          hasRoot &&
          await client.read(_vault, limit: VaultHeader.maxBytes) != null;
      final snapshots = hasRoot ? await _list(client) : const [];
      final test =
          '${hasRoot ? _root : ''}dieseldusel-test-${randomHex(4)}.tmp';
      await client.create(test, const [0]);
      await client.delete(test);
      return RemoteProbe(
        hasVault: hasVault,
        insecureLocal: client.address.insecureLocal,
        snapshotCount: snapshots.length,
      );
    } finally {
      client.close();
    }
  });

  static Future<void> _requireBase(WebDavClient client) async {
    if (!await client.exists('')) {
      throw const RemoteBackupException(
        'Der angegebene Ordner wurde auf dem Server nicht gefunden. '
        'Bitte prüfe die WebDAV-Adresse.',
      );
    }
  }

  /// Opens the vault at [target] or creates one. An existing connection is
  /// replaced only after the new one works.
  ///
  /// If the vault already contains snapshots, no automatic backup starts
  /// right away: on a new device the user first wants to restore, and a
  /// nearly empty logbook should not become the newest snapshot.
  Future<void> connect(RemoteTarget target, {required String passphrase}) =>
      _exclusive(() async {
        final client = _clientFor(target);
        try {
          await _requireBase(client);
          await client.ensureCollection(_root);
          final vault = await _openVault(client, passphrase);
          await client.ensureCollection(_blobs);
          await client.ensureCollection(_snapshots);
          final hasSnapshots = (await _list(client)).isNotEmpty;
          final isEmpty = (await repository.getAllLogs()).isEmpty;
          if (_disposed) throw const RemoteBackupCancelled();

          await _closeSession();
          final user = target.user.trim();
          // The address is removed first and written last. It is the marker
          // of a complete set of settings.
          await _prefs.remove(_urlKey);
          _show(RemotePhase.off);
          await _secrets.write(
            _secretKey,
            jsonEncode({
              'password': target.password,
              'masterKey': base64Encode(vault.key.masterKey),
              'vaultId': vault.key.vaultId,
              'vaultDigest': vault.digest,
            }),
          );
          for (final key in [_successKey, _digestKey, _snapshotKey]) {
            await _prefs.remove(key);
          }
          await _prefs.setString(_userKey, user);
          await _prefs.setBool(_autoKey, _auto);
          await _prefs.setString(_urlKey, client.address.uri.toString());
          if (_disposed) throw const RemoteBackupCancelled();
          _session = _Session(
            client: client,
            key: vault.key,
            vaultDigest: vault.digest,
            user: user,
          );
          _setDirty(!isEmpty);
          _show(_restingPhase);
          if (_dirty && !hasSnapshots) _schedule();
        } catch (_) {
          client.close();
          rethrow;
        }
      });

  Future<({VaultKey key, String digest})> _openVault(
    WebDavClient client,
    String passphrase,
  ) async {
    var stored = await client.read(_vault, limit: VaultHeader.maxBytes);
    if (stored == null) {
      if (passphrase.length < minPassphraseLength) {
        throw const RemoteBackupException(
          'Das Backup-Passwort muss mindestens $minPassphraseLength Zeichen '
          'lang sein.',
        );
      }
      if ((await _list(client)).isNotEmpty) {
        throw const RemoteBackupException(
          'Auf dem Server liegen Sicherungen, aber die zugehörige Datei '
          'vault.json fehlt. Bitte stelle sie auf dem Server wieder her oder '
          'wähle einen anderen Ordner.',
        );
      }
      final vault = await VaultKey.create(passphrase, _kdf);
      final bytes = vault.header.encode();
      await client.create(_vault, bytes);
      // Another device may have been faster. What the server holds counts.
      stored = await client.read(_vault, limit: VaultHeader.maxBytes);
      if (stored == null) {
        throw const RemoteBackupException(
          'Der Tresor konnte auf dem Server nicht angelegt werden.',
        );
      }
      if (listEquals(stored, bytes)) {
        return (key: vault.key, digest: _digest(stored));
      }
    }
    final key = await VaultKey.open(VaultHeader.parse(stored), passphrase);
    return (key: key, digest: _digest(stored));
  }

  static String _digest(List<int> bytes) => sha256.convert(bytes).toString();

  Future<void> setAuto(bool value) async {
    await load();
    _auto = value;
    _emitCurrent();
    if (value) {
      if (_dirty) _schedule();
    } else {
      _timer?.cancel();
    }
    await _prefs.setBool(_autoKey, value);
  }

  /// Remembers a change of the logbook, even across restarts, and backs it
  /// up shortly afterwards if automatic backups are enabled.
  void logbookChanged() {
    if (_disposed || _state.phase == RemotePhase.off) return;
    _revision++;
    if (_session == null) {
      // Settings are still being read; load() continues from here.
      _dirty = true;
      return;
    }
    _setDirty(true);
    // A running backup continues with the change on its own.
    if (_running != null) return;
    if (_state.phase == RemotePhase.idle) _show(RemotePhase.pending);
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_auto || _session == null || _disposed) return;
    _timer = Timer(_debounce, () {
      // The outcome is visible in [state] and changes stay marked.
      _start(manual: false).ignore();
    });
  }

  /// Backs up now and reports problems as [RemoteBackupException]. Joins a
  /// backup that is already running and lets it pick up the latest changes.
  Future<void> backupNow() async {
    await load();
    if (_session == null) throw _notConnected;
    await _start(manual: true);
  }

  static const _notConnected = RemoteBackupException(
    'Es ist noch kein Backup-Ziel verbunden.',
  );

  Future<void> _start({required bool manual}) {
    _timer?.cancel();
    _again = true;
    if (manual) _manual = true;
    // Asynchronous, so a listener reacting to the first state change already
    // finds this run instead of starting a second one.
    return _running ??= Future.microtask(_drain);
  }

  /// The only place that runs backups, strictly one after the other. It
  /// gives up [_running] in the same step in which it stops looking at
  /// [_again], so no request can slip through in between.
  Future<void> _drain() async {
    var revision = _revision;
    try {
      while (_again) {
        final session = _session;
        if (session == null) throw const RemoteBackupCancelled();
        final manual = _manual;
        _again = _manual = false;
        revision = _revision;
        _show(RemotePhase.running, progress: 0);
        await _translate(() => _backup(session, manual: manual));
        // Changes made in the meantime follow immediately.
        if (_dirty && _auto) _again = true;
      }
      _running = null;
      _show(_restingPhase);
    } on RemoteBackupCancelled {
      _stopRunning();
      rethrow;
    } on _EmptyLogbook {
      _stopRunning();
      _show(_restingPhase);
      if (_revision != revision) _schedule();
      rethrow;
    } on RemoteBackupException catch (error) {
      _stopRunning();
      _setDirty(true);
      _show(RemotePhase.failed, error: error.message);
      if (_revision != revision) _schedule();
      rethrow;
    }
  }

  void _stopRunning() {
    _running = null;
    _again = _manual = false;
  }

  Future<void> _backup(_Session session, {required bool manual}) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await _backupOnce(session, manual: manual);
      } on PhotoChanged {
        // An entry was deleted while its photo was waiting. Read again.
        if (attempt == 3) {
          throw const RemoteBackupException(
            'Ein Scan-Foto konnte nicht gelesen werden.',
          );
        }
        await _deleteQuietly(await _photoCache());
      }
    }
  }

  Future<void> _backupOnce(_Session session, {required bool manual}) async {
    final client = session.client;
    final revision = _revision;
    final source = await FullBackup(repository).read();
    if (source.logs.isEmpty) {
      // Never let "delete everything" or a fresh installation replace good
      // backups.
      _checkActive(session);
      if (revision == _revision) _setDirty(false);
      if (manual) throw const _EmptyLogbook();
      return;
    }

    await _checkVault(session);
    final files = [for (final log in source.logs) ...?source.photos[log.id]];
    final fingerprints = await fingerprintPhotos([
      for (final photo in files) photo.path,
    ], await _photoCache());
    _checkActive(session);

    await _uploadPhotos(session, files, fingerprints);

    final content = SnapshotContent(source.logs, {
      for (final log in source.logs)
        log.id!: [
          for (final photo in source.photos[log.id] ?? const <ScanPhoto>[])
            (
              kind: photo.kind,
              size: fingerprints[photo.path]!.size,
              sha256: fingerprints[photo.path]!.sha256,
            ),
        ],
    });
    final digest = content.digest();
    var snapshots = await client.list(_snapshots);
    _checkActive(session);
    var name = _prefs.getString(_snapshotKey);
    // Unchanged content needs no new snapshot as long as the last one is
    // still there. Another device may have pruned it.
    final unchanged =
        digest == _prefs.getString(_digestKey) &&
        (snapshots ?? const []).any((file) => file.name == name);
    if (!unchanged) {
      if (snapshots == null) await client.ensureCollection(_snapshots);
      final now = _clock();
      final fresh = name = snapshotName(now);
      final sealed = await _sealSnapshot(session.key, content, fresh, now);
      await client.upload('$_snapshots$fresh', sealed, partId: randomHex(4));
      snapshots = await client.list(_snapshots);
      if (!_isStored(snapshots, fresh, sealed.length)) {
        throw const RemoteBackupException(
          'Der Sicherungsstand ist auf dem Server nicht vollständig '
          'angekommen.',
        );
      }
    }

    _checkActive(session);
    await _prefs.setString(_digestKey, digest);
    await _prefs.setString(_snapshotKey, name!);
    await _prefs.setString(_successKey, _clock().toUtc().toIso8601String());
    _checkActive(session);
    if (revision == _revision) _setDirty(false);
    if (!unchanged) await _prune(client, snapshots!, name);
    _checkActive(session);
  }

  /// Without the vault file this device knows, nothing written here could
  /// ever be restored with the passphrase. Never repair it silently.
  Future<void> _checkVault(_Session session) async {
    final stored = await session.client.read(
      _vault,
      limit: VaultHeader.maxBytes,
    );
    if (stored == null) {
      throw const RemoteBackupException(
        'Der Backup-Tresor wurde auf dem Server nicht mehr gefunden. '
        'Bitte verbinde das Backup neu.',
      );
    }
    if (_digest(stored) != session.vaultDigest) {
      throw const RemoteBackupException(
        'Der Backup-Tresor auf dem Server wurde verändert oder ersetzt. '
        'Bitte verbinde das Backup neu.',
      );
    }
  }

  Future<void> _uploadPhotos(
    _Session session,
    List<ScanPhoto> files,
    Map<String, PhotoFingerprint> fingerprints,
  ) async {
    // Identical photos share one blob.
    final wanted = {
      for (final photo in files)
        session.key.blobName(fingerprints[photo.path]!.sha256): photo.path,
    };
    int sealedSize(String path) => fingerprints[path]!.size + VaultKey.overhead;

    final client = session.client;
    var stored = await client.list(_blobs);
    if (stored == null) await client.ensureCollection(_blobs);
    final present = {for (final file in stored ?? const []) file.name};
    final missing = [
      for (final MapEntry(key: name, value: path) in wanted.entries)
        if (!_isStored(stored, name, sealedSize(path))) (name, path),
    ];
    if (missing.isEmpty) return;

    final total = missing.fold(0, (sum, item) => sum + sealedSize(item.$2));
    var done = 0;
    for (final (name, path) in missing) {
      final sealed = await sealPhoto(session.key, path, fingerprints[path]!);
      _checkActive(session);
      await client.upload(
        '$_blobs$name',
        sealed,
        partId: randomHex(4),
        // Present but incomplete: repair it.
        replace: present.contains(name),
      );
      _checkActive(session);
      done += sealed.length;
      _show(RemotePhase.running, progress: done / total * 0.95);
    }

    stored = await client.list(_blobs);
    for (final (name, path) in missing) {
      if (!_isStored(stored, name, sealedSize(path))) {
        throw const RemoteBackupException(
          'Ein Foto ist auf dem Server nicht vollständig angekommen.',
        );
      }
    }
    try {
      await _sweepParts(client, _blobs, stored!);
    } on RemoteBackupException {
      // Only litter; every photo is in place.
    }
    _checkActive(session);
  }

  static bool _isStored(List<WebDavFile>? files, String name, int size) =>
      files?.any(
        (file) => file.name == name && (file.size == null || file.size == size),
      ) ??
      false;

  /// The backup is already complete; cleaning up must not make it fail.
  Future<void> _prune(
    WebDavClient client,
    List<WebDavFile> snapshots,
    String current,
  ) async {
    try {
      final names = snapshots.map((file) => file.name);
      for (final name in expiredSnapshots(names, current: current)) {
        await client.delete('$_snapshots$name');
      }
      await _sweepParts(client, _snapshots, snapshots);
    } on RemoteBackupException {
      // The next backup tries again.
    }
  }

  static final _partPattern = RegExp(
    r'^[0-9TZa-f-]{1,80}\.bin\.[0-9a-f]{8}\.part$',
  );

  /// Uploads interrupted by the end of the app leave their part behind. The
  /// age protects parts another device is writing right now.
  Future<void> _sweepParts(
    WebDavClient client,
    String collection,
    List<WebDavFile> files,
  ) async {
    final limit = _clock().subtract(const Duration(days: 2));
    for (final file in files) {
      if (_partPattern.hasMatch(file.name) &&
          (file.modified?.isBefore(limit) ?? false)) {
        await client.delete('$collection${file.name}');
      }
    }
  }

  static Future<List<RemoteSnapshot>> _list(WebDavClient client) async {
    final files = await client.list(_snapshots) ?? const <WebDavFile>[];
    return [
      for (final file in files)
        if (snapshotTime(file.name) case final time?)
          RemoteSnapshot(
            name: file.name,
            createdAt: time,
            sizeBytes: file.size,
          ),
    ]..sort((a, b) => compareSnapshots(b.name, a.name));
  }

  /// All restorable states, newest first.
  Future<List<RemoteSnapshot>> snapshots() async {
    await load();
    final session = _session;
    if (session == null) throw _notConnected;
    return _translate(() => _list(session.client));
  }

  /// Downloads, decrypts and verifies [snapshot] and hands it to [action] as
  /// an ordinary full backup, so [FullBackup.preview] and
  /// [FullBackup.restore] apply unchanged. The file only exists while
  /// [action] runs. Errors of [action] are passed on untouched.
  Future<T> withSnapshotZip<T>(
    RemoteSnapshot snapshot,
    Future<T> Function(File zip) action, {
    void Function(double progress)? onProgress,
  }) async {
    await load();
    final session = _session;
    if (session == null) throw _notConnected;
    Directory? working;
    try {
      final zip = await _translate(() async {
        final cache = await _cacheDirectory();
        working = await cache.createTemp('dieseldusel_remote_');
        return _download(session, snapshot.name, working!, onProgress);
      });
      return await action(zip);
    } finally {
      try {
        await working?.delete(recursive: true);
      } on FileSystemException {
        // A system cache eviction can race cleanup.
      }
    }
  }

  Future<File> _download(
    _Session session,
    String name,
    Directory working,
    void Function(double progress)? onProgress,
  ) async {
    const gone = RemoteBackupException(
      'Dieser Sicherungsstand ist auf dem Server nicht mehr vorhanden.',
    );
    if (snapshotTime(name) == null) throw gone;
    final sealed = await session.client.read(
      '$_snapshots$name',
      limit: _maxSnapshotBytes,
    );
    if (sealed == null) throw gone;
    final content = await _openSnapshot(session.key, sealed, name);

    final wanted = {
      for (final group in content.photos.values)
        for (final photo in group) photo.sha256: photo.size,
    };
    final paths = <String, String>{};
    for (final MapEntry(key: hash, value: size) in wanted.entries) {
      onProgress?.call(paths.length / wanted.length);
      if (size > maxPhotoBytes) {
        throw const RemoteBackupException(
          'Ein Foto der Sicherung ist unerwartet groß.',
        );
      }
      final blob = await session.client.read(
        '$_blobs${session.key.blobName(hash)}',
        limit: size + VaultKey.overhead,
      );
      if (blob == null) {
        throw const RemoteBackupException(
          'Ein Foto dieses Sicherungsstands fehlt auf dem Server.',
        );
      }
      final path = p.join(working.path, '${paths.length}.jpg');
      await openPhoto(session.key, blob, (size: size, sha256: hash), path);
      paths[hash] = path;
    }

    final zip = File(p.join(working.path, 'DieselDusel.zip'));
    await FullBackup.write(zip, content.logs, {
      for (final MapEntry(key: id, value: group) in content.photos.entries)
        id: [
          for (final photo in group)
            ScanPhoto(photo.kind, paths[photo.sha256]!),
        ],
    });
    for (final path in paths.values) {
      await _deleteQuietly(File(path));
    }
    onProgress?.call(1);
    return zip;
  }

  /// Forgets the connection on this device. Remote data is never touched.
  Future<void> disconnect() => _exclusive(() async {
    await _closeSession();
    await _prefs.remove(_urlKey);
    _auto = true;
    _dirty = false;
    _show(RemotePhase.off);
    for (final key in [
      _userKey,
      _autoKey,
      _successKey,
      _digestKey,
      _snapshotKey,
      _dirtyKey,
    ]) {
      await _prefs.remove(key);
    }
    await _secrets.delete(_secretKey);
    await _deleteQuietly(await _photoCache());
  });

  Future<void> _closeSession() async {
    _timer?.cancel();
    _session?.client.close();
    _session = null;
    try {
      await _running;
    } on RemoteBackupException {
      // Its caller has been informed.
    }
  }

  /// connect() and disconnect() must not interleave.
  Future<void> _exclusive(Future<void> Function() action) {
    final result = _setup.then((_) async {
      await load();
      await _translate(action);
    });
    _setup = result.then((_) {}, onError: (_) {});
    return result;
  }

  void _checkActive(_Session session) {
    if (!identical(session, _session)) throw const RemoteBackupCancelled();
  }

  Future<File> _photoCache() async =>
      File(p.join((await _cacheDirectory()).path, 'remote_photo_index.json'));

  static Future<void> _deleteQuietly(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Already gone, or the system cleans the cache later.
    }
  }

  void _setDirty(bool value) {
    _dirty = value;
    // The in-memory value changes synchronously, so writes stay in order.
    if (_prefs.getBool(_dirtyKey) != value) {
      _prefs.setBool(_dirtyKey, value).ignore();
    }
  }

  RemotePhase get _restingPhase =>
      _dirty ? RemotePhase.pending : RemotePhase.idle;

  void _emitCurrent() =>
      _show(_state.phase, error: _state.error, progress: _state.progress);

  void _show(RemotePhase phase, {String? error, double? progress}) {
    final session = _session;
    final success = session == null ? null : _prefs.getString(_successKey);
    _emit(
      RemoteBackupState(
        phase: phase,
        host: session?.client.address.uri.host,
        user: session?.user,
        auto: _auto,
        insecureLocal: session?.client.address.insecureLocal ?? false,
        lastSuccess: DateTime.tryParse(success ?? '')?.toLocal(),
        error: error,
        progress: progress,
      ),
    );
  }

  void _emit(RemoteBackupState state) {
    if (_disposed) return;
    _state = state;
    notifyListeners();
  }

  /// Every failure leaves the service as a message for the user. Original
  /// texts may contain addresses or paths and are dropped.
  static Future<T> _translate<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on RemoteBackupException {
      rethrow;
    } on PhotoChanged {
      rethrow;
    } on FileSystemException {
      throw const RemoteBackupException(
        'Auf den Gerätespeicher konnte nicht zugegriffen werden. '
        'Ist noch genug Platz frei?',
      );
    } on FormatException {
      throw const RemoteBackupException(
        'Das Fahrtenbuch enthält einen ungültigen Eintrag und kann nicht '
        'verarbeitet werden.',
      );
    } catch (_) {
      throw const RemoteBackupException(
        'Beim Remote-Backup ist ein unerwarteter Fehler aufgetreten.',
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _session?.client.close();
    _session = null;
    super.dispose();
  }
}

class _Session {
  const _Session({
    required this.client,
    required this.key,
    required this.vaultDigest,
    required this.user,
  });

  final WebDavClient client;
  final VaultKey key;

  /// Hash of the vault file this device has verified.
  final String vaultDigest;
  final String user;
}

class _EmptyLogbook extends RemoteBackupException {
  const _EmptyLogbook()
    : super(
        'Dein Fahrtenbuch ist leer. Es wird nicht gesichert, damit '
        'vorhandene Sicherungen erhalten bleiben.',
      );
}

// Keep isolate closures separate from the service and its open connections.
Future<Uint8List> _sealSnapshot(
  VaultKey key,
  SnapshotContent content,
  String name,
  DateTime time,
) => inBackground(
  () => key.seal(VaultPurpose.snapshot, name, content.encode(time)),
);

Future<SnapshotContent> _openSnapshot(
  VaultKey key,
  Uint8List sealed,
  String name,
) => inBackground(
  () async => SnapshotContent.decode(
    await key.unseal(VaultPurpose.snapshot, name, sealed),
  ),
);
