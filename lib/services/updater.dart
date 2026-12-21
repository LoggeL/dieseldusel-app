import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const String _repoOwner = 'LoggeL';
const String _repoName = 'dieseldusel-app';
const int _maxApkBytes = 250 * 1024 * 1024;
const int _maxChecksumBytes = 64 * 1024;

enum UpdateCheckStatus { upToDate, updateAvailable, networkError, noRelease }

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    this.update,
    this.latestVersion,
    this.errorMessage,
  });

  final UpdateCheckStatus status;
  final Map<String, dynamic>? update;
  final String? latestVersion;
  final String? errorMessage;
}

class AppUpdater {
  // The separately installed preview must never offer production APKs.
  static const enabled = !kProfileMode && !kIsWeb;

  static Future<UpdateCheckResult> checkForUpdate() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final response = await http
          .get(
            Uri.https(
              'api.github.com',
              '/repos/$_repoOwner/$_repoName/releases/latest',
            ),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == HttpStatus.notFound) {
        return const UpdateCheckResult(
          status: UpdateCheckStatus.noRelease,
          errorMessage: 'Kein Release auf GitHub gefunden',
        );
      }
      if (response.statusCode != HttpStatus.ok) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.networkError,
          errorMessage: 'GitHub API Fehler (${response.statusCode})',
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Ungültige GitHub-Antwort');
      }

      final rawTag = decoded['tag_name']?.toString().trim() ?? '';
      final tagName = rawTag.startsWith(RegExp('[vV]'))
          ? rawTag.substring(1)
          : rawTag;
      if (_SemanticVersion.parse(tagName) == null) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.noRelease,
          errorMessage: 'Das Release hat keine gültige Versionsnummer',
        );
      }

      final assets = decoded['assets'];
      if (assets is! List) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.noRelease,
          latestVersion: tagName,
          errorMessage: 'Das Release enthält keine Dateien',
        );
      }

      Map<String, dynamic>? apkAsset;
      for (final rawAsset in assets) {
        if (rawAsset is! Map) continue;
        final asset = Map<String, dynamic>.from(rawAsset);
        final name = asset['name']?.toString() ?? '';
        if (name.toLowerCase().endsWith('.apk')) {
          apkAsset = asset;
          break;
        }
      }

      if (apkAsset == null) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.noRelease,
          latestVersion: tagName,
          errorMessage: 'Keine APK im neuesten Release gefunden',
        );
      }

      final apkName = apkAsset['name']?.toString() ?? '';
      final apkUri = Uri.tryParse(
        apkAsset['browser_download_url']?.toString() ?? '',
      );
      final apkSize = (apkAsset['size'] as num?)?.toInt();
      if (!_isRepositoryReleaseUri(apkUri) ||
          apkSize == null ||
          apkSize <= 0 ||
          apkSize > _maxApkBytes) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.noRelease,
          latestVersion: tagName,
          errorMessage: 'Die Release-APK ist nicht vertrauenswürdig',
        );
      }

      Uri? checksumUri;
      final exactChecksumNames = {
        '$apkName.sha256'.toLowerCase(),
        '$apkName.sha256sum'.toLowerCase(),
      };
      for (final rawAsset in assets) {
        if (rawAsset is! Map) continue;
        final asset = Map<String, dynamic>.from(rawAsset);
        final name = asset['name']?.toString().toLowerCase() ?? '';
        final isChecksum =
            exactChecksumNames.contains(name) ||
            name == 'sha256sums' ||
            name == 'sha256sums.txt' ||
            name == 'checksums.txt';
        if (!isChecksum) continue;
        final candidate = Uri.tryParse(
          asset['browser_download_url']?.toString() ?? '',
        );
        if (_isRepositoryReleaseUri(candidate)) {
          checksumUri = candidate;
          break;
        }
      }

      if (isNewerVersion(tagName, packageInfo.version)) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          latestVersion: tagName,
          update: {
            'version': tagName,
            'url': apkUri.toString(),
            'apk_name': apkName,
            'size': apkSize,
            if (checksumUri != null) 'sha256_url': checksumUri.toString(),
            'body': decoded['body']?.toString() ?? '',
            'name': decoded['name']?.toString() ?? 'Update verfügbar',
          },
        );
      }

      return UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        latestVersion: tagName,
      );
    } on SocketException {
      return const UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        errorMessage: 'Keine Internetverbindung',
      );
    } on TimeoutException {
      return const UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        errorMessage: 'Die Update-Prüfung hat zu lange gedauert',
      );
    } catch (error) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        errorMessage: 'Update-Prüfung fehlgeschlagen: $error',
      );
    }
  }

  /// SemVer comparison used by the updater and its tests.
  static bool isNewerVersion(String remote, String local) {
    final remoteVersion = _SemanticVersion.parse(remote);
    final localVersion = _SemanticVersion.parse(local);
    if (remoteVersion == null || localVersion == null) return false;
    return remoteVersion.compareTo(localVersion) > 0;
  }

  static Future<void> showUpdateDialog(
    BuildContext context,
    Map<String, dynamic> update, {
    bool Function()? canShow,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final version = update['version']?.toString() ?? '';
    if (prefs.getString('dismissed_update') == version ||
        !context.mounted ||
        canShow?.call() == false) {
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          icon: Icon(Icons.system_update_alt_rounded, color: scheme.primary),
          title: Text('Update $version'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  update['name']?.toString() ?? 'Update verfügbar',
                  style: Theme.of(dialogContext).textTheme.titleMedium,
                ),
                if ((update['body']?.toString() ?? '').isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: Markdown(
                      data: update['body'].toString(),
                      shrinkWrap: true,
                      selectable: true,
                      padding: EdgeInsets.zero,
                      styleSheet: MarkdownStyleSheet.fromTheme(
                        Theme.of(dialogContext),
                      ),
                      onTapLink: (_, href, _) async {
                        final uri = Uri.tryParse(href ?? '');
                        if (uri != null && uri.scheme == 'https') {
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await prefs.setString('dismissed_update', version);
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: const Text('Später'),
            ),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                _openBrowserDownload(context, update['url']?.toString() ?? '');
              },
              child: const Text('Im Browser'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                _downloadAndInstall(
                  context,
                  url: update['url']?.toString() ?? '',
                  version: version,
                  apkName: update['apk_name']?.toString() ?? 'app.apk',
                  expectedSize: (update['size'] as num?)?.toInt(),
                  checksumUrl: update['sha256_url']?.toString(),
                );
              },
              child: const Text('Installieren'),
            ),
          ],
        );
      },
    );
  }

  static Future<void> _downloadAndInstall(
    BuildContext context, {
    required String url,
    required String version,
    required String apkName,
    required int? expectedSize,
    String? checksumUrl,
  }) async {
    final uri = Uri.tryParse(url);
    if (!_isRepositoryReleaseUri(uri) ||
        expectedSize == null ||
        expectedSize <= 0 ||
        expectedSize > _maxApkBytes) {
      _showError(context, 'Der APK-Link oder die Dateigröße ist ungültig.');
      return;
    }

    final progress = ValueNotifier<double?>(null);
    final status = ValueNotifier<String>('Verbindung wird geprüft …');
    var dialogOpen = true;
    final dialogFuture = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          icon: const Icon(Icons.download_rounded),
          title: const Text('Update wird geladen'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<String>(
                valueListenable: status,
                builder: (_, value, _) => Text(value),
              ),
              const SizedBox(height: 16),
              ValueListenableBuilder<double?>(
                valueListenable: progress,
                builder: (_, value, _) => Column(
                  children: [
                    LinearProgressIndicator(value: value),
                    const SizedBox(height: 8),
                    Text(
                      value == null
                          ? 'Bitte warten'
                          : '${(value * 100).round()} %',
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    void closeDialog() {
      if (!dialogOpen || !context.mounted) return;
      dialogOpen = false;
      Navigator.of(context, rootNavigator: true).pop();
    }

    final client = http.Client();
    File? file;
    IOSink? fileSink;
    try {
      String? expectedDigest;
      final checksumUri = Uri.tryParse(checksumUrl ?? '');
      if (checksumUrl != null && checksumUrl.isNotEmpty) {
        if (!_isRepositoryReleaseUri(checksumUri)) {
          throw const FormatException('Die Prüfsummen-URL ist ungültig.');
        }
        status.value = 'SHA-256-Prüfsumme wird geladen …';
        expectedDigest = await _fetchExpectedDigest(
          client,
          checksumUri!,
          apkName,
        );
      }

      status.value = 'APK wird geladen …';
      final response = await _sendTrustedGet(client, uri!);
      if (response.statusCode != HttpStatus.ok) {
        await response.stream.drain<void>();
        throw HttpException(
          'Download-Server antwortet mit ${response.statusCode}.',
          uri: uri,
        );
      }

      final contentType = response.headers['content-type']
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      const allowedContentTypes = {
        'application/vnd.android.package-archive',
        'application/octet-stream',
        'binary/octet-stream',
      };
      if (contentType == null || !allowedContentTypes.contains(contentType)) {
        await response.stream.drain<void>();
        throw const FormatException('Der Download ist keine APK-Datei.');
      }

      final contentLength = response.contentLength;
      if (contentLength != null && contentLength != expectedSize) {
        await response.stream.drain<void>();
        throw const FormatException(
          'Die APK-Größe stimmt nicht mit dem Release überein.',
        );
      }

      final tempDirectory = await getTemporaryDirectory();
      file = File('${tempDirectory.path}/dieseldusel-$version.apk');
      fileSink = file.openWrite();
      final digestCollector = _DigestCollector();
      final digestSink = expectedDigest == null
          ? null
          : sha256.startChunkedConversion(digestCollector);
      var received = 0;

      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
        received += chunk.length;
        if (received > expectedSize || received > _maxApkBytes) {
          throw const FormatException('Die APK ist größer als angekündigt.');
        }
        fileSink.add(chunk);
        digestSink?.add(chunk);
        progress.value = (received / expectedSize).clamp(0, 1);
        status.value =
            '${(received / 1024 / 1024).toStringAsFixed(1)} MB geladen';
      }

      await fileSink.flush();
      await fileSink.close();
      fileSink = null;
      digestSink?.close();

      if (received != expectedSize) {
        throw const FormatException('Die APK wurde nicht vollständig geladen.');
      }
      if (expectedDigest != null &&
          digestCollector.digest?.toString().toLowerCase() != expectedDigest) {
        throw const FormatException(
          'Die SHA-256-Prüfsumme stimmt nicht überein.',
        );
      }

      final randomAccessFile = await file.open();
      final signature = await randomAccessFile.read(4);
      await randomAccessFile.close();
      if (signature.length != 4 ||
          signature[0] != 0x50 ||
          signature[1] != 0x4b ||
          signature[2] != 0x03 ||
          signature[3] != 0x04) {
        throw const FormatException(
          'Die Datei besitzt kein gültiges APK-Format.',
        );
      }

      status.value = expectedDigest == null
          ? 'Download geprüft – Android prüft die Signatur …'
          : 'Prüfsumme bestätigt – Installation wird geöffnet …';
      closeDialog();
      final result = await OpenFilex.open(
        file.path,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done && context.mounted) {
        _showError(
          context,
          'Installation konnte nicht geöffnet werden: ${result.message}',
        );
      }
    } catch (error) {
      await fileSink?.close();
      if (file != null && await file.exists()) await file.delete();
      closeDialog();
      if (context.mounted) {
        _showError(context, 'Download fehlgeschlagen: $error');
      }
    } finally {
      client.close();
      if (dialogOpen) closeDialog();
      await dialogFuture;
      progress.dispose();
      status.dispose();
    }
  }

  static Future<http.StreamedResponse> _sendTrustedGet(
    http.Client client,
    Uri initialUri,
  ) async {
    var currentUri = initialUri;
    for (var redirectCount = 0; redirectCount <= 5; redirectCount++) {
      if (!_isTrustedGitHubUri(currentUri)) {
        throw const FormatException('Der Download verlässt GitHub.');
      }
      final request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..headers['Accept'] = 'application/octet-stream';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 15));
      if (!response.isRedirect) return response;

      final location = response.headers['location'];
      await response.stream.drain<void>();
      if (location == null) {
        throw const FormatException(
          'GitHub lieferte eine ungültige Weiterleitung.',
        );
      }
      currentUri = currentUri.resolve(location);
    }
    throw const FormatException('Zu viele Download-Weiterleitungen.');
  }

  static Future<String> _fetchExpectedDigest(
    http.Client client,
    Uri checksumUri,
    String apkName,
  ) async {
    final response = await _sendTrustedGet(client, checksumUri);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.drain<void>();
      throw HttpException(
        'Prüfsumme konnte nicht geladen werden.',
        uri: checksumUri,
      );
    }

    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 15),
    )) {
      bytes.addAll(chunk);
      if (bytes.length > _maxChecksumBytes) {
        throw const FormatException('Die Prüfsummendatei ist unerwartet groß.');
      }
    }
    final text = utf8.decode(bytes, allowMalformed: false);
    final digestPattern = RegExp(r'\b[a-fA-F0-9]{64}\b');
    for (final line in const LineSplitter().convert(text)) {
      if (line.contains(apkName)) {
        final match = digestPattern.firstMatch(line);
        if (match != null) return match.group(0)!.toLowerCase();
      }
    }
    final fallback = digestPattern.firstMatch(text);
    if (fallback == null) {
      throw const FormatException('Keine SHA-256-Prüfsumme gefunden.');
    }
    return fallback.group(0)!.toLowerCase();
  }

  static Future<void> _openBrowserDownload(
    BuildContext context,
    String url,
  ) async {
    final uri = Uri.tryParse(url);
    if (!_isRepositoryReleaseUri(uri)) {
      _showError(context, 'Der APK-Link ist ungültig.');
      return;
    }
    final launched = await launchUrl(
      uri!,
      mode: LaunchMode.externalApplication,
    );
    if (!launched && context.mounted) {
      _showError(context, 'Der Browser konnte nicht geöffnet werden.');
    }
  }

  static bool _isRepositoryReleaseUri(Uri? uri) {
    if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') {
      return false;
    }
    return uri.path.startsWith('/$_repoOwner/$_repoName/releases/download/');
  }

  static bool _isTrustedGitHubUri(Uri uri) {
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) return false;
    final host = uri.host.toLowerCase();
    return host == 'github.com' ||
        host == 'release-assets.githubusercontent.com' ||
        host.endsWith('.githubusercontent.com');
  }

  static void _showError(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _DigestCollector implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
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
