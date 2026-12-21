import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dieseldusel/services/updater.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _path = 'https://github.com/LoggeL/dieseldusel-app/releases/download';
final _apk = List.generate(300000, (index) => index % 251);

Map<String, Object?> _json({
  String tag = 'v3.1.0',
  String url = '$_path/v3.1.0/app-release.apk',
  Object? digest,
}) => {
  'tag_name': tag,
  'body': '- Schnellere Statistik',
  'assets': [
    {
      'name': 'app-release.apk',
      'browser_download_url': url,
      'size': _apk.length,
      'digest': digest ?? 'sha256:${sha256.convert(_apk)}',
    },
  ],
};

/// GitHub as the app sees it: the API, a redirect and a server with ranges.
class _GitHub {
  Map<String, Object?> latest = _json();
  List<int> file = _apk;
  String target = 'https://release-assets.githubusercontent.com/file';
  int apiStatus = 200;
  bool ranges = true;

  /// Breaks the connection after this many bytes, once.
  int? dropAfter;
  final offsets = <int>[];

  http.Client client() => MockClient.streaming((request, _) async {
    http.StreamedResponse text(String body, int status) =>
        http.StreamedResponse(Stream.value(utf8.encode(body)), status);
    if (request.url.host == 'api.github.com') {
      return text(jsonEncode(latest), apiStatus);
    }
    if (request.url.host == 'github.com') {
      return http.StreamedResponse(
        const Stream.empty(),
        302,
        headers: {'location': target},
      );
    }
    final range = request.headers['Range'];
    final offset = range == null || !ranges
        ? 0
        : int.parse(RegExp(r'\d+').firstMatch(range)!.group(0)!);
    offsets.add(offset);
    final drop = dropAfter;
    dropAfter = null;
    Stream<List<int>> body() async* {
      for (var at = offset; at < file.length; at += 10000) {
        if (drop != null && at >= drop) throw const SocketException('weg');
        yield file.sublist(at, (at + 10000).clamp(0, file.length));
      }
    }

    return http.StreamedResponse(body(), offset > 0 ? 206 : 200);
  });
}

