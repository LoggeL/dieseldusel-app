import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _repository = '/LoggeL/dieseldusel-app';
const _maxApkBytes = 250 * 1024 * 1024;

/// A published version with an APK that can be verified.
class AppRelease {
  const AppRelease({
    required this.version,
    required this.apk,
    required this.size,
    required this.digest,
    required this.notes,
  });

  /// Reads GitHub's answer. Null when there is nothing safe to install.
  static AppRelease? parse(Object? json) {
    if (json is! Map) return null;
    final tag = json['tag_name'];
    final assets = json['assets'];
    if (tag is! String || assets is! List) return null;
    if (_SemanticVersion.parse(tag) == null) return null;
    for (final asset in assets.whereType<Map>()) {
      final name = asset['name'];
      if (name is! String || !name.toLowerCase().endsWith('.apk')) continue;
      final uri = Uri.tryParse('${asset['browser_download_url']}');
      final size = asset['size'];
      final digest = RegExp(
        r'^sha256:([0-9a-f]{64})$',
      ).firstMatch('${asset['digest']}'.toLowerCase());
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'github.com' ||
          !uri.path.startsWith('$_repository/releases/download/') ||
          size is! int ||
          size <= 0 ||
          size > _maxApkBytes ||
          digest == null) {
        return null;
      }
      return AppRelease(
        version: tag.trim().replaceFirst(RegExp('^[vV]'), ''),
        apk: uri,
        size: size,
        digest: digest.group(1)!,
        notes: json['body'] is String ? (json['body'] as String).trim() : '',
      );
    }
    return null;
  }

  final String version;
  final Uri apk;
  final int size;

  /// SHA-256 as published by GitHub for the uploaded file.
  final String digest;
  final String notes;

  String get sizeLabel => '${(size / 1000 / 1000).toStringAsFixed(0)} MB';
}

enum UpdatePhase {
  idle,
  checking,
  current,
  available,
  downloading,

  /// Handed to Android. It may still be waiting for the user's consent.
  installing,
}

/// Finds, loads and installs new versions. The download belongs to this
/// object, not to a dialog: it goes on while the user keeps using the app and
/// picks up where it stopped after a lost connection.
class AppUpdater extends ChangeNotifier {
  AppUpdater({
    http.Client Function()? client,
    Future<String> Function()? installedVersion,
    Future<Directory> Function()? cache,
    Future<void> Function(String path)? install,
  }) : _client = client ?? http.Client.new,
       _installedVersion =
           installedVersion ??
           (() async => (await PackageInfo.fromPlatform()).version),
       _cache = cache ?? getTemporaryDirectory,
       _install =
           install ??
           ((path) => _channel.invokeMethod<void>('install', {'path': path}));

  // The separately installed preview must never offer production APKs.
  static const enabled = !kProfileMode && !kIsWeb;
  static AppUpdater instance = AppUpdater();

  static const _channel = MethodChannel('dieseldusel/updates');
  static const _laterKey = 'dismissed_update';

  final http.Client Function() _client;
  final Future<String> Function() _installedVersion;
  final Future<Directory> Function() _cache;
  final Future<void> Function(String path) _install;

  UpdatePhase _phase = UpdatePhase.idle;
  UpdatePhase get phase => _phase;

  AppRelease? _release;
  AppRelease? get release => _release;

  /// Share of the APK that is already on this phone, 0 to 1.
  double get progress => _progress;
  double _progress = 0;

  /// What went wrong last, ready to show. Null after the next attempt.
  String? get error => _error;
  String? _error;

  /// "Später" only quiets the cockpit. Settings keep offering the version.
  bool get postponed => _postponed;
  bool _postponed = false;

  http.Client? _transfer;

  void _set(UpdatePhase phase, {String? error}) {
    _phase = phase;
    _error = error;
    notifyListeners();
  }

