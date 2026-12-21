import 'dart:io';

import 'package:dieseldusel/services/ai_scanner.dart';
import 'package:dieseldusel/services/backup_export.dart';
import 'package:dieseldusel/services/full_backup.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/scan_preferences.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubBackup extends FullBackup {
  _StubBackup() : super(FuelLogRepository());

  @override
  Future<BackupSummary> create(File target) async {
    await target.writeAsString('stub');
    return const BackupSummary(2, 3);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dieseldusel/storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory cache;
  late BackupExport export;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cache = await Directory.systemTemp.createTemp('dieseldusel_export_test_');
    export = BackupExport(_StubBackup(), cacheDirectory: () async => cache);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await cache.delete(recursive: true);
  });

  test(
    'the native picker receives only a temporary path and can rename the ZIP',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'saveBackup');
        expect((call.arguments as Map).keys, ['path']);
        final path = call.arguments['path'] as String;
        expect(path, endsWith('.zip'));
        expect(await File(path).readAsString(), 'stub');
        return 'custom.zip';
      });
      final result = await export.save();
      expect(result!.filename, 'custom.zip');
      expect(result.summary.imageCount, 3);
      expect(await BackupExport.lastSuccessful(), result.date);
      expect(await cache.list().isEmpty, isTrue);
    },
  );

  test(
    'cancellation and provider errors clean up and leave the last date untouched',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final last = DateTime(2026, 2, 28);
      await prefs.setString('last_full_backup', last.toIso8601String());
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await export.save(), isNull);
      expect(await cache.list().isEmpty, isTrue);
      expect(await BackupExport.lastSuccessful(), last);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'SAVE_FAILED'),
      );
      await expectLater(export.save(), throwsA(isA<PlatformException>()));
      expect(await BackupExport.lastSuccessful(), last);
      expect(await cache.list().isEmpty, isTrue);
    },
  );

  test(
    'a legacy opt-out survives a profile edit and an explicit opt-in persists',
    () async {
      SharedPreferences.setMockInitialValues({
        'save_scan_images': false,
        'user_name': 'Test',
      });
      final settings = await ScanPreferences.load();
      expect(settings.keepPhotos, isFalse);
      expect(settings.userName, 'Test');
      expect(settings.scanner, isNull);
      await settings.saveProfile(key: 'synthetic', name: 'Test', model: '');
      expect(settings.keepPhotos, isFalse);
      expect(settings.scanner?.model, AiScanner.defaultModel);
      await settings.setKeepPhotos(true);
      expect((await ScanPreferences.load()).keepPhotos, isTrue);
    },
  );

  test('the default model follows the app, an own choice stays', () async {
    const key = 'openrouter_model';
    SharedPreferences.setMockInitialValues({
      key: 'google/gemini-3-flash-preview',
    });
    var settings = await ScanPreferences.load();
    expect(settings.model, AiScanner.defaultModel);

    await settings.saveProfile(key: 'k', name: '', model: settings.model);
    final values = await SharedPreferences.getInstance();
    expect(values.getString(key), isEmpty);
    expect(settings.model, AiScanner.defaultModel);

    await settings.saveProfile(key: 'k', name: '', model: ' own/model ');
    settings = await ScanPreferences.load();
    expect(settings.scanner?.model, 'own/model');
  });
}