void main() {
  group('update', () {
    late Directory cache;
    late _GitHub github;
    late List<String> installed;
    late AppUpdater updater;

    AppUpdater create({Future<void> Function(String)? install}) => AppUpdater(
      client: github.client,
      installedVersion: () async => '3.0.0',
      cache: () async => cache,
      install: install ?? (path) async => installed.add(path),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      cache = await Directory.systemTemp.createTemp('updater');
      github = _GitHub();
      installed = [];
      updater = create();
    });
    tearDown(() => cache.delete(recursive: true));

    test('loads, verifies and installs a newer version', () async {
      await updater.check();
      expect(updater.phase, UpdatePhase.available);
      expect(updater.release!.version, '3.1.0');
      expect(updater.release!.notes, '- Schnellere Statistik');
      await updater.update();
      expect(updater.error, isNull);
      expect(await File(installed.single).readAsBytes(), _apk);
    });

    test(
      'offers nothing when the app is current and clears old files',
      () async {
        final leftover = File('${cache.path}/dieseldusel-1.10.3.apk');
        await leftover.writeAsBytes([1]);
        final part = File('${cache.path}/updates/alt.apk');
        await part.create(recursive: true);
        final foreign = File('${cache.path}/backup.zip');
        await foreign.writeAsBytes([1]);
        github.latest = _json(tag: 'v3.0.0');
        await updater.check();
        expect(updater.phase, UpdatePhase.current);
        expect(updater.release, isNull);
        expect(leftover.existsSync(), isFalse);
        expect(part.existsSync(), isFalse);
        expect(foreign.existsSync(), isTrue);
      },
    );

    test('continues where a broken connection stopped', () async {
      github.dropAfter = 100000;
      await updater.check();
      await updater.update();
      expect(updater.phase, UpdatePhase.available);
      expect(updater.error, contains('Internetverbindung'));
      expect(installed, isEmpty);

      // Also after the app was closed in between.
      updater = create();
      await updater.check();
      expect(updater.progress, closeTo(1 / 3, 0.01));
      await updater.update();
      expect(github.offsets, [0, 100000]);
      expect(await File(installed.single).readAsBytes(), _apk);
    });

    test('starts over when the server ignores the offset', () async {
      github
        ..dropAfter = 100000
        ..ranges = false;
      await updater.check();
      await updater.update();
      await updater.update();
      expect(await File(installed.single).readAsBytes(), _apk);
    });

    test('can be stopped and continued', () async {
      await updater.check();
      void stop() {
        if (updater.progress > 0.3) updater.cancel();
      }

      updater.addListener(stop);
      await updater.update();
      expect(updater.phase, UpdatePhase.available);
      expect(updater.error, isNull);
      expect(installed, isEmpty);
      updater.removeListener(stop);
      await updater.update();
      expect(github.offsets.last, greaterThan(0));
      expect(await File(installed.single).readAsBytes(), _apk);
    });

    test('never installs a file with another checksum', () async {
      github.file = [..._apk]..[5] ^= 1;
      await updater.check();
      await updater.update();
      expect(installed, isEmpty);
      expect(updater.error, contains('beschädigt'));
      expect(Directory('${cache.path}/updates').listSync(), isEmpty);
    });

    test('refuses larger files and servers other than GitHub', () async {
      github.file = [..._apk, 1];
      await updater.check();
      await updater.update();
      expect(updater.error, contains('passt nicht'));
      github.target = 'https://githubusercontent.com.example.org/file';
      await updater.update();
      expect(updater.error, contains('nicht zu GitHub'));
      expect(installed, isEmpty);
    });

    test('ignores releases it could not verify', () {
      expect(AppRelease.parse(_json()), isNotNull);
      expect(AppRelease.parse(_json(digest: 'md5:1')), isNull);
      expect(AppRelease.parse(_json(tag: 'latest')), isNull);
      expect(
        AppRelease.parse(_json(url: 'https://github.com/x/y/releases/a.apk')),
        isNull,
      );
      expect(AppRelease.parse({'tag_name': 'v3.1.0', 'assets': []}), isNull);
    });

    test(
      'declining keeps the file, a second attempt does not reload',
      () async {
        var answer = 'CANCELLED';
        updater = create(
          install: (_) => throw PlatformException(
            code: answer,
            message: 'Android hat die Installation blockiert.',
          ),
        );
        await updater.check();
        await updater.update();
        expect(updater.phase, UpdatePhase.available);
        expect(updater.error, isNull);
        expect(updater.progress, 1);
        answer = 'BLOCKED';
        await updater.update();
        expect(updater.error, 'Android hat die Installation blockiert.');
        expect(github.offsets, hasLength(1));
      },
    );

    test('an unanswered prompt can be opened again', () async {
      final prompts = <Completer<void>>[];
      updater = create(install: (_) => (prompts..add(Completer())).last.future);
      await updater.check();
      final first = updater.update();
      while (prompts.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(updater.phase, UpdatePhase.installing);
      final second = updater.update();
      prompts.first.completeError(PlatformException(code: 'CANCELLED'));
      await first;
      while (prompts.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(updater.phase, UpdatePhase.installing);
      prompts.last.completeError(PlatformException(code: 'CANCELLED'));
      await second;
      expect(updater.phase, UpdatePhase.available);
    });

    test('later is remembered for this version only', () async {
      await updater.check();
      await updater.postpone();
      updater = create();
      await updater.check();
      expect(updater.postponed, isTrue);
      expect(updater.phase, UpdatePhase.available);
      github.latest = _json(tag: 'v3.2.0');
      await updater.check();
      expect(updater.postponed, isFalse);
    });

    test('the check at app start fails silently, a tap explains', () async {
      github.apiStatus = 403;
      await updater.check(quiet: true);
      expect(updater.phase, UpdatePhase.idle);
      expect(updater.error, isNull);
      await updater.check();
      expect(updater.error, contains('GitHub'));
    });
  });

  group('semantic update comparison', () {
    test('compares major, minor, and patch versions', () {
      expect(AppUpdater.isNewerVersion('1.10.4', '1.10.3'), isTrue);
      expect(AppUpdater.isNewerVersion('1.11.0', '1.10.9'), isTrue);
      expect(AppUpdater.isNewerVersion('2.0.0', '1.99.99'), isTrue);
      expect(AppUpdater.isNewerVersion('1.10.3', '1.10.3'), isFalse);
      expect(AppUpdater.isNewerVersion('1.10.2', '1.10.3'), isFalse);
    });

    test('orders prereleases according to SemVer', () {
      expect(AppUpdater.isNewerVersion('1.10.3', '1.10.3-beta.2'), isTrue);
      expect(
        AppUpdater.isNewerVersion('1.10.3-beta.2', '1.10.3-beta.1'),
        isTrue,
      );
      expect(AppUpdater.isNewerVersion('1.10.3-beta.1', '1.10.3'), isFalse);
    });

    test('rejects malformed versions instead of coercing them to zero', () {
      expect(AppUpdater.isNewerVersion('latest', '1.10.3'), isFalse);
      expect(AppUpdater.isNewerVersion('1.10', '1.10.3'), isFalse);
      expect(AppUpdater.isNewerVersion('1.010.4', '1.10.3'), isFalse);
    });
  });
}