  /// [quiet] is for the check at app start, which must not report errors.
  Future<void> check({bool quiet = false}) async {
    if (_phase != UpdatePhase.idle &&
        _phase != UpdatePhase.current &&
        _phase != UpdatePhase.available) {
      return;
    }
    _set(UpdatePhase.checking);
    final client = _client();
    try {
      final response = await client
          .get(
            Uri.https('api.github.com', '/repos$_repository/releases/latest'),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) {
        throw _UpdateException(
          response.statusCode == HttpStatus.forbidden ||
                  response.statusCode == HttpStatus.tooManyRequests
              ? 'GitHub nimmt gerade keine weiteren Anfragen an. Versuche es später noch einmal.'
              : 'GitHub antwortet gerade nicht richtig. Versuche es später noch einmal.',
        );
      }
      final found = AppRelease.parse(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
      if (found == null) {
        throw const _UpdateException(
          'Die neueste Version lässt sich nicht prüfen und wird deshalb nicht angeboten.',
        );
      }
      final newer = isNewerVersion(found.version, await _installedVersion());
      _release = newer ? found : null;
      _progress = 0;
      if (newer) {
        final prefs = await SharedPreferences.getInstance();
        _postponed = prefs.getString(_laterKey) == found.version;
      }
      await _tidy();
      if (newer) {
        final file = await _file(found);
        if (await file.exists()) {
          _progress = (await file.length() / found.size).clamp(0, 1).toDouble();
        }
      }
      _set(newer ? UpdatePhase.available : UpdatePhase.current);
    } catch (error) {
      _set(
        _release == null ? UpdatePhase.idle : UpdatePhase.available,
        error: quiet ? null : _describe(error, 'Die Suche nach Updates'),
      );
    } finally {
      client.close();
    }
  }

  Future<void> postpone() async {
    final release = _release;
    if (release == null) return;
    _postponed = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_laterKey, release.version);
  }

  /// Stops the transfer. What has arrived is kept for the next attempt.
  void cancel() {
    if (_phase != UpdatePhase.downloading) return;
    final transfer = _transfer;
    _transfer = null;
    _set(UpdatePhase.available);
    transfer?.close();
  }

  /// Loads whatever is still missing, verifies it and hands it to Android.
  Future<void> update() async {
    final release = _release;
    if (release == null ||
        (_phase != UpdatePhase.available && _phase != UpdatePhase.installing)) {
      return;
    }
    final client = _client();
    _transfer = client;
    _postponed = false;
    _set(UpdatePhase.downloading);
    try {
      final file = await _file(release);
      await _download(client, release, file);
      if (_transfer != client) return;
      final digest = await sha256.bind(file.openRead()).first;
      if (_transfer != client) return;
      if (digest.toString() != release.digest) {
        await file.delete();
        _progress = 0;
        throw const _UpdateException(
          'Die geladene Datei ist beschädigt und wurde verworfen. Lade das Update noch einmal.',
        );
      }
      _set(UpdatePhase.installing);
      await _install(file.path);
      // On success Android ends this process, so this is rarely reached.
      if (_transfer == client) _set(UpdatePhase.available);
    } catch (error) {
      // After a cancel, or a second attempt, this one has nothing to say.
      if (_transfer != client) return;
      _set(
        UpdatePhase.available,
        error: error is PlatformException && error.code == 'CANCELLED'
            ? null
            : _describe(error, 'Der Download'),
      );
    } finally {
      if (_transfer == client) _transfer = null;
      client.close();
    }
  }

  Future<void> _download(
    http.Client client,
    AppRelease release,
    File file,
  ) async {
    var received = await file.exists() ? await file.length() : 0;
    if (received > release.size) {
      await file.delete();
      received = 0;
    }
    if (received == release.size) return _report(received, release);
    final response = await _get(client, release.apk, received);
    final resumed = response.statusCode == HttpStatus.partialContent;
    if (!resumed && response.statusCode != HttpStatus.ok) {
      throw const _UpdateException(
        'GitHub liefert das Update gerade nicht aus. Versuche es später noch einmal.',
      );
    }
    if (!resumed) received = 0;
    final output = await file.open(
      mode: resumed ? FileMode.writeOnlyAppend : FileMode.writeOnly,
    );
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
        if (_transfer != client) return;
        received += chunk.length;
        if (received > release.size) break;
        await output.writeFrom(chunk);
        _report(received, release);
      }
    } finally {
      await output.close();
    }
    if (_transfer != client) return;
    if (received > release.size) {
      await file.delete();
      _progress = 0;
      throw const _UpdateException(
        'Die geladene Datei passt nicht zum Update und wurde verworfen.',
      );
    }
    if (received < release.size) {
      throw const SocketException('Verbindung vorzeitig beendet');
    }
  }

  void _report(int received, AppRelease release) {
    final before = (_progress * 100).floor();
    _progress = received / release.size;
    if ((_progress * 100).floor() != before) notifyListeners();
  }

  /// Follows redirects by hand so that the download never leaves GitHub.
  Future<http.StreamedResponse> _get(
    http.Client client,
    Uri start,
    int offset,
  ) async {
    var uri = start;
    for (var hop = 0; hop <= 5; hop++) {
      if (uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          (uri.host != 'github.com' &&
              !uri.host.endsWith('.githubusercontent.com'))) {
        throw const _UpdateException(
          'Der Download führt nicht zu GitHub und wurde gestoppt.',
        );
      }
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Accept'] = 'application/octet-stream';
      if (offset > 0) request.headers['Range'] = 'bytes=$offset-';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 15));
      final location = response.headers['location'];
      if (response.statusCode < 300 ||
          response.statusCode >= 400 ||
          location == null) {
        return response;
      }
      await response.stream.drain<void>();
      uri = uri.resolve(location);
    }
    throw const _UpdateException(
      'Der Download führt nicht zu GitHub und wurde gestoppt.',
    );
  }

  Future<File> _file(AppRelease release) async {
    final folder = Directory('${(await _cache()).path}/updates');
    await folder.create(recursive: true);
    // The digest in the name keeps parts of a replaced file apart.
    return File('${folder.path}/${release.digest.substring(0, 16)}.apk');
  }

  /// Removes installed or outdated APKs, including those of the updater used
  /// up to version 1.10.3.
  Future<void> _tidy() async {
    try {
      final root = await _cache();
      final release = _release;
      final keep = release == null ? null : (await _file(release)).path;
      final updates = Directory('${root.path}/updates');
      final stale = [
        await for (final entry in root.list())
          if (entry is File &&
              RegExp(
                r'^dieseldusel-[0-9].*\.apk$',
              ).hasMatch(entry.uri.pathSegments.last))
            entry,
        if (await updates.exists())
          await for (final entry in updates.list())
            if (entry is File && entry.path != keep) entry,
      ];
      for (final file in stale) {
        await file.delete();
      }
    } on FileSystemException {
      // Android clears the cache itself when space runs low.
    }
  }

  static String _describe(Object error, String action) => switch (error) {
    _UpdateException(:final message) => message,
    PlatformException(:final message?) => message,
    PlatformException() || MissingPluginException() =>
      'Die Installation konnte nicht gestartet werden.',
    TimeoutException() =>
      '$action dauert zu lange. Prüfe die Verbindung und versuche es noch einmal.',
    SocketException() || http.ClientException() =>
      '$action braucht eine Internetverbindung. Versuche es gleich noch einmal.',
    FileSystemException() =>
      'Das Update konnte nicht gespeichert werden. Prüfe den freien Speicher.',
    _ => '$action hat nicht geklappt. Versuche es später noch einmal.',
  };

  /// SemVer comparison used by the updater and its tests.
  static bool isNewerVersion(String remote, String local) {
    final remoteVersion = _SemanticVersion.parse(remote);
    final localVersion = _SemanticVersion.parse(local);
    if (remoteVersion == null || localVersion == null) return false;
    return remoteVersion.compareTo(localVersion) > 0;
  }
}

class _UpdateException implements Exception {
  const _UpdateException(this.message);
  final String message;
}

class _SemanticVersion implements Comparable<_SemanticVersion> {
  const _SemanticVersion(this.major, this.minor, this.patch, this.prerelease);

  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  static _SemanticVersion? parse(String raw) {
    final match = RegExp(
      r'^[vV]?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
      r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
      r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
    ).firstMatch(raw.trim());
    if (match == null) return null;
    return _SemanticVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      match.group(4)?.split('.') ?? const [],
    );
  }

  @override
  int compareTo(_SemanticVersion other) {
    for (final values in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      final comparison = values.$1.compareTo(values.$2);
      if (comparison != 0) return comparison;
    }

    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;

    final sharedLength = prerelease.length < other.prerelease.length
        ? prerelease.length
        : other.prerelease.length;
    for (var index = 0; index < sharedLength; index++) {
      final left = prerelease[index];
      final right = other.prerelease[index];
      final leftNumber = int.tryParse(left);
      final rightNumber = int.tryParse(right);
      if (leftNumber != null && rightNumber != null) {
        final comparison = leftNumber.compareTo(rightNumber);
        if (comparison != 0) return comparison;
      } else if (leftNumber != null) {
        return -1;
      } else if (rightNumber != null) {
        return 1;
      } else {
        final comparison = left.compareTo(right);
        if (comparison != 0) return comparison;
      }
    }
    return prerelease.length.compareTo(other.prerelease.length);
  }
}
